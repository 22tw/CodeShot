use crate::{clip, history, ocr, record, settings, ui, AppState};
use image::{imageops, RgbaImage};
use serde::{Deserialize, Serialize};
use std::{collections::HashSet, thread, time::Duration};
use tauri::{AppHandle, Emitter, Manager, WebviewWindow};
use xcap::Monitor;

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
    /// Captura com rolagem.
    Scrolling,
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

/// Uma seleção em andamento. As janelas do seletor ficam abertas (ocultas) entre as capturas;
/// cada captura é uma sessão nova.
#[derive(Default)]
pub struct Session {
    pub id: u64,
    /// Monitor sob o cursor: a janela dele recebe o foco do teclado.
    pub focus: usize,
    /// Seletores com a página carregada, prontos para receber `select:begin`.
    pub ready: HashSet<usize>,
    /// Seletores que já pediram o quadro desta sessão.
    pub acked: HashSet<usize>,
}

/// Tudo que a página do seletor precisa para começar, menos o quadro (vem em binário).
#[derive(Clone, Serialize)]
pub struct SelectBegin {
    pub session: u64,
    pub monitor: MonitorInfo,
    pub mode: Mode,
    pub windows: Vec<WinRect>,
    pub last: Option<Area>,
    pub settings: settings::Settings,
    pub focus: bool,
}

/// Tira o quadro de cada monitor e guarda em memória. Sem codificar: a página recebe os pixels crus.
fn freeze(app: &AppHandle) -> Result<Vec<MonitorInfo>, String> {
    let mut infos = vec![];
    let mut frozen = vec![];
    for (i, m) in Monitor::all().map_err(e)?.into_iter().enumerate() {
        let img = m.capture_image().map_err(e)?;
        let info = MonitorInfo {
            index: i,
            x: m.x().map_err(e)?,
            y: m.y().map_err(e)?,
            width: img.width(),
            height: img.height(),
            scale: m.scale_factor().unwrap_or(1.0),
        };
        infos.push(info.clone());
        frozen.push(Frozen { info, image: img });
    }
    *app.state::<AppState>().frozen.lock().unwrap() = frozen;
    Ok(infos)
}

/// Geometria dos monitores sem capturar (para criar os seletores antecipadamente).
pub fn monitors() -> Vec<MonitorInfo> {
    let Ok(list) = Monitor::all() else { return vec![] };
    list.into_iter()
        .enumerate()
        .filter_map(|(i, m)| {
            Some(MonitorInfo {
                index: i,
                x: m.x().ok()?,
                y: m.y().ok()?,
                width: m.width().ok()?,
                height: m.height().ok()?,
                scale: m.scale_factor().unwrap_or(1.0),
            })
        })
        .collect()
}

/// Janelas visíveis, do topo para o fundo. EnumWindows direto: o xcap lê a versão do executável
/// de cada janela (lento com muitas abertas).
#[cfg(windows)]
fn top_windows() -> Vec<(String, i32, i32, u32, u32)> {
    use core::ffi::c_void;
    use windows::{
        core::BOOL,
        Win32::{
            Foundation::{HWND, LPARAM, RECT},
            Graphics::Dwm::{DwmGetWindowAttribute, DWMWA_CLOAKED, DWMWA_EXTENDED_FRAME_BOUNDS},
            UI::WindowsAndMessaging::{
                EnumWindows, GetWindowLongW, GetWindowRect, GetWindowTextLengthW, GetWindowTextW,
                GetWindowThreadProcessId, IsIconic, IsWindowVisible, GWL_EXSTYLE, WS_EX_TOOLWINDOW,
            },
        },
    };
    unsafe extern "system" fn collect(h: HWND, l: LPARAM) -> BOOL {
        (*(l.0 as *mut Vec<HWND>)).push(h);
        true.into()
    }
    let mut hwnds: Vec<HWND> = vec![];
    unsafe {
        let _ = EnumWindows(Some(collect), LPARAM(&mut hwnds as *mut _ as isize));
    }
    let me = std::process::id();
    let mut out = vec![];
    for h in hwnds {
        unsafe {
            if !IsWindowVisible(h).as_bool() || IsIconic(h).as_bool() {
                continue;
            }
            let mut pid = 0u32;
            GetWindowThreadProcessId(h, Some(&mut pid));
            if pid == me || GetWindowLongW(h, GWL_EXSTYLE) as u32 & WS_EX_TOOLWINDOW.0 != 0 {
                continue;
            }
            let mut cloaked = 0u32;
            let _ = DwmGetWindowAttribute(h, DWMWA_CLOAKED, &mut cloaked as *mut u32 as *mut c_void, 4);
            if cloaked != 0 {
                continue;
            }
            let len = GetWindowTextLengthW(h);
            if len <= 0 {
                continue;
            }
            let mut buf = vec![0u16; len as usize + 1];
            let n = GetWindowTextW(h, &mut buf).max(0) as usize;
            let title = String::from_utf16_lossy(&buf[..n]);
            let mut r = RECT::default();
            let framed = DwmGetWindowAttribute(
                h,
                DWMWA_EXTENDED_FRAME_BOUNDS,
                &mut r as *mut RECT as *mut c_void,
                std::mem::size_of::<RECT>() as u32,
            );
            if framed.is_err() && GetWindowRect(h, &mut r).is_err() {
                continue;
            }
            let (w, ht) = ((r.right - r.left).max(0) as u32, (r.bottom - r.top).max(0) as u32);
            out.push((title, r.left, r.top, w, ht));
        }
    }
    out
}

