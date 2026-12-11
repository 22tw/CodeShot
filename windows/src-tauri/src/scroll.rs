//! Captura com rolagem: captura a área repetidamente, mede quanto o conteúdo subiu
//! entre um quadro e outro (comparação de assinaturas de linha) e emenda só a faixa nova.
//!
//! A rolagem automática NUNCA move o mouse: com o cursor sobre a área usa a roda
//! "de verdade" (SendInput, sem posição); fora dela, envia WM_MOUSEWHEEL direto para a
//! janela embaixo da área. (No Mac, mover o cursor a cada rolagem travava o mouse no centro.)
use crate::{
    capture::{self, e, Area, MonitorInfo},
    ui, AppState,
};
use base64::Engine as _;
use image::{imageops, RgbaImage};
use serde::Serialize;
use std::{
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc, Mutex,
    },
    thread,
    time::Duration,
};
use tauri::{AppHandle, Manager};
use xcap::Monitor;

const MAX_HEIGHT: u32 = 40_000;
const THUMB_W: u32 = 96;

#[derive(Default)]
struct Data {
    strips: Vec<RgbaImage>,
    thumbs: Vec<RgbaImage>,
    last: Option<RgbaImage>,
    height: u32,
    maxed: bool,
}

pub struct Session {
    area: Area,
    mon: MonitorInfo,
    running: Arc<AtomicBool>,
    auto: Arc<AtomicBool>,
    data: Arc<Mutex<Data>>,
    worker: Option<thread::JoinHandle<()>>,
}

pub fn active(app: &AppHandle) -> bool {
    app.state::<AppState>().scroll.lock().unwrap().is_some()
}

/// Chamado após o seletor: mostra a borda da área e o painel. A captura começa no botão "Iniciar".
pub fn begin(app: &AppHandle, area: Area, mon: MonitorInfo) {
    if active(app) {
        return;
    }
    ui::show_scroll_frame(app, &mon, &area);
    ui::show_scrollbar(app, &mon, &area);
    *app.state::<AppState>().scroll.lock().unwrap() = Some(Session {
        area,
        mon,
        running: Arc::new(AtomicBool::new(false)),
        auto: Arc::new(AtomicBool::new(false)),
        data: Arc::new(Mutex::new(Data::default())),
        worker: None,
    });
}

fn start_worker(s: &mut Session) {
    if s.running.swap(true, Ordering::SeqCst) {
        return;
    }
    let (running, auto, data, area, mon) = (s.running.clone(), s.auto.clone(), s.data.clone(), s.area, s.mon.clone());
    s.worker = Some(thread::spawn(move || {
        let Some(monitor) = Monitor::all().ok().and_then(|m| m.into_iter().nth(area.monitor)) else {
            running.store(false, Ordering::SeqCst);
            return;
        };
        while running.load(Ordering::SeqCst) {
            let auto_on = auto.load(Ordering::SeqCst);
            if auto_on {
                wheel(&mon, &area);
                thread::sleep(Duration::from_millis(280));
            }
            if let Ok(full) = monitor.capture_image() {
                if let Some(img) = crop(&full, &area) {
                    if ingest(&data, img) {
                        running.store(false, Ordering::SeqCst);
                        break;
                    }
                }
            }
            thread::sleep(Duration::from_millis(if auto_on { 60 } else { 140 }));
        }
    }));
}

fn stop_worker(s: &mut Session) {
    s.running.store(false, Ordering::SeqCst);
    if let Some(h) = s.worker.take() {
        let _ = h.join();
    }
}

fn crop(img: &RgbaImage, a: &Area) -> Option<RgbaImage> {
    let x = a.x.min(img.width().saturating_sub(1));
    let y = a.y.min(img.height().saturating_sub(1));
    let w = a.width.min(img.width() - x);
    let h = a.height.min(img.height() - y);
    (w >= 8 && h >= 32).then(|| imageops::crop_imm(img, x, y, w, h).to_image())
}

/// Devolve `true` ao atingir a altura máxima.
fn ingest(data: &Mutex<Data>, img: RgbaImage) -> bool {
    let prev = data.lock().unwrap().last.clone();
    let Some(prev) = prev else {
        let mut d = data.lock().unwrap();
        d.height = img.height();
        d.thumbs.push(thumb(&img));
        d.strips.push(img.clone());
        d.last = Some(img);
        return false;
    };
    let Some(dy) = offset(&prev, &img) else { return false };
    let strip = imageops::crop_imm(&img, 0, img.height() - dy, img.width(), dy).to_image();
    let mut d = data.lock().unwrap();
    d.height += dy;
    d.thumbs.push(thumb(&strip));
    d.strips.push(strip);
    d.last = Some(img);
    if d.height >= MAX_HEIGHT {
        d.maxed = true;
        return true;
    }
    false
}

