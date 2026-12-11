use crate::{history, ocr, record, settings, ui, AppState};
use image::{codecs::jpeg::JpegEncoder, imageops, DynamicImage, RgbaImage};
use serde::{Deserialize, Serialize};
use std::{fs, thread, time::Duration};
use tauri::{AppHandle, Manager};
use xcap::{Monitor, Window};

pub fn e<T: std::fmt::Display>(x: T) -> String {
    x.to_string()
}

#[derive(Clone, Serialize)]
pub struct MonitorInfo {
    pub index: usize,
    pub x: i32,
    pub y: i32,
    pub width: u32,
    pub height: u32,
    pub scale: f32,
    /// JPEG da tela congelada (só para exibição; o recorte usa o original em memória).
    pub image: String,
}

/// Retângulo de janela em pixels físicos, relativo ao monitor.
#[derive(Clone, Serialize)]
pub struct WinRect {
    pub title: String,
    pub x: i32,
    pub y: i32,
    pub width: u32,
    pub height: u32,
}

pub struct Frozen {
    pub info: MonitorInfo,
    pub image: RgbaImage,
}

#[derive(Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Debug)]
#[serde(rename_all = "lowercase")]
pub enum Mode {
    /// All-In-One: seleção ajustável com painel de ações.
    #[serde(rename = "allinone")]
    AllInOne,
    Area,
    Window,
    Ocr,
    Timer,
    Video,
    Gif,
}

/// Área em pixels físicos relativa ao monitor `monitor`.
#[derive(Clone, Copy, Serialize, Deserialize, Debug)]
pub struct Area {
    pub monitor: usize,
    pub x: u32,
    pub y: u32,
    pub width: u32,
    pub height: u32,
}

#[derive(Serialize)]
pub struct SelectionInfo {
    pub monitor: MonitorInfo,
    pub mode: Mode,
    pub windows: Vec<WinRect>,
    pub last: Option<Area>,
}

fn freeze(app: &AppHandle) -> Result<Vec<MonitorInfo>, String> {
    let dir = std::env::temp_dir().join("CodeShot");
    fs::create_dir_all(&dir).map_err(e)?;
    let stamp = chrono::Local::now().timestamp_millis();
    let mut infos = vec![];
    let mut frozen = vec![];
    for (i, m) in Monitor::all().map_err(e)?.into_iter().enumerate() {
        let img = m.capture_image().map_err(e)?;
        let path = dir.join(format!("freeze-{i}-{stamp}.jpg"));
        let rgb = DynamicImage::ImageRgba8(img.clone()).to_rgb8();
        let mut f = fs::File::create(&path).map_err(e)?;
        JpegEncoder::new_with_quality(&mut f, 85).encode_image(&rgb).map_err(e)?;
        let info = MonitorInfo {
            index: i,
            x: m.x().map_err(e)?,
            y: m.y().map_err(e)?,
            width: img.width(),
            height: img.height(),
            scale: m.scale_factor().unwrap_or(1.0),
            image: path.to_string_lossy().into_owned(),
        };
        infos.push(info.clone());
        frozen.push(Frozen { info, image: img });
    }
    // remove imagens congeladas antigas
    if let Ok(rd) = fs::read_dir(&dir) {
        for entry in rd.flatten() {
            let name = entry.file_name().to_string_lossy().into_owned();
            if name.starts_with("freeze-") && !name.contains(&stamp.to_string()) {
                let _ = fs::remove_file(entry.path());
            }
        }
    }
    *app.state::<AppState>().frozen.lock().unwrap() = frozen;
    Ok(infos)
}

fn visible_windows(monitors: &[MonitorInfo]) -> Vec<(usize, WinRect)> {
    let mut out = vec![];
    let Ok(list) = Window::all() else { return out };
    // Window::all vem do topo para o fundo (ordem Z).
    for w in list {
        if w.is_minimized().unwrap_or(true) {
            continue;
        }
        let title = w.title().unwrap_or_default();
        let app_name = w.app_name().unwrap_or_default();
        if title.is_empty() || app_name.to_lowercase().contains("codeshot") {
            continue;
        }
        let (Ok(x), Ok(y), Ok(wd), Ok(ht)) = (w.x(), w.y(), w.width(), w.height()) else { continue };
        if wd < 40 || ht < 40 {
            continue;
        }
        let cx = x + wd as i32 / 2;
        let cy = y + ht as i32 / 2;
        if let Some(m) = monitors.iter().find(|m| {
            cx >= m.x && cy >= m.y && cx < m.x + m.width as i32 && cy < m.y + m.height as i32
        }) {
            out.push((m.index, WinRect { title, x: x - m.x, y: y - m.y, width: wd, height: ht }));
        }
    }
    out
}