#[cfg(not(windows))]
fn top_windows() -> Vec<(String, i32, i32, u32, u32)> {
    vec![]
}

fn visible_windows(monitors: &[MonitorInfo]) -> Vec<(usize, WinRect)> {
    let mut out = vec![];
    for (title, x, y, wd, ht) in top_windows() {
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

fn selector_index(label: &str) -> Option<usize> {
    label.strip_prefix("select-")?.parse().ok()
}

/// Como `begin`, mas com ações fixas (ex.: `["copy"]`) no lugar de "Após a captura".
pub fn begin_forced(app: &AppHandle, mode: Mode, forced: Option<Vec<String>>) {
    let st = app.state::<AppState>();
    if st.mode.lock().unwrap().is_some() && ui::selectors_visible(app) {
        return;
    }
    let monitors = match freeze(app) {
        Ok(m) => m,
        Err(err) => return ui::toast(app, &format!("Não foi possível capturar a tela: {err}")),
    };
    *st.mode.lock().unwrap() = Some(mode);
    *st.forced.lock().unwrap() = forced;
    *st.windows.lock().unwrap() = if mode == Mode::Window { visible_windows(&monitors) } else { vec![] };
    let focus = app
        .cursor_position()
        .ok()
        .and_then(|p| {
            monitors.iter().find(|m| {
                p.x >= m.x as f64
                    && p.y >= m.y as f64
                    && p.x < (m.x + m.width as i32) as f64
                    && p.y < (m.y + m.height as i32) as f64
            })
        })
        .map(|m| m.index)
        .unwrap_or(0);
    let (id, ready) = {
        let mut s = st.session.lock().unwrap();
        s.id += 1;
        s.focus = focus;
        s.acked.clear();
        (s.id, s.ready.clone())
    };
    ui::close_selectors_from(app, monitors.len());
    for m in &monitors {
        let label = format!("select-{}", m.index);
        let existed = app.get_webview_window(&label).is_some();
        if ui::ensure_selector(app, m).is_none() {
            continue;
        }
        if existed && ready.contains(&m.index) {
            if let Some(p) = begin_payload(app, m.index) {
                let _ = app.emit_to(label.as_str(), "select:begin", p);
            }
        } else {
            // Janela nova ou ainda carregando: a página pede a sessão em `selector_ready`.
            st.session.lock().unwrap().ready.remove(&m.index);
        }
    }
    // Se alguma página não responder (WebView parada), recria só ela.
    let app2 = app.clone();
    thread::spawn(move || {
        thread::sleep(Duration::from_millis(1500));
        let st = app2.state::<AppState>();
        if st.mode.lock().unwrap().is_none() {
            return;
        }
        let stale: Vec<usize> = {
            let s = st.session.lock().unwrap();
            if s.id != id {
                return;
            }
            monitors.iter().map(|m| m.index).filter(|i| !s.acked.contains(i)).collect()
        };
        if stale.is_empty() {
            return;
        }
        let app3 = app2.clone();
        let _ = app2.run_on_main_thread(move || {
            for i in stale {
                if let Some(w) = app3.get_webview_window(&format!("select-{i}")) {
                    let _ = w.destroy();
                }
                app3.state::<AppState>().session.lock().unwrap().ready.remove(&i);
                if let Some(m) = monitors.iter().find(|m| m.index == i) {
                    ui::ensure_selector(&app3, m);
                }
            }
        });
    });
}

fn begin_payload(app: &AppHandle, monitor: usize) -> Option<SelectBegin> {
    let st = app.state::<AppState>();
    let mode = (*st.mode.lock().unwrap())?;
    let info = st.frozen.lock().unwrap().get(monitor)?.info.clone();
    let windows = st
        .windows
        .lock()
        .unwrap()
        .iter()
        .filter(|(m, _)| *m == monitor)
        .map(|(_, w)| w.clone())
        .collect();
    let last = st.last_area.lock().unwrap().filter(|a| a.monitor == monitor);
    let (session, focus) = {
        let s = st.session.lock().unwrap();
        (s.id, s.focus == monitor)
    };
    Some(SelectBegin { session, monitor: info, mode, windows, last, settings: settings::get(app), focus })
}

/// A página do seletor terminou de carregar. Se já houver uma sessão esperando por ela, devolve.
#[tauri::command]
pub fn selector_ready(app: AppHandle, window: WebviewWindow) -> Option<SelectBegin> {
    let i = selector_index(window.label())?;
    let pending = {
        let st = app.state::<AppState>();
        let mut s = st.session.lock().unwrap();
        s.ready.insert(i);
        !s.acked.contains(&i)
    };
    if pending { begin_payload(&app, i) } else { None }
}

/// Pixels RGBA do quadro congelado, em binário (sem JSON nem base64).
#[tauri::command]
pub fn selection_frame(app: AppHandle, monitor: usize, session: u64) -> Result<tauri::ipc::Response, String> {
    let st = app.state::<AppState>();
    {
        let mut s = st.session.lock().unwrap();
        if s.id != session {
            return Err("sessão encerrada".into());
        }
        s.acked.insert(monitor);
    }
    let frozen = st.frozen.lock().unwrap();
    let f = frozen.get(monitor).ok_or("monitor inválido")?;
    Ok(tauri::ipc::Response::new(f.image.as_raw().clone()))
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
    let st = app.state::<AppState>();
    *st.mode.lock().unwrap() = None;
    *st.forced.lock().unwrap() = None;
    st.frozen.lock().unwrap().clear();
    ui::hide_selectors(&app);
}

#[tauri::command]
pub async fn finish_selection(app: AppHandle, area: Area, action: Option<String>) -> Result<(), String> {
    let st = app.state::<AppState>();
    let Some(mode) = st.mode.lock().unwrap().take() else { return Ok(()) };
    ui::hide_selectors(&app);
    let mut forced = st.forced.lock().unwrap().take();
    // Botões do painel (All-In-One / gravação) escolhem o que fazer com a área.
    let mode = match action.as_deref() {
        Some("copy") => { forced = Some(vec!["copy".into()]); Mode::Area }
        Some("annotate") => { forced = Some(vec!["editor".into()]); Mode::Area }
        Some("pin") => { forced = Some(vec!["pin".into()]); Mode::Area }
        Some("capture") => Mode::Area,
        Some("ocr") => Mode::Ocr,
        Some("timer") => Mode::Timer,
        Some("scrolling") => Mode::Scrolling,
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
        Mode::Scrolling => crate::scroll::begin(&app, area, info),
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
/// O PNG é codificado uma vez só e serve para a área de transferência e para o histórico.
pub fn deliver_image(app: &AppHandle, img: RgbaImage, forced: Option<Vec<String>>) {
    let s = settings::get(app);
    let list = forced.unwrap_or_else(|| s.after_capture.clone());
    let after = |k: &str| list.iter().any(|a| a == k);
    let png = match history::encode_png(&img) {
        Ok(p) => p,
        Err(err) => return ui::toast(app, &format!("Falha ao codificar a captura: {err}")),
    };
    if after("copy") {
        if let Err(err) = clip::set_image(&img, Some(&png)) {
            ui::toast(app, &format!("Falha ao copiar: {err}"));
        }
    }
    let item = match history::add_png(app, &png, img.width(), img.height()) {
        Ok(i) => i,
        Err(err) => return ui::toast(app, &format!("Falha ao salvar captura: {err}")),
    };
    let editor = after("editor");
    if list.len() == 1 && after("copy") {
        ui::toast(app, "Copiado");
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
    if after("save") {
        if let Err(err) = history::export(app, &item) {
            ui::toast(app, &format!("Falha ao exportar: {err}"));
        }
    }
}
