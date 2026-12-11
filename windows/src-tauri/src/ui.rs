use crate::{
    actions,
    capture::{Area, MonitorInfo},
    history::Item,
    settings,
};
use std::sync::atomic::{AtomicU32, Ordering};
use tauri::{
    menu::{Menu, MenuItem, PredefinedMenuItem},
    tray::TrayIconBuilder,
    AppHandle, Manager, PhysicalPosition, PhysicalSize, WebviewUrl, WebviewWindow, WebviewWindowBuilder,
};

static SEQ: AtomicU32 = AtomicU32::new(0);

fn next() -> u32 {
    SEQ.fetch_add(1, Ordering::Relaxed)
}

fn url(query: &str) -> WebviewUrl {
    WebviewUrl::App(format!("index.html?{query}").into())
}

fn enc(s: &str) -> String {
    s.bytes()
        .map(|b| match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' => (b as char).to_string(),
            _ => format!("%{b:02X}"),
        })
        .collect()
}

/// Janelas auxiliares não aparecem em capturas nem gravações (Windows 10 2004+).
pub fn exclude_from_capture(w: &WebviewWindow) {
    #[cfg(windows)]
    {
        use raw_window_handle::{HasWindowHandle, RawWindowHandle};
        use windows::Win32::{
            Foundation::HWND,
            UI::WindowsAndMessaging::{SetWindowDisplayAffinity, WDA_EXCLUDEFROMCAPTURE},
        };
        if let Ok(h) = w.window_handle() {
            if let RawWindowHandle::Win32(h) = h.as_raw() {
                unsafe {
                    let _ = SetWindowDisplayAffinity(HWND(h.hwnd.get() as *mut core::ffi::c_void), WDA_EXCLUDEFROMCAPTURE);
                }
            }
        }
    }
    #[cfg(not(windows))]
    let _ = w;
}

/// Sem animação de abrir/fechar (o Windows faz um "zoom" por padrão).
pub fn no_transitions(w: &WebviewWindow) {
    #[cfg(windows)]
    {
        use raw_window_handle::{HasWindowHandle, RawWindowHandle};
        use windows::Win32::{
            Foundation::HWND,
            Graphics::Dwm::{DwmSetWindowAttribute, DWMWA_TRANSITIONS_FORCEDISABLED},
        };
        if let Ok(h) = w.window_handle() {
            if let RawWindowHandle::Win32(h) = h.as_raw() {
                let on: i32 = 1; // BOOL
                unsafe {
                    let _ = DwmSetWindowAttribute(
                        HWND(h.hwnd.get() as *mut core::ffi::c_void),
                        DWMWA_TRANSITIONS_FORCEDISABLED,
                        &on as *const i32 as *const core::ffi::c_void,
                        std::mem::size_of::<i32>() as u32,
                    );
                }
            }
        }
    }
    #[cfg(not(windows))]
    let _ = w;
}

// MARK: bandeja

const TRAY_ITEMS: &[(&str, &str)] = &[
    ("all_in_one", "All-In-One"),
    ("capture_area", "Capturar área"),
    ("capture_previous", "Capturar área anterior"),
    ("capture_fullscreen", "Capturar tela cheia"),
    ("capture_window", "Capturar janela"),
    ("self_timer", "Captura com timer"),
    ("-", ""),
    ("copy_area", "Copiar área"),
    ("copy_window", "Copiar janela"),
    ("copy_fullscreen", "Copiar tela cheia"),
    ("-", ""),
    ("capture_text", "Capturar texto (OCR)"),
    ("-", ""),
    ("record_video", "Gravar tela"),
    ("record_gif", "Gravar GIF"),
    ("-", ""),
    ("open_editor", "Abrir no editor…"),
    ("open_history", "Histórico de capturas"),
    ("-", ""),
    ("open_settings", "Ajustes…"),
    ("check_updates", "Procurar atualizações…"),
    ("quit", "Sair do CodeShot"),
];

