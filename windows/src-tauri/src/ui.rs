//! Janelas do app.
//!
//! Criar um WebView2 custa de meio a um segundo, e carregar a página mais um pouco. Para a
//! captura abrir na hora, as janelas usadas a cada captura (seletor, Acesso Rápido, editor,
//! fixar, aviso e menu da bandeja) são criadas ocultas no início, com a página já carregada,
//! e só recebem o conteúdo quando são usadas. Se uma delas não responder, cai no caminho
//! antigo (criar na hora).

use crate::{
    capture::{self, Area, MonitorInfo},
    history::Item,
    record, settings, AppState,
};
use serde::Serialize;
use std::{
    collections::{BTreeMap, HashSet},
    sync::atomic::{AtomicU32, Ordering},
    thread,
    time::{Duration, Instant},
};
use tauri::{
    tray::{MouseButtonState, TrayIconBuilder, TrayIconEvent},
    AppHandle, Emitter, LogicalSize, Manager, PhysicalPosition, PhysicalSize, WebviewUrl, WebviewWindow,
    WebviewWindowBuilder, Wry,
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

// MARK: Win32

#[cfg(windows)]
fn hwnd(w: &WebviewWindow) -> Option<windows::Win32::Foundation::HWND> {
    use raw_window_handle::{HasWindowHandle, RawWindowHandle};
    match w.window_handle().ok()?.as_raw() {
        RawWindowHandle::Win32(h) => Some(windows::Win32::Foundation::HWND(h.hwnd.get() as *mut core::ffi::c_void)),
        _ => None,
    }
}

/// Janelas auxiliares não aparecem em capturas nem gravações (Windows 10 2004+).
pub fn exclude_from_capture(w: &WebviewWindow) {
    #[cfg(windows)]
    if let Some(h) = hwnd(w) {
        use windows::Win32::UI::WindowsAndMessaging::{SetWindowDisplayAffinity, WDA_EXCLUDEFROMCAPTURE};
        unsafe {
            let _ = SetWindowDisplayAffinity(h, WDA_EXCLUDEFROMCAPTURE);
        }
    }
    #[cfg(not(windows))]
    let _ = w;
}

/// Sem animação de abrir/fechar (o Windows faz um "zoom" por padrão).
pub fn no_transitions(w: &WebviewWindow) {
    #[cfg(windows)]
    if let Some(h) = hwnd(w) {
        use windows::Win32::Graphics::Dwm::{DwmSetWindowAttribute, DWMWA_TRANSITIONS_FORCEDISABLED};
        let on: i32 = 1; // BOOL
        unsafe {
            let _ = DwmSetWindowAttribute(
                h,
                DWMWA_TRANSITIONS_FORCEDISABLED,
                &on as *const i32 as *const core::ffi::c_void,
                std::mem::size_of::<i32>() as u32,
            );
        }
    }
    #[cfg(not(windows))]
    let _ = w;
}

/// Mostra no topo. Com `activate`, também traz para a frente e pega o teclado.
///
/// Feito direto no Win32 (e escondido também pelo Win32, em `hide_raw`): o `show()` do Tauri
/// sempre ativa a janela, o que roubaria o foco do app em uso no caso do aviso e do Acesso Rápido.
pub fn show_raw(w: &WebviewWindow, activate: bool) {
    #[cfg(windows)]
    if let Some(h) = hwnd(w) {
        use windows::Win32::UI::{
            Input::KeyboardAndMouse::{
                MapVirtualKeyW, SendInput, INPUT, INPUT_KEYBOARD, KEYEVENTF_EXTENDEDKEY, KEYEVENTF_KEYUP,
                MAPVK_VK_TO_VSC, VK_LMENU, VK_MENU,
            },
            WindowsAndMessaging::{
                SetForegroundWindow, SetWindowPos, ShowWindow, HWND_TOPMOST, SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOSIZE,
                SW_SHOW, SW_SHOWNOACTIVATE,
            },
        };
        unsafe {
            let _ = ShowWindow(h, if activate { SW_SHOW } else { SW_SHOWNOACTIVATE });
            let _ = SetWindowPos(h, Some(HWND_TOPMOST), 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
            if activate && !SetForegroundWindow(h).as_bool() {
                // O Windows só deixa trazer para a frente quem recebeu a última entrada. Um Alt
                // simulado libera (mesmo truque do tao).
                let sc = MapVirtualKeyW(u32::from(VK_MENU.0), MAPVK_VK_TO_VSC) as u16;
                let mut inputs: [INPUT; 2] = std::mem::zeroed();
                for (i, up) in [(0usize, false), (1, true)] {
                    inputs[i].r#type = INPUT_KEYBOARD;
                    inputs[i].Anonymous.ki.wVk = VK_LMENU;
                    inputs[i].Anonymous.ki.wScan = sc;
                    inputs[i].Anonymous.ki.dwFlags =
                        if up { KEYEVENTF_EXTENDEDKEY | KEYEVENTF_KEYUP } else { KEYEVENTF_EXTENDEDKEY };
                }
                SendInput(&inputs, std::mem::size_of::<INPUT>() as i32);
                let _ = SetForegroundWindow(h);
            }
        }
        return;
    }
    let _ = if activate { w.show().and_then(|_| w.set_focus()) } else { w.show() };
}

pub fn hide_raw(w: &WebviewWindow) {
    #[cfg(windows)]
    if let Some(h) = hwnd(w) {
        use windows::Win32::UI::WindowsAndMessaging::{ShowWindow, SW_HIDE};
        unsafe {
            let _ = ShowWindow(h, SW_HIDE);
        }
        return;
    }
    let _ = w.hide();
}

/// Leva o teclado para dentro da página. Janela criada oculta e mostrada depois fica com o foco
/// na moldura, e atalhos como Ctrl+C não chegam no editor.
fn focus_webview(w: &WebviewWindow) {
    let _ = AsRef::<tauri::Webview>::as_ref(w).set_focus();
}

/// Mostra, ativa e põe o foco do teclado na página (editor, fixar).
#[tauri::command]
pub async fn show_focused(window: WebviewWindow) {
    let _ = window.show();
    let _ = window.set_focus();
    focus_webview(&window);
}

#[tauri::command]
pub async fn show_inactive(window: WebviewWindow) {
    show_raw(&window, false);
}

#[tauri::command]
pub async fn hide_inactive(window: WebviewWindow) {
    hide_raw(&window);
}

// MARK: janelas pré-carregadas

#[derive(Clone, Copy, PartialEq, Eq)]
enum Kind {
    Quick,
    Editor,
    Pin,
    /// Aviso: fica no pool só para marcar quando está pronto; nunca é retirado.
    Toast,
}

impl Kind {
    fn page(self) -> &'static str {
        match self {
            Kind::Quick => "quick",
            Kind::Editor => "editor",
            Kind::Pin => "pin",
            Kind::Toast => "toast",
        }
    }
}

/// Janelas criadas de antemão: (rótulo, tipo, página carregada).
#[derive(Default)]
pub struct Pool {
    entries: Vec<(String, Kind, bool)>,
    /// Janelas que receberam conteúdo e ainda não confirmaram (vigiadas pelo plano B).
    awaiting: HashSet<String>,
}

/// Editor largo e baixo (a barra fica toda numa linha só no topo).
const EDITOR_W: f64 = 1640.0;
const EDITOR_H: f64 = 820.0;

/// Tamanho do editor para o monitor do cursor, sem passar de 92% x 88% da área útil.
fn editor_size(app: &AppHandle) -> LogicalSize<f64> {
    match cursor_monitor(app) {
        Some(m) => {
            let s = m.scale_factor();
            let wa = m.work_area().size;
            LogicalSize::new(EDITOR_W.min(wa.width as f64 / s * 0.92), EDITOR_H.min(wa.height as f64 / s * 0.88))
        }
        None => LogicalSize::new(EDITOR_W, EDITOR_H),
    }
}

const QA_W: f64 = 260.0;
const QA_H: f64 = 186.0;
const QA_GAP: f64 = 12.0;

fn builder<'a>(app: &'a AppHandle, kind: Kind, label: &str, query: &str) -> WebviewWindowBuilder<'a, Wry, AppHandle> {
    let b = WebviewWindowBuilder::new(app, label, url(query));
    match kind {
        Kind::Quick => b
            .title("CodeShot — Acesso Rápido")
            .decorations(false)
            .transparent(true)
            .resizable(false)
            .always_on_top(true)
            .skip_taskbar(true)
            .shadow(false)
            .focused(false)
            .inner_size(QA_W, QA_H),
        Kind::Editor => b
            .title("CodeShot — Editor")
            .inner_size(EDITOR_W, EDITOR_H)
            .min_inner_size(900.0, 560.0)
            .center()
            .focused(true),
        Kind::Pin => b
            .title("CodeShot — Fixado")
            .decorations(false)
            .always_on_top(true)
            .skip_taskbar(true)
            .resizable(true)
            .shadow(true)
            .center(),
        Kind::Toast => b,
    }
}