/// Abre o seletor em todos os monitores.
pub fn begin(app: &AppHandle, mode: Mode) {
    begin_forced(app, mode, None)
}

/// Como `begin`, mas com ações fixas (ex.: `["copy"]`) no lugar de "Após a captura".
pub fn begin_forced(app: &AppHandle, mode: Mode, forced: Option<Vec<String>>) {
    if app.webview_windows().keys().any(|l| l.starts_with("select-")) {
        return;
    }
    let monitors = match freeze(app) {
        Ok(m) => m,
        Err(err) => return ui::toast(app, &format!("Não foi possível capturar a tela: {err}")),
    };
    let st = app.state::<AppState>();
    *st.mode.lock().unwrap() = Some(mode);
    *st.forced.lock().unwrap() = forced;
    *st.windows.lock().unwrap() = if mode == Mode::Window { visible_windows(&monitors) } else { vec![] };
    for m in &monitors {
        ui::open_selector(app, m);
    }
}

#[tauri::command]
pub fn selection_info(app: AppHandle, monitor: usize) -> Result<SelectionInfo, String> {
    let st = app.state::<AppState>();
    let frozen = st.frozen.lock().unwrap();
    let f = frozen.get(monitor).ok_or("monitor inválido")?;
    let windows = st
        .windows
        .lock()
        .unwrap()
        .iter()
        .filter(|(m, _)| *m == monitor)
        .map(|(_, w)| w.clone())
        .collect();
    let last = st.last_area.lock().unwrap().filter(|a| a.monitor == monitor);
    let mode = st.mode.lock().unwrap().unwrap_or(Mode::Area);
    let info = SelectionInfo { monitor: f.info.clone(), mode, windows, last };
    Ok(info)
}

fn crop(img: &RgbaImage, a: &Area) -> Option<RgbaImage> {
    let x = a.x.min(img.width().saturating_sub(1));
    let y = a.y.min(img.height().saturating_sub(1));
    let w = a.width.min(img.width() - x);
    let h = a.height.min(img.height() - y);
    if w < 2 || h < 2 {
        return None;
    }
    Some(imageops::crop_imm(img, x, y, w, h).to_image())
}

#[tauri::command]
pub async fn cancel_selection(app: AppHandle) {
    ui::close_selectors(&app);
    *app.state::<AppState>().forced.lock().unwrap() = None;
    app.state::<AppState>().frozen.lock().unwrap().clear();
}

#[tauri::command]
pub async fn finish_selection(app: AppHandle, area: Area, action: Option<String>) -> Result<(), String> {
    ui::close_selectors(&app);
    let st = app.state::<AppState>();
    let mode = st.mode.lock().unwrap().take().unwrap_or(Mode::Area);
    let mut forced = st.forced.lock().unwrap().take();
    // Botões do painel (All-In-One / gravação) escolhem o que fazer com a área.
    let mode = match action.as_deref() {
        Some("copy") => { forced = Some(vec!["copy".into()]); Mode::Area }
        Some("annotate") => { forced = Some(vec!["editor".into()]); Mode::Area }
        Some("pin") => { forced = Some(vec!["pin".into()]); Mode::Area }
        Some("capture") => Mode::Area,
        Some("ocr") => Mode::Ocr,
        Some("timer") => Mode::Timer,
        Some("video") => Mode::Video,
        Some("gif") => Mode::Gif,
        _ if mode == Mode::AllInOne => Mode::Area,
        _ => mode,
    };
    let (img, info) = {
        let mut frozen = st.frozen.lock().unwrap();
        let f = frozen.get(area.monitor).ok_or("monitor inválido")?;
        let r = (crop(&f.image, &area), f.info.clone());
        frozen.clear();
        r
    };
    if !matches!(mode, Mode::Window) {
        *st.last_area.lock().unwrap() = Some(area);
    }
    match mode {
        Mode::Area | Mode::Window | Mode::AllInOne => {
            if let Some(img) = img {
                deliver_image(&app, img, forced);
            }
        }
        Mode::Ocr => {
            let Some(img) = img else { return Ok(()) };
            let keep = settings::get(&app).ocr_keep_breaks;
            match ocr::recognize(&img) {
                Ok(text) if !text.trim().is_empty() => {
                    let text = if keep { text } else { text.replace('\n', " ") };
                    if let Ok(mut cb) = arboard::Clipboard::new() {
                        let _ = cb.set_text(text.clone());
                    }
                    let preview: String = text.chars().take(80).collect();
                    ui::toast(&app, &format!("Texto copiado: {preview}"));
                }
                Ok(_) => ui::toast(&app, "Nenhum texto encontrado"),
                Err(err) => ui::toast(&app, &format!("OCR falhou: {err}")),
            }
        }
        Mode::Timer => {
            let secs = settings::get(&app).self_timer.max(1);
            ui::toast(&app, &format!("Capturando em {secs} s…"));
            let app2 = app.clone();
            thread::spawn(move || {
                thread::sleep(Duration::from_secs(secs as u64));
                match capture_area_live(&area) {
                    Ok(img) => {
                        let app3 = app2.clone();
                        let _ = app2.run_on_main_thread(move || deliver_image(&app3, img, None));
                    }
                    Err(err) => ui::toast(&app2, &err),
                }
            });
        }
        Mode::Video | Mode::Gif => {
            let gif = mode == Mode::Gif;
            if !settings::get(&app).show_countdown {
                record::start(&app, area, &info, gif)?;
            } else {
                // Contagem 3-2-1 sem bloquear; a gravação começa depois.
                let app2 = app.clone();
                thread::spawn(move || {
                    for n in (1..=3).rev() {
                        ui::toast(&app2, &format!("Gravando em {n}…"));
                        thread::sleep(Duration::from_secs(1));
                    }
                    ui::close_toast(&app2);
                    let app3 = app2.clone();
                    let _ = app2.run_on_main_thread(move || {
                        if let Err(err) = record::start(&app3, area, &info, gif) {
                            ui::toast(&app3, &err);
                        }
                    });
                });
            }
        }
    }
    Ok(())
}