fn thumb(img: &RgbaImage) -> RgbaImage {
    let h = ((img.height() as f64 * THUMB_W as f64 / img.width() as f64).round() as u32).max(1);
    imageops::resize(img, THUMB_W, h, imageops::FilterType::Triangle)
}

/// Assinatura de cada linha: 64 amostras em tons de cinza.
fn signatures(img: &RgbaImage) -> Vec<[u8; 64]> {
    let w = img.width();
    (0..img.height())
        .map(|y| {
            let mut row = [0u8; 64];
            for (i, v) in row.iter_mut().enumerate() {
                let x = ((i as u32 * 2 + 1) * w / 128).min(w - 1);
                let p = img.get_pixel(x, y).0;
                *v = ((p[0] as u32 * 77 + p[1] as u32 * 150 + p[2] as u32 * 29) >> 8) as u8;
            }
            row
        })
        .collect()
}

/// Quantos pixels o conteúdo subiu de `prev` para `next` (rolagem para baixo).
/// `None` = não mexeu ou não deu para ter certeza (o quadro é ignorado).
pub fn offset(prev: &RgbaImage, next: &RgbaImage) -> Option<u32> {
    if prev.dimensions() != next.dimensions() {
        return None;
    }
    let (a, b) = (signatures(prev), signatures(next));
    let h = a.len();
    let score = |d: usize| -> f64 {
        let (mut s, mut n) = (0u64, 0u64);
        let mut r = 0;
        while r + d < h {
            s += a[r + d].iter().zip(b[r].iter()).map(|(x, y)| x.abs_diff(*y) as u64).sum::<u64>();
            n += 64;
            r += 2;
        }
        if n == 0 { f64::INFINITY } else { s as f64 / n as f64 }
    };
    let still = score(0);
    if still < 0.6 {
        return None; // nada rolou
    }
    let (mut best, mut best_s) = (0usize, f64::INFINITY);
    for d in 1..h.saturating_sub(16) {
        let s = score(d);
        if s < best_s {
            best_s = s;
            best = d;
        }
    }
    (best > 0 && best_s < 5.0 && best_s < still * 0.5).then_some(best as u32)
}

fn stitch(strips: &[RgbaImage]) -> Option<RgbaImage> {
    let w = strips.first()?.width();
    let h: u32 = strips.iter().map(|s| s.height()).sum();
    let mut out = RgbaImage::new(w, h);
    let mut y = 0i64;
    for s in strips {
        imageops::replace(&mut out, s, 0, y);
        y += s.height() as i64;
    }
    Some(out)
}

/// Roda do mouse para baixo sem mover o cursor.
#[cfg(windows)]
fn wheel(mon: &MonitorInfo, a: &Area) {
    use windows::Win32::{
        Foundation::{LPARAM, POINT, WPARAM},
        UI::{
            Input::KeyboardAndMouse::{SendInput, INPUT, INPUT_0, INPUT_MOUSE, MOUSEEVENTF_WHEEL, MOUSEINPUT},
            WindowsAndMessaging::{GetCursorPos, PostMessageW, WindowFromPoint, WM_MOUSEWHEEL},
        },
    };
    // ~40% da altura por passo (uma "notch" ≈ 3 linhas ≈ 100 px lógicos)
    let logical_h = a.height as f32 / mon.scale.max(0.5);
    let notches = ((logical_h * 0.4 / 100.0).round() as i32).clamp(1, 5);
    let delta = -120 * notches;
    let (x0, y0) = (mon.x + a.x as i32, mon.y + a.y as i32);
    let (x1, y1) = (x0 + a.width as i32, y0 + a.height as i32);
    let center = POINT { x: (x0 + x1) / 2, y: (y0 + y1) / 2 };
    let mut cur = POINT::default();
    let inside = unsafe { GetCursorPos(&mut cur).is_ok() } && cur.x >= x0 && cur.x < x1 && cur.y >= y0 && cur.y < y1;
    unsafe {
        if inside {
            let input = INPUT {
                r#type: INPUT_MOUSE,
                Anonymous: INPUT_0 {
                    mi: MOUSEINPUT { dx: 0, dy: 0, mouseData: delta as u32, dwFlags: MOUSEEVENTF_WHEEL, time: 0, dwExtraInfo: 0 },
                },
            };
            SendInput(&[input], std::mem::size_of::<INPUT>() as i32);
        } else {
            let hwnd = WindowFromPoint(center);
            if !hwnd.is_invalid() {
                let wparam = ((delta as i16 as u16 as usize) << 16) as usize;
                let lparam = (((center.y as i16 as u16 as u32) << 16) | (center.x as i16 as u16 as u32)) as isize;
                let _ = PostMessageW(Some(hwnd), WM_MOUSEWHEEL, WPARAM(wparam), LPARAM(lparam));
            }
        }
    }
}