fn prepare(kind: Kind, w: &WebviewWindow) {
    no_transitions(w);
    if kind != Kind::Editor {
        exclude_from_capture(w);
    }
}

fn warm(app: &AppHandle, kind: Kind) {
    let label = format!("{}-{}", kind.page(), next());
    let query = format!("page={}&pool=1", kind.page());
    if let Ok(w) = builder(app, kind, &label, &query).visible(false).build() {
        prepare(kind, &w);
        app.state::<AppState>().pool.lock().unwrap().entries.push((label, kind, false));
    }
}

/// Repõe a janela usada um pouco depois, para não disputar o processador com a que acabou de abrir.
fn replenish(app: &AppHandle, kind: Kind) {
    let app = app.clone();
    thread::spawn(move || {
        thread::sleep(Duration::from_millis(1500));
        let app2 = app.clone();
        let _ = app.run_on_main_thread(move || warm(&app2, kind));
    });
}

/// Pega uma janela pronta do tipo pedido (e agenda outra no lugar).
fn take(app: &AppHandle, kind: Kind) -> Option<WebviewWindow> {
    let st = app.state::<AppState>();
    let mut pool = st.pool.lock().unwrap();
    pool.entries.retain(|(l, _, _)| app.get_webview_window(l).is_some());
    let loading = pool.entries.iter().any(|(_, k, ready)| *k == kind && !*ready);
    let found = pool.entries.iter().position(|(_, k, ready)| *k == kind && *ready);
    let w = found.map(|i| pool.entries.remove(i)).and_then(|(l, _, _)| app.get_webview_window(&l));
    drop(pool);
    if !loading {
        replenish(app, kind);
    }
    w
}