pub fn build_tray(app: &AppHandle) -> tauri::Result<()> {
    let menu = Menu::new(app)?;
    let shortcuts = settings::get(app).shortcuts;
    for (id, title) in TRAY_ITEMS {
        if *id == "-" {
            menu.append(&PredefinedMenuItem::separator(app)?)?;
            continue;
        }
        let accel = shortcuts.get(*id).filter(|s| !s.is_empty()).cloned();
        let label = match accel {
            Some(a) => format!("{title}\t{a}"),
            None => title.to_string(),
        };
        menu.append(&MenuItem::with_id(app, *id, label, true, None::<&str>)?)?;
    }
    let mut b = TrayIconBuilder::with_id("main")
        .tooltip("CodeShot")
        .menu(&menu)
        .show_menu_on_left_click(true)
        .on_menu_event(|app, ev| actions::perform(app, ev.id().as_ref()));
    if let Some(icon) = app.default_window_icon() {
        b = b.icon(icon.clone());
    }
    b.build(app)?;
    Ok(())
}

pub fn set_tray_recording(app: &AppHandle, on: bool) {
    if let Some(t) = app.tray_by_id("main") {
        let _ = t.set_tooltip(Some(if on { "CodeShot — gravando (clique em Gravar tela para parar)" } else { "CodeShot" }));
    }
}

// MARK: janelas de documento

fn focus_or_build(app: &AppHandle, label: &str, query: &str, title: &str, w: f64, h: f64, min: (f64, f64)) {
    if let Some(win) = app.get_webview_window(label) {
        let _ = win.unminimize();
        let _ = win.show();
        let _ = win.set_focus();
        return;
    }
    let _ = WebviewWindowBuilder::new(app, label, url(query))
        .title(title)
        .inner_size(w, h)
        .min_inner_size(min.0, min.1)
        .center()
        .build();
}

pub fn open_settings(app: &AppHandle) {
    focus_or_build(app, "settings", "page=settings", "Ajustes do CodeShot", 900.0, 640.0, (780.0, 520.0));
}

pub fn open_history(app: &AppHandle) {
    focus_or_build(app, "history", "page=history", "Histórico do CodeShot", 980.0, 680.0, (640.0, 420.0));
}

pub fn open_editor(app: &AppHandle, id: &str) {
    let label = format!("editor-{}", next());
    if let Ok(w) = WebviewWindowBuilder::new(app, &label, url(&format!("page=editor&id={}", enc(id))))
        .title("CodeShot — Editor")
        .inner_size(1180.0, 800.0)
        .min_inner_size(900.0, 560.0)
        .center()
        .focused(true)
        .build()
    {
        no_transitions(&w);
        let _ = w.set_focus();
    }
}

pub fn open_pin(app: &AppHandle, item: &Item) {
    let label = format!("pin-{}", next());
    let scale = app.primary_monitor().ok().flatten().map(|m| m.scale_factor()).unwrap_or(1.0);
    let (w, h) = (item.width as f64 / scale, item.height as f64 / scale);
    let f = (900.0 / w).min(700.0 / h).min(1.0);
    if let Ok(win) = WebviewWindowBuilder::new(app, &label, url(&format!("page=pin&id={}", enc(&item.id))))
        .title("CodeShot — Fixado")
        .inner_size(w * f, h * f)
        .decorations(false)
        .always_on_top(true)
        .skip_taskbar(true)
        .resizable(true)
        .shadow(true)
        .center()
        .build()
    {
        no_transitions(&win);
        exclude_from_capture(&win);
    }
}

// MARK: seletor

pub fn open_selector(app: &AppHandle, m: &MonitorInfo) {
    let label = format!("select-{}", m.index);
    if let Some(w) = app.get_webview_window(&label) {
        let _ = w.close();
    }
    if let Ok(w) = WebviewWindowBuilder::new(app, &label, url(&format!("page=select&m={}", m.index)))
        .title("CodeShot — Seleção")
        .decorations(false)
        .resizable(false)
        .always_on_top(true)
        .skip_taskbar(true)
        .shadow(false)
        .visible(false)
        .build()
    {
        no_transitions(&w);
        let _ = w.set_position(PhysicalPosition::new(m.x, m.y));
        let _ = w.set_size(PhysicalSize::new(m.width, m.height));
        // a página chama show() quando a imagem congelada carregar
    }
}

pub fn close_selectors(app: &AppHandle) {
    for (label, w) in app.webview_windows() {
        if label.starts_with("select-") {
            let _ = w.close();
        }
    }
}

// MARK: Acesso Rápido

const QA_W: f64 = 260.0;
const QA_H: f64 = 186.0;
const QA_GAP: f64 = 12.0;