/// Recaptura uma área sem seletor (Área Anterior, Self-Timer).
pub fn capture_area_live(a: &Area) -> Result<RgbaImage, String> {
    let monitors = Monitor::all().map_err(e)?;
    let m = monitors.get(a.monitor).ok_or("monitor não encontrado")?;
    let img = m.capture_image().map_err(e)?;
    crop(&img, a).ok_or_else(|| "área inválida".to_string())
}

pub fn capture_previous(app: &AppHandle) {
    let last = *app.state::<AppState>().last_area.lock().unwrap();
    match last {
        None => begin(app, Mode::Area),
        Some(a) => match capture_area_live(&a) {
            Ok(img) => deliver_image(app, img, None),
            Err(err) => ui::toast(app, &err),
        },
    }
}

pub fn capture_fullscreen(app: &AppHandle, forced: Option<Vec<String>>) {
    let pos = app.cursor_position().ok();
    let result = (|| -> Result<RgbaImage, String> {
        let m = match pos {
            Some(p) => Monitor::from_point(p.x as i32, p.y as i32).map_err(e)?,
            None => Monitor::all().map_err(e)?.into_iter().next().ok_or("nenhum monitor")?,
        };
        m.capture_image().map_err(e)
    })();
    match result {
        Ok(img) => deliver_image(app, img, forced),
        Err(err) => ui::toast(app, &err),
    }
}

/// Envia uma imagem pelas ações "Após a captura" (ou pelas `forced`, ex.: só copiar).
pub fn deliver_image(app: &AppHandle, img: RgbaImage, forced: Option<Vec<String>>) {
    let s = settings::get(app);
    // Copiar primeiro: fica instantâneo, antes de gravar o arquivo do histórico.
    let list = forced.unwrap_or_else(|| s.after_capture.clone());
    let after = |k: &str| list.iter().any(|a| a == k);
    if after("copy") {
        if let Err(err) = copy_image(&img) {
            ui::toast(app, &format!("Falha ao copiar: {err}"));
        }
    }
    let item = match history::add_image(app, &img) {
        Ok(i) => i,
        Err(err) => return ui::toast(app, &format!("Falha ao salvar captura: {err}")),
    };
    let editor = after("editor");
    if list.len() == 1 && after("copy") {
        ui::toast(app, "Copiado");
    }
    if after("save") {
        if let Err(err) = history::export(app, &item) {
            ui::toast(app, &format!("Falha ao exportar: {err}"));
        }
    }
    // Com o editor abrindo, não duplica a imagem em outras janelas (Acesso Rápido / fixar).
    if !editor && (after("quick") || list.is_empty()) {
        ui::show_quick(app, &item);
    }
    if editor {
        ui::open_editor(app, &item.id);
    }
    if !editor && after("pin") {
        ui::open_pin(app, &item);
    }
}

pub fn copy_image(img: &RgbaImage) -> Result<(), String> {
    let mut cb = arboard::Clipboard::new().map_err(e)?;
    cb.set_image(arboard::ImageData {
        width: img.width() as usize,
        height: img.height() as usize,
        bytes: std::borrow::Cow::Borrowed(img.as_raw()),
    })
    .map_err(e)
}