/// Entrega o conteúdo a uma janela pronta. Se a página não confirmar a tempo, descarta a janela
/// e abre pelo caminho antigo.
fn claim(app: &AppHandle, w: &WebviewWindow, query: String, fallback: impl FnOnce(&AppHandle) + Send + 'static) {
    let label = w.label().to_string();
    app.state::<AppState>().pool.lock().unwrap().awaiting.insert(label.clone());
    let _ = app.emit_to(label.as_str(), "warm:load", query);
    let app = app.clone();
    thread::spawn(move || {
        thread::sleep(Duration::from_millis(1200));
        let missed = app.state::<AppState>().pool.lock().unwrap().awaiting.remove(&label);
        if missed {
            let app2 = app.clone();
            let _ = app.run_on_main_thread(move || {
                if let Some(w) = app2.get_webview_window(&label) {
                    let _ = w.destroy();
                }
                fallback(&app2);
            });
        }
    });
}

/// A página de uma janela pré-carregada terminou de carregar.
#[tauri::command]
pub fn warm_ready(app: AppHandle, window: WebviewWindow) {
    let st = app.state::<AppState>();
    let mut pool = st.pool.lock().unwrap();
    if let Some(e) = pool.entries.iter_mut().find(|(l, _, _)| l == window.label()) {
        e.2 = true;
    }
}