#[cfg(not(windows))]
fn wheel(_: &MonitorInfo, _: &Area) {}

// MARK: comandos do painel

#[derive(Serialize)]
pub struct ScrollStatus {
    running: bool,
    auto: bool,
    frames: usize,
    width: u32,
    height: u32,
    maxed: bool,
}

#[tauri::command]
pub fn scroll_status(app: AppHandle) -> Option<ScrollStatus> {
    let st = app.state::<AppState>();
    let g = st.scroll.lock().unwrap();
    let s = g.as_ref()?;
    let d = s.data.lock().unwrap();
    Some(ScrollStatus {
        running: s.running.load(Ordering::SeqCst),
        auto: s.auto.load(Ordering::SeqCst),
        frames: d.strips.len(),
        width: s.area.width,
        height: d.height,
        maxed: d.maxed,
    })
}

/// Prévia vertical (últimos ~700 px da miniatura) em PNG base64.
#[tauri::command]
pub fn scroll_preview(app: AppHandle) -> Option<String> {
    let st = app.state::<AppState>();
    let g = st.scroll.lock().unwrap();
    let d = g.as_ref()?.data.lock().unwrap();
    let mut img = stitch(&d.thumbs)?;
    drop(d);
    if img.height() > 700 {
        img = imageops::crop_imm(&img, 0, img.height() - 700, img.width(), 700).to_image();
    }
    let mut png = Vec::new();
    image::DynamicImage::ImageRgba8(img)
        .write_to(&mut std::io::Cursor::new(&mut png), image::ImageFormat::Png)
        .ok()?;
    Some(base64::engine::general_purpose::STANDARD.encode(png))
}

/// "toggle" (iniciar/pausar), "auto" (rolar sozinho), "done" (concluir) ou "cancel".
#[tauri::command]
pub async fn scroll_control(app: AppHandle, action: String) -> Result<(), String> {
    let st = app.state::<AppState>();
    match action.as_str() {
        "toggle" => {
            let mut g = st.scroll.lock().unwrap();
            let Some(s) = g.as_mut() else { return Ok(()) };
            if s.running.load(Ordering::SeqCst) { stop_worker(s) } else { start_worker(s) }
        }
        "auto" => {
            let mut g = st.scroll.lock().unwrap();
            let Some(s) = g.as_mut() else { return Ok(()) };
            let on = !s.auto.load(Ordering::SeqCst);
            s.auto.store(on, Ordering::SeqCst);
            if on {
                start_worker(s);
            }
        }
        "done" | "cancel" => {
            let taken = st.scroll.lock().unwrap().take();
            ui::close_scroll_windows(&app);
            let Some(mut s) = taken else { return Ok(()) };
            stop_worker(&mut s);
            if action == "done" {
                let strips = std::mem::take(&mut s.data.lock().unwrap().strips);
                match stitch(&strips) {
                    Some(img) => {
                        let app2 = app.clone();
                        app.run_on_main_thread(move || capture::deliver_image(&app2, img, None)).map_err(e)?;
                    }
                    None => ui::toast(&app, "Nada foi capturado"),
                }
            }
        }
        _ => {}
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Página sintética: listras de alturas variadas (como linhas de texto).
    fn page(h: u32) -> RgbaImage {
        RgbaImage::from_fn(300, h, |x, y| {
            let band = (y / 7) ^ (y / 23) ^ (x / 40);
            let v = ((band * 37 + y * 3) % 255) as u8;
            image::Rgba([v, v.wrapping_mul(3), 255 - v, 255])
        })
    }

    #[test]
    fn finds_scroll_and_stitches_back() {
        let full = page(1600);
        let view = |top: u32| imageops::crop_imm(&full, 0, top, 300, 500).to_image();
        let mut data = Mutex::new(Data::default());
        for top in [0, 180, 180, 390, 600, 790, 1100] {
            ingest(&data, view(top));
        }
        let d = data.get_mut().unwrap();
        assert_eq!(d.height, 1600, "altura emendada");
        assert_eq!(stitch(&d.strips).unwrap(), full, "emenda idêntica à página");
    }

    #[test]
    fn ignores_still_frames() {
        let a = page(500);
        assert_eq!(offset(&a, &a.clone()), None);
    }
}
