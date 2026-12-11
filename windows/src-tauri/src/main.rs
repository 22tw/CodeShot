// Sem console extra no Windows em release.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod actions;
mod capture;
mod clip;
mod history;
mod ocr;
mod record;
mod scroll;
mod settings;
mod ui;
mod updater;

use std::sync::Mutex;
use tauri::RunEvent;

/// Estado compartilhado do app.
#[derive(Default)]
pub struct AppState {
    pub frozen: Mutex<Vec<capture::Frozen>>,
    pub windows: Mutex<Vec<(usize, capture::WinRect)>>,
    pub mode: Mutex<Option<capture::Mode>>,
    /// Ações forçadas para a próxima captura (ex.: só copiar), no lugar de "Após a captura".
    pub forced: Mutex<Option<Vec<String>>>,
    pub last_area: Mutex<Option<capture::Area>>,
    pub settings: Mutex<settings::Settings>,
    pub recorder: Mutex<Option<record::Recording>>,
    pub scroll: Mutex<Option<scroll::Session>>,
    pub session: Mutex<capture::Session>,
    pub pool: Mutex<ui::Pool>,
    pub menu: Mutex<ui::MenuState>,
}

fn main() {
    tauri::Builder::default()
        // Uma instância só: abrir de novo (ou atualizar) não deixa duas cópias brigando pelos atalhos.
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| ui::open_settings(app)))
        .plugin(tauri_plugin_global_shortcut::Builder::new().build())
        .plugin(tauri_plugin_autostart::init(
            tauri_plugin_autostart::MacosLauncher::LaunchAgent,
            None,
        ))
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_updater::Builder::new().build())
        .plugin(tauri_plugin_drag::init())
        .manage(AppState::default())
        .setup(|app| {
            let handle = app.handle().clone();
            settings::init(&handle);
            ui::build_tray(&handle)?;
            settings::apply_shortcuts(&handle);
            history::cleanup(&handle);
            updater::start(&handle);
            ui::prewarm(&handle);
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            capture::selector_ready,
            capture::selection_frame,
            capture::finish_selection,
            capture::cancel_selection,
            settings::get_settings,
            settings::set_settings,
            settings::ffmpeg_status,
            history::history_list,
            history::history_delete,
            history::history_clear,
            history::read_image_b64,
            actions::perform_action,
            actions::item_action,
            actions::editor_save,
            record::recording_elapsed,
            record::stop_recording,
            record::recording_control,
            record::list_mics,
            scroll::scroll_status,
            scroll::scroll_preview,
            scroll::scroll_control,
            ui::warm_ready,
            ui::warm_ack,
            ui::show_focused,
            ui::show_inactive,
            ui::hide_inactive,
            ui::selector_show,
            ui::selector_hide,
            ui::tray_menu_state,
            ui::tray_menu_ready,
            ui::tray_menu_hide,
        ])
        .build(tauri::generate_context!())
        .expect("falha ao iniciar o CodeShot")
        .run(|_app, event| {
            // App de bandeja: fechar todas as janelas não encerra o processo.
            if let RunEvent::ExitRequested { api, code, .. } = event {
                if code.is_none() {
                    api.prevent_exit();
                }
            }
        });
}