/// A página recebeu o conteúdo (o plano B não precisa agir).
#[tauri::command]
pub fn warm_ack(app: AppHandle, window: WebviewWindow) {
    app.state::<AppState>().pool.lock().unwrap().awaiting.remove(window.label());
}

/// Cria as janelas de uso frequente logo depois de iniciar, uma de cada vez.
pub fn prewarm(app: &AppHandle) {
    let app = app.clone();
    thread::spawn(move || {
        let steps: [fn(&AppHandle); 6] = [
            warm_menu,
            warm_selectors,
            warm_toast,
            |a| warm(a, Kind::Quick),
            |a| warm(a, Kind::Editor),
            |a| warm(a, Kind::Pin),
        ];
        for step in steps {
            let a = app.clone();
            let _ = app.run_on_main_thread(move || step(&a));
            thread::sleep(Duration::from_millis(300));
        }
    });
}

// MARK: bandeja

const MENU_W: f64 = 320.0;

#[derive(Default)]
pub struct MenuState {
    ready: bool,
    /// Altura do conteúdo, em pixels lógicos (medida pela página).
    height: f64,
    hidden_at: Option<Instant>,
    /// Geração do vigia de cliques: um vigia novo encerra o anterior.
    watch: u64,
    /// Clique na bandeja antes de a página carregar: abre quando ficar pronta.
    pending: Option<(f64, f64)>,
}

#[derive(Clone, Serialize)]
pub struct MenuInfo {
    recording: bool,
    shortcuts: BTreeMap<String, String>,
    version: String,
}

fn menu_info(app: &AppHandle) -> MenuInfo {
    MenuInfo {
        recording: record::is_recording(app),
        shortcuts: settings::get(app).shortcuts,
        version: app.package_info().version.to_string(),
    }
}

fn warm_menu(app: &AppHandle) {
    if app.get_webview_window("menu").is_some() {
        return;
    }
    if let Ok(w) = WebviewWindowBuilder::new(app, "menu", url("page=menu"))
        .title("CodeShot")
        .decorations(false)
        .transparent(true)
        .resizable(false)
        .always_on_top(true)
        .skip_taskbar(true)
        .shadow(false)
        .visible(false)
        .focused(false)
        .inner_size(MENU_W, 600.0)
        .build()
    {
        no_transitions(&w);
        exclude_from_capture(&w);
    }
}

pub fn build_tray(app: &AppHandle) -> tauri::Result<()> {
    let mut b = TrayIconBuilder::with_id("main")
        .tooltip("CodeShot")
        .show_menu_on_left_click(false)
        .on_tray_icon_event(|tray, ev| {
            if let TrayIconEvent::Click { button_state: MouseButtonState::Up, position, .. } = ev {
                toggle_menu(tray.app_handle(), position.x, position.y);
            }
        });
    if let Some(icon) = app.default_window_icon() {
        b = b.icon(icon.clone());
    }
    b.build(app)?;
    Ok(())
}

fn toggle_menu(app: &AppHandle, x: f64, y: f64) {
    let Some(w) = app.get_webview_window("menu") else {
        app.state::<AppState>().menu.lock().unwrap().pending = Some((x, y));
        warm_menu(app);
        return;
    };
    if w.is_visible().unwrap_or(false) {
        return hide_menu(app);
    }
    {
        let st = app.state::<AppState>();
        let mut m = st.menu.lock().unwrap();
        // O clique no ícone tira o foco do menu (que fecha) antes de chegar aqui: não reabrir.
        if m.hidden_at.is_some_and(|t| t.elapsed() < Duration::from_millis(350)) {
            return;
        }
        if !m.ready {
            m.pending = Some((x, y));
            return;
        }
    }
    show_menu_at(app, &w, x, y);
}

