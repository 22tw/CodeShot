use crate::{actions, AppState};
use serde::{Deserialize, Serialize};
use std::{collections::BTreeMap, fs, path::PathBuf};
use tauri::{AppHandle, Manager};
use tauri_plugin_autostart::ManagerExt as _;
use tauri_plugin_global_shortcut::{GlobalShortcutExt, ShortcutState};

#[derive(Clone, Serialize, Deserialize)]
#[serde(default)]
pub struct Settings {
    pub autostart: bool,
    pub export_dir: String,
    /// "quick", "copy", "save", "editor", "pin"
    pub after_capture: Vec<String>,
    pub after_recording: Vec<String>,
    pub format: String,
    pub jpeg_quality: u8,
    pub file_pattern: String,
    pub self_timer: u32,
    pub qa_side: String,
    pub qa_auto_close: bool,
    pub qa_interval: u32,
    pub video_fps: u32,
    pub show_cursor: bool,
    pub gif_fps: u32,
    pub gif_width: u32,
    pub history_days: u32,
    pub ocr_keep_breaks: bool,
    pub shortcuts: BTreeMap<String, String>,
    /// Opacidade do escurecimento fora da seleção (0–0.6).
    pub overlay_dim: f32,
    /// Guias em cruz no seletor: "off", "always" ou "ctrl" (ao segurar Ctrl).
    pub crosshair: String,
    /// Lupa de pixels no seletor.
    pub magnifier: bool,
    /// Ctrl+C / Ctrl+S no editor também fecham o editor.
    pub editor_close_after_export: bool,
    /// Gravação: microfone.
    pub record_mic: bool,
    /// Nome DirectShow do microfone ("" = primeiro disponível).
    pub mic_device: String,
    /// Contagem regressiva de 3 s antes de gravar.
    pub show_countdown: bool,
    /// Procurar atualizações automaticamente.
    pub auto_update: bool,
    /// Versão que o usuário pediu para pular.
    pub skipped_version: String,
}

/// Atalhos padrão. Novos atalhos entram automaticamente em configurações antigas.
pub const DEFAULT_SHORTCUTS: &[(&str, &str)] = &[
    ("all_in_one", "Ctrl+Shift+1"),
    ("capture_area", "Ctrl+Shift+2"),
    ("capture_fullscreen", "Ctrl+Shift+3"),
    ("capture_window", "Ctrl+Shift+4"),
    ("capture_previous", "Ctrl+Shift+5"),
    ("capture_text", "Ctrl+Shift+6"),
    ("capture_scrolling", "Ctrl+Shift+9"),
    ("record_video", "Ctrl+Shift+7"),
    ("record_gif", "Ctrl+Shift+8"),
    ("copy_area", "Ctrl+Shift+Alt+2"),
    ("copy_fullscreen", "Ctrl+Shift+Alt+3"),
    ("copy_window", "Ctrl+Shift+Alt+4"),
    ("self_timer", ""),
    ("open_history", ""),
    ("open_editor", ""),
];

impl Default for Settings {
    fn default() -> Self {
        let pictures = std::env::var("USERPROFILE")
            .map(|h| PathBuf::from(h).join("Pictures").join("CodeShot"))
            .unwrap_or_else(|_| std::env::temp_dir().join("CodeShot"));
        let shortcuts = DEFAULT_SHORTCUTS.iter().map(|(a, k)| (a.to_string(), k.to_string())).collect();
        Self {
            autostart: false,
            export_dir: pictures.to_string_lossy().into_owned(),
            after_capture: vec!["quick".into(), "copy".into()],
            after_recording: vec!["quick".into()],
            format: "png".into(),
            jpeg_quality: 90,
            file_pattern: "CodeShot {YYYY}-{MM}-{DD} às {hh}.{mm}.{ss}".into(),
            self_timer: 5,
            qa_side: "left".into(),
            qa_auto_close: false,
            qa_interval: 15,
            video_fps: 30,
            show_cursor: true,
            gif_fps: 15,
            gif_width: 800,
            history_days: 7,
            ocr_keep_breaks: true,
            shortcuts,
            overlay_dim: 0.2,
            crosshair: "off".into(),
            magnifier: false,
            editor_close_after_export: true,
            record_mic: false,
            mic_device: String::new(),
            show_countdown: true,
            auto_update: true,
            skipped_version: String::new(),
        }
    }
}

fn path(app: &AppHandle) -> PathBuf {
    app.path()
        .app_config_dir()
        .unwrap_or_else(|_| std::env::temp_dir())
        .join("settings.json")
}

pub fn init(app: &AppHandle) {
    let mut s = fs::read_to_string(path(app))
        .ok()
        .and_then(|t| serde_json::from_str::<Settings>(&t).ok())
        .unwrap_or_default();
    // Ações novas ganham o atalho padrão sem mexer nos que o usuário já configurou.
    for (a, k) in DEFAULT_SHORTCUTS {
        s.shortcuts.entry(a.to_string()).or_insert_with(|| k.to_string());
    }
    *app.state::<AppState>().settings.lock().unwrap() = s;
}

pub fn get(app: &AppHandle) -> Settings {
    app.state::<AppState>().settings.lock().unwrap().clone()
}

/// Grava e aplica sem reregistrar atalhos (uso interno).
pub fn save(app: &AppHandle, s: Settings) -> Result<(), String> {
    persist(app, &s)?;
    *app.state::<AppState>().settings.lock().unwrap() = s;
    Ok(())
}

fn persist(app: &AppHandle, s: &Settings) -> Result<(), String> {
    let p = path(app);
    if let Some(d) = p.parent() {
        fs::create_dir_all(d).map_err(|e| e.to_string())?;
    }
    fs::write(p, serde_json::to_string_pretty(s).map_err(|e| e.to_string())?).map_err(|e| e.to_string())
}

/// Registra todos os atalhos globais. Devolve os que falharam (ex.: já usados por outro app).
pub fn apply_shortcuts(app: &AppHandle) -> Vec<String> {
    let gs = app.global_shortcut();
    let _ = gs.unregister_all();
    let mut failed = vec![];
    for (action, accel) in get(app).shortcuts {
        if accel.trim().is_empty() {
            continue;
        }
        let a = action.clone();
        let r = gs.on_shortcut(accel.as_str(), move |app, _shortcut, event| {
            if event.state() == ShortcutState::Pressed {
                actions::perform(app, &a);
            }
        });
        if r.is_err() {
            failed.push(accel);
        }
    }
    failed
}

#[tauri::command]
pub fn get_settings(app: AppHandle) -> Settings {
    get(&app)
}

/// Salva e aplica. Devolve atalhos que não puderam ser registrados.
#[tauri::command]
pub fn set_settings(app: AppHandle, settings: Settings) -> Result<Vec<String>, String> {
    let old = get(&app);
    persist(&app, &settings)?;
    *app.state::<AppState>().settings.lock().unwrap() = settings.clone();
    if old.autostart != settings.autostart {
        let al = app.autolaunch();
        let _ = if settings.autostart { al.enable() } else { al.disable() };
    }
    let failed = apply_shortcuts(&app);
    crate::ui::refresh_menu(&app);
    Ok(failed)
}

#[tauri::command]
pub fn ffmpeg_status() -> Option<String> {
    crate::record::ffmpeg().map(|p| p.to_string_lossy().into_owned())
}