fn cursor_monitor(app: &AppHandle) -> Option<tauri::Monitor> {
    let pos = app.cursor_position().ok()?;
    let mons = app.available_monitors().ok()?;
    mons.iter()
        .find(|m| {
            let p = m.position();
            let s = m.size();
            pos.x >= p.x as f64 && pos.y >= p.y as f64 && pos.x < p.x as f64 + s.width as f64 && pos.y < p.y as f64 + s.height as f64
        })
        .cloned()
        .or_else(|| app.primary_monitor().ok().flatten())
}

pub fn show_quick(app: &AppHandle, item: &Item) {
    let Some(mon) = cursor_monitor(app) else { return };
    let scale = mon.scale_factor();
    let wa = mon.work_area();
    let stacked = app.webview_windows().keys().filter(|l| l.starts_with("quick-")).count() as f64;
    let w = (QA_W * scale) as i32;
    let h = (QA_H * scale) as i32;
    let margin = (16.0 * scale) as i32;
    let x = if settings::get(app).qa_side == "right" {
        wa.position.x + wa.size.width as i32 - w - margin
    } else {
        wa.position.x + margin
    };
    let y = wa.position.y + wa.size.height as i32 - margin - h - (stacked * (QA_H + QA_GAP) * scale) as i32;
    let label = format!("quick-{}", next());
    if let Ok(win) = WebviewWindowBuilder::new(app, &label, url(&format!("page=quick&id={}", enc(&item.id))))
        .title("CodeShot — Acesso Rápido")
        .decorations(false)
        .transparent(true)
        .resizable(false)
        .always_on_top(true)
        .skip_taskbar(true)
        .shadow(false)
        .focused(false)
        .inner_size(QA_W, QA_H)
        .build()
    {
        no_transitions(&win);
        let _ = win.set_position(PhysicalPosition::new(x, y));
        exclude_from_capture(&win);
    }
}

// MARK: gravação

pub fn show_recbar(app: &AppHandle, mon: &MonitorInfo, area: &Area, gif: bool) {
    let scale = mon.scale as f64;
    let (bw, bh) = (440.0, 60.0);
    let pw = (bw * scale) as i32;
    let ph = (bh * scale) as i32;
    let ax = mon.x + area.x as i32;
    let ay = mon.y + area.y as i32 + area.height as i32;
    let mut x = ax + area.width as i32 / 2 - pw / 2;
    let mut y = ay + (12.0 * scale) as i32;
    if y + ph > mon.y + mon.height as i32 {
        y = ay - area.height as i32 - ph - (12.0 * scale) as i32;
        if y < mon.y {
            y = mon.y + mon.height as i32 - ph - (60.0 * scale) as i32;
        }
    }
    x = x.clamp(mon.x, mon.x + mon.width as i32 - pw);
    if let Ok(win) = WebviewWindowBuilder::new(app, "recbar", url(&format!("page=recbar&gif={}", gif as u8)))
        .title("CodeShot — Gravando")
        .decorations(false)
        .transparent(true)
        .resizable(false)
        .always_on_top(true)
        .skip_taskbar(true)
        .shadow(false)
        .inner_size(bw, bh)
        .build()
    {
        no_transitions(&win);
        let _ = win.set_position(PhysicalPosition::new(x, y));
        exclude_from_capture(&win);
    }
}

pub fn close_recbar(app: &AppHandle) {
    if let Some(w) = app.get_webview_window("recbar") {
        let _ = w.close();
    }
}

// MARK: aviso

pub fn close_toast(app: &AppHandle) {
    if let Some(w) = app.get_webview_window("toast") {
        let _ = w.close();
    }
}

pub fn toast(app: &AppHandle, msg: &str) {
    if let Some(w) = app.get_webview_window("toast") {
        let _ = w.close();
    }
    let Some(mon) = cursor_monitor(app) else { return };
    let scale = mon.scale_factor();
    let wa = mon.work_area();
    let (tw, th) = (420.0, 64.0);
    let x = wa.position.x + (wa.size.width as i32 - (tw * scale) as i32) / 2;
    let y = wa.position.y + (wa.size.height as f64 * 0.82) as i32;
    if let Ok(win) = WebviewWindowBuilder::new(app, "toast", url(&format!("page=toast&msg={}", enc(msg))))
        .title("CodeShot")
        .decorations(false)
        .transparent(true)
        .resizable(false)
        .always_on_top(true)
        .skip_taskbar(true)
        .shadow(false)
        .focused(false)
        .inner_size(tw, th)
        .build()
    {
        no_transitions(&win);
        let _ = win.set_position(PhysicalPosition::new(x, y));
        exclude_from_capture(&win);
    }
}