fn show_menu_at(app: &AppHandle, w: &WebviewWindow, x: f64, y: f64) {
    let Some(mon) = app
        .monitor_from_point(x, y)
        .ok()
        .flatten()
        .or_else(|| app.primary_monitor().ok().flatten())
    else {
        return;
    };
    let scale = mon.scale_factor();
    let wa = mon.work_area();
    let h_logical = app.state::<AppState>().menu.lock().unwrap().height.max(200.0);
    let pw = (MENU_W * scale).round() as i32;
    let ph = ((h_logical * scale).round() as i32).min(wa.size.height as i32);
    // Acima do cursor e centrado nele, sempre dentro da área útil (funciona com a barra de
    // tarefas em qualquer borda).
    let left = wa.position.x;
    let top = wa.position.y;
    let right = left + wa.size.width as i32 - pw;
    let bottom = top + wa.size.height as i32 - ph;
    let px = ((x as i32) - pw / 2).clamp(left, right.max(left));
    let py = ((y as i32) - ph).clamp(top, bottom.max(top));
    let _ = app.emit_to("menu", "menu:update", menu_info(app));
    let _ = w.set_size(PhysicalSize::new(pw as u32, ph as u32));
    let _ = w.set_position(PhysicalPosition::new(px, py));
    let _ = w.show();
    let _ = w.set_focus();
    focus_webview(w);
    watch_outside_clicks(app);
}

/// Fecha o menu num clique fora dele.
///
/// Não dá para confiar no foco: janela aberta pela bandeja às vezes não recebe o foco (e nunca
/// "perde" para fechar), às vezes recebe e a barra de tarefas toma de volta. Então, enquanto o
/// menu está aberto, os botões do mouse são lidos direto, a cada 20 ms.
fn watch_outside_clicks(app: &AppHandle) {
    let gen = {
        let st = app.state::<AppState>();
        let mut m = st.menu.lock().unwrap();
        m.watch += 1;
        m.watch
    };
    #[cfg(windows)]
    {
        let app = app.clone();
        thread::spawn(move || {
            use windows::Win32::{
                Foundation::{POINT, RECT},
                UI::{
                    Input::KeyboardAndMouse::{GetAsyncKeyState, VK_LBUTTON, VK_MBUTTON, VK_RBUTTON},
                    WindowsAndMessaging::{GetCursorPos, GetWindowRect},
                },
            };
            let pressed = || {
                [VK_LBUTTON, VK_RBUTTON, VK_MBUTTON]
                    .iter()
                    .any(|k| unsafe { GetAsyncKeyState(k.0 as i32) } as u16 & 0x8000 != 0)
            };
            let mut was = pressed();
            loop {
                thread::sleep(Duration::from_millis(20));
                if app.state::<AppState>().menu.lock().unwrap().watch != gen {
                    return;
                }
                let Some(w) = app.get_webview_window("menu") else { return };
                if !w.is_visible().unwrap_or(false) {
                    return;
                }
                let now = pressed();
                if now && !was {
                    let mut p = POINT::default();
                    let mut r = RECT::default();
                    let inside = unsafe {
                        GetCursorPos(&mut p).is_ok()
                            && hwnd(&w).is_some_and(|h| GetWindowRect(h, &mut r).is_ok())
                            && p.x >= r.left
                            && p.x < r.right
                            && p.y >= r.top
                            && p.y < r.bottom
                    };
                    if !inside {
                        // Marca a hora: se o clique foi no ícone da bandeja, ele não reabre o menu.
                        let a = app.clone();
                        let _ = app.run_on_main_thread(move || hide_menu(&a));
                        return;
                    }
                }
                was = now;
            }
        });
    }
    #[cfg(not(windows))]
    let _ = gen;
}

pub fn hide_menu(app: &AppHandle) {
    if let Some(w) = app.get_webview_window("menu") {
        app.state::<AppState>().menu.lock().unwrap().hidden_at = Some(Instant::now());
        let _ = w.hide();
    }
}

/// Atualiza o menu aberto (ou o próximo a abrir) com atalhos e estado da gravação.
pub fn refresh_menu(app: &AppHandle) {
    let _ = app.emit_to("menu", "menu:update", menu_info(app));
}

#[tauri::command]
pub fn tray_menu_state(app: AppHandle) -> MenuInfo {
    menu_info(&app)
}

#[tauri::command]
pub fn tray_menu_ready(app: AppHandle, height: f64) {
    let pending = {
        let st = app.state::<AppState>();
        let mut m = st.menu.lock().unwrap();
        m.ready = true;
        m.height = height;
        m.pending.take()
    };
    if let (Some((x, y)), Some(w)) = (pending, app.get_webview_window("menu")) {
        show_menu_at(&app, &w, x, y);
    }
}

#[tauri::command]
pub fn tray_menu_hide(app: AppHandle) {
    hide_menu(&app);
}

pub fn set_tray_recording(app: &AppHandle, on: bool) {
    if let Some(t) = app.tray_by_id("main") {
        let _ = t.set_tooltip(Some(if on { "CodeShot — gravando (clique em Gravar tela para parar)" } else { "CodeShot" }));
    }
    refresh_menu(app);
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
    let query = format!("page=editor&id={}", enc(id));
    if let Some(w) = take(app, Kind::Editor) {
        let _ = w.set_size(editor_size(app));
        let _ = w.center();
        let q = query.clone();
        claim(app, &w, query, move |app| build_editor(app, &q));
        return;
    }
    build_editor(app, &query);
}

fn build_editor(app: &AppHandle, query: &str) {
    let label = format!("editor-{}", next());
    let size = editor_size(app);
    if let Ok(w) = builder(app, Kind::Editor, &label, query).inner_size(size.width, size.height).build() {
        prepare(Kind::Editor, &w);
        let _ = w.set_focus();
    }
}

pub fn open_pin(app: &AppHandle, item: &Item) {
    let scale = app.primary_monitor().ok().flatten().map(|m| m.scale_factor()).unwrap_or(1.0);
    let (w, h) = (item.width as f64 / scale, item.height as f64 / scale);
    let f = (900.0 / w).min(700.0 / h).min(1.0);
    let size = LogicalSize::new(w * f, h * f);
    let query = format!("page=pin&id={}", enc(&item.id));
    if let Some(win) = take(app, Kind::Pin) {
        let _ = win.set_size(size);
        let _ = win.center();
        let q = query.clone();
        claim(app, &win, query, move |app| build_pin(app, &q, size));
        return;
    }
    build_pin(app, &query, size);
}

fn build_pin(app: &AppHandle, query: &str, size: LogicalSize<f64>) {
    let label = format!("pin-{}", next());
    if let Ok(w) = builder(app, Kind::Pin, &label, query).inner_size(size.width, size.height).build() {
        prepare(Kind::Pin, &w);
    }
}

// MARK: seletor

pub fn ensure_selector(app: &AppHandle, m: &MonitorInfo) -> Option<WebviewWindow> {
    let label = format!("select-{}", m.index);
    let w = match app.get_webview_window(&label) {
        Some(w) => w,
        None => {
            let w = WebviewWindowBuilder::new(app, &label, url(&format!("page=select&m={}", m.index)))
                .title("CodeShot — Seleção")
                .decorations(false)
                .resizable(false)
                .always_on_top(true)
                .skip_taskbar(true)
                .shadow(false)
                .transparent(true)
                .visible(false)
                .focused(false)
                .build()
                .ok()?;
            no_transitions(&w);
            w
        }
    };
    let _ = w.set_position(PhysicalPosition::new(m.x, m.y));
    let _ = w.set_size(PhysicalSize::new(m.width, m.height));
    Some(w)
}

fn warm_selectors(app: &AppHandle) {
    for m in capture::monitors() {
        ensure_selector(app, &m);
    }
}

/// Fecha seletores de monitores que não existem mais.
pub fn close_selectors_from(app: &AppHandle, count: usize) {
    for (label, w) in app.webview_windows() {
        if label.strip_prefix("select-").and_then(|i| i.parse::<usize>().ok()).is_some_and(|i| i >= count) {
            let _ = w.destroy();
        }
    }
}

pub fn selectors_visible(app: &AppHandle) -> bool {
    app.webview_windows()
        .iter()
        .any(|(l, w)| l.starts_with("select-") && w.is_visible().unwrap_or(false))
}

/// A página do seletor já desenhou o quadro congelado.
#[tauri::command]
pub async fn selector_show(window: WebviewWindow, focus: bool) {
    show_raw(&window, focus);
    if focus {
        focus_webview(&window);
    }
}

#[tauri::command]
pub async fn selector_hide(window: WebviewWindow) {
    hide_raw(&window);
}

/// Encerra a seleção: cada página limpa a tela e se esconde. Se alguma não fizer isso
/// (WebView travada), esconde por aqui.
pub fn hide_selectors(app: &AppHandle) {
    let id = app.state::<AppState>().session.lock().unwrap().id;
    for label in app.webview_windows().into_keys().filter(|l| l.starts_with("select-")) {
        let _ = app.emit_to(label.as_str(), "select:end", id);
    }
    let app = app.clone();
    thread::spawn(move || {
        thread::sleep(Duration::from_millis(400));
        let st = app.state::<AppState>();
        if st.session.lock().unwrap().id != id || st.mode.lock().unwrap().is_some() {
            return;
        }
        for (l, w) in app.webview_windows() {
            if l.starts_with("select-") && w.is_visible().unwrap_or(false) {
                hide_raw(&w);
            }
        }
    });
}

// MARK: Acesso Rápido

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
    let stacked = {
        let st = app.state::<AppState>();
        let pool = st.pool.lock().unwrap();
        app.webview_windows()
            .keys()
            .filter(|l| l.starts_with("quick-") && !pool.entries.iter().any(|(p, _, _)| p == *l))
            .count() as f64
    };
    let w = (QA_W * scale) as i32;
    let h = (QA_H * scale) as i32;
    let margin = (16.0 * scale) as i32;
    let x = if settings::get(app).qa_side == "right" {
        wa.position.x + wa.size.width as i32 - w - margin
    } else {
        wa.position.x + margin
    };
    let y = wa.position.y + wa.size.height as i32 - margin - h - (stacked * (QA_H + QA_GAP) * scale) as i32;
    let pos = PhysicalPosition::new(x, y);
    let query = format!("page=quick&id={}", enc(&item.id));
    if let Some(win) = take(app, Kind::Quick) {
        let _ = win.set_position(pos);
        let _ = win.set_size(PhysicalSize::new(w as u32, h as u32));
        let q = query.clone();
        claim(app, &win, query, move |app| build_quick(app, &q, pos));
        return;
    }
    build_quick(app, &query, pos);
}

fn build_quick(app: &AppHandle, query: &str, pos: PhysicalPosition<i32>) {
    let label = format!("quick-{}", next());
    if let Ok(win) = builder(app, Kind::Quick, &label, query).build() {
        prepare(Kind::Quick, &win);
        let _ = win.set_position(pos);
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

// MARK: captura com rolagem

/// Borda da área (não recebe cliques e não aparece nas capturas).
pub fn show_scroll_frame(app: &AppHandle, mon: &MonitorInfo, area: &Area) {
    let b = (3.0 * mon.scale as f64).round() as i32;
    let (x, y) = (mon.x + area.x as i32 - b, mon.y + area.y as i32 - b);
    let (w, h) = (area.width + 2 * b as u32, area.height + 2 * b as u32);
    if let Ok(win) = WebviewWindowBuilder::new(app, "scrollframe", url(&format!("page=scrollframe&b={b}")))
        .title("CodeShot — Área de rolagem")
        .decorations(false)
        .transparent(true)
        .resizable(false)
        .always_on_top(true)
        .skip_taskbar(true)
        .shadow(false)
        .focused(false)
        .visible(false)
        .build()
    {
        no_transitions(&win);
        exclude_from_capture(&win);
        let _ = win.set_position(PhysicalPosition::new(x, y));
        let _ = win.set_size(PhysicalSize::new(w, h));
        let _ = win.set_ignore_cursor_events(true);
        let _ = win.show();
    }
}

/// Painel de controle da captura com rolagem, abaixo da área (ou acima / dentro).
pub fn show_scrollbar(app: &AppHandle, mon: &MonitorInfo, area: &Area) {
    let scale = mon.scale as f64;
    let (bw, bh) = (700.0, 84.0);
    let pw = (bw * scale) as i32;
    let ph = (bh * scale) as i32;
    let gap = (12.0 * scale) as i32;
    let (ax, ay) = (mon.x + area.x as i32, mon.y + area.y as i32);
    let (aw, ah) = (area.width as i32, area.height as i32);
    let mut x = ax + aw / 2 - pw / 2;
    let mut y = ay + ah + gap;
    if y + ph > mon.y + mon.height as i32 {
        y = ay - ph - gap;
        if y < mon.y {
            y = ay + ah - ph - gap;
        }
    }
    x = x.clamp(mon.x, mon.x + mon.width as i32 - pw);
    if let Ok(win) = WebviewWindowBuilder::new(app, "scrollbar", url("page=scrollbar"))
        .title("CodeShot — Captura com rolagem")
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
        exclude_from_capture(&win);
        let _ = win.set_position(PhysicalPosition::new(x, y));
    }
}

pub fn close_scroll_windows(app: &AppHandle) {
    for l in ["scrollframe", "scrollbar"] {
        if let Some(w) = app.get_webview_window(l) {
            let _ = w.close();
        }
    }
}

pub fn close_recbar(app: &AppHandle) {
    if let Some(w) = app.get_webview_window("recbar") {
        let _ = w.close();
    }
}

// MARK: aviso

const TOAST_W: f64 = 420.0;
const TOAST_H: f64 = 64.0;

/// Aviso permanente (oculto entre um uso e outro). Pronto quando a página chama `warm_ready`.
fn warm_toast(app: &AppHandle) {
    if app.get_webview_window("toast").is_some() {
        return;
    }
    if let Ok(w) = toast_builder(app, "toast", "page=toast&persist=1").visible(false).build() {
        no_transitions(&w);
        exclude_from_capture(&w);
        app.state::<AppState>().pool.lock().unwrap().entries.push(("toast".into(), Kind::Toast, false));
    }
}

fn toast_builder<'a>(app: &'a AppHandle, label: &str, query: &str) -> WebviewWindowBuilder<'a, Wry, AppHandle> {
    WebviewWindowBuilder::new(app, label, url(query))
        .title("CodeShot")
        .decorations(false)
        .transparent(true)
        .resizable(false)
        .always_on_top(true)
        .skip_taskbar(true)
        .shadow(false)
        .focused(false)
        .inner_size(TOAST_W, TOAST_H)
}

fn toast_ready(app: &AppHandle) -> bool {
    app.state::<AppState>().pool.lock().unwrap().entries.iter().any(|(l, _, r)| l == "toast" && *r)
}

pub fn close_toast(app: &AppHandle) {
    for (label, w) in app.webview_windows() {
        if label == "toast" {
            hide_raw(&w);
        } else if label.starts_with("toast-") {
            let _ = w.close();
        }
    }
}

pub fn toast(app: &AppHandle, msg: &str) {
    let Some(mon) = cursor_monitor(app) else { return };
    let scale = mon.scale_factor();
    let wa = mon.work_area();
    let (pw, ph) = ((TOAST_W * scale) as i32, (TOAST_H * scale) as i32);
    let pos = PhysicalPosition::new(
        wa.position.x + (wa.size.width as i32 - pw) / 2,
        wa.position.y + (wa.size.height as f64 * 0.82) as i32,
    );
    if let (true, Some(w)) = (toast_ready(app), app.get_webview_window("toast")) {
        let _ = w.set_position(pos);
        let _ = w.set_size(PhysicalSize::new(pw as u32, ph as u32));
        let _ = app.emit_to("toast", "toast:show", msg);
        return;
    }
    // Ainda carregando: aviso avulso, que se fecha sozinho.
    for (label, w) in app.webview_windows() {
        if label.starts_with("toast-") {
            let _ = w.close();
        }
    }
    let label = format!("toast-{}", next());
    if let Ok(win) = toast_builder(app, &label, &format!("page=toast&msg={}", enc(msg))).build() {
        no_transitions(&win);
        let _ = win.set_position(pos);
        exclude_from_capture(&win);
    }
}
