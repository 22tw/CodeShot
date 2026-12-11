use crate::{
    capture::{self, e, Mode},
    clip, history, record, ui,
};
use base64::Engine as _;
use std::{fs, path::PathBuf};
use tauri::AppHandle;
use tauri_plugin_dialog::DialogExt;

/// Ponto único de despacho: bandeja, atalhos globais e botões da interface.
pub fn perform(app: &AppHandle, action: &str) {
    match action {
        "all_in_one" => capture::begin(app, Mode::AllInOne),
        "capture_area" => capture::begin(app, Mode::Area),
        "copy_area" => capture::begin_forced(app, Mode::Area, Some(vec!["copy".into()])),
        "copy_window" => capture::begin_forced(app, Mode::Window, Some(vec!["copy".into()])),
        "copy_fullscreen" => capture::capture_fullscreen(app, Some(vec!["copy".into()])),
        "capture_window" => capture::begin(app, Mode::Window),
        "capture_text" => capture::begin(app, Mode::Ocr),
        "self_timer" => capture::begin(app, Mode::Timer),
        "capture_scrolling" => {
            if !crate::scroll::active(app) {
                capture::begin(app, Mode::Scrolling)
            }
        }
        "capture_previous" => capture::capture_previous(app),
        "capture_fullscreen" => capture::capture_fullscreen(app, None),
        "record_video" | "record_gif" => {
            if record::is_recording(app) {
                record::stop(app)
            } else {
                capture::begin(app, if action == "record_gif" { Mode::Gif } else { Mode::Video })
            }
        }
        "stop_recording" => record::stop(app),
        "open_history" => ui::open_history(app),
        "open_settings" => ui::open_settings(app),
        "open_editor" => {
            let app2 = app.clone();
            app.dialog()
                .file()
                .set_title("Abrir imagem no editor")
                .add_filter("Imagens", &["png", "jpg", "jpeg"])
                .pick_file(move |f| {
                    let Some(path) = f.and_then(|p| p.into_path().ok()) else { return };
                    match image::open(&path) {
                        Ok(img) => match history::add_image(&app2, &img.to_rgba8()) {
                            Ok(item) => ui::open_editor(&app2, &item.id),
                            Err(err) => ui::toast(&app2, &err),
                        },
                        Err(err) => ui::toast(&app2, &format!("Não foi possível abrir: {err}")),
                    }
                });
        }
        "check_updates" => {
            let app2 = app.clone();
            tauri::async_runtime::spawn(async move { crate::updater::check(app2, true).await });
        }
        "quit" => app.exit(0),
        _ => {}
    }
}

#[tauri::command]
pub async fn perform_action(app: AppHandle, action: String) {
    let app2 = app.clone();
    let _ = app.run_on_main_thread(move || perform(&app2, &action));
}

fn reveal(path: &str) {
    #[cfg(windows)]
    {
        let _ = std::process::Command::new("explorer").arg(format!("/select,{path}")).spawn();
    }
    #[cfg(not(windows))]
    let _ = path;
}

fn open_default(path: &str) {
    #[cfg(windows)]
    {
        let _ = std::process::Command::new("cmd").args(["/C", "start", "", path]).spawn();
    }
    #[cfg(not(windows))]
    let _ = path;
}

/// Ações sobre um item do histórico (Acesso Rápido e janela de Histórico).
#[tauri::command]
pub async fn item_action(app: AppHandle, id: String, action: String) -> Result<Option<String>, String> {
    let item = history::find(&app, &id).ok_or("item não encontrado")?;
    match action.as_str() {
        "copy" => {
            if item.kind == "image" {
                let bytes = fs::read(&item.path).map_err(e)?;
                let img = image::load_from_memory(&bytes).map_err(e)?.to_rgba8();
                clip::set_image(&img, Some(&bytes))?;
            } else {
                let mut cb = arboard::Clipboard::new().map_err(e)?;
                cb.set_text(item.path.clone()).map_err(e)?;
            }
            Ok(None)
        }
        "save" => {
            let p = history::export(&app, &item)?;
            Ok(Some(p.to_string_lossy().into_owned()))
        }
        "editor" => {
            ui::open_editor(&app, &item.id);
            Ok(None)
        }
        "pin" => {
            ui::open_pin(&app, &item);
            Ok(None)
        }
        "reveal" => {
            reveal(item.exported.as_deref().unwrap_or(&item.path));
            Ok(None)
        }
        "open" => {
            open_default(&item.path);
            Ok(None)
        }
        "quick" => {
            ui::show_quick(&app, &item);
            Ok(None)
        }
        _ => Err(format!("ação desconhecida: {action}")),
    }
}

/// Recebe o PNG renderizado pelo editor (já codificado: gravado sem recodificar).
/// mode: "copy" (com `replace`, atualiza também o histórico) | "replace" | "save"
/// | "temp" (arquivo para arrastar) | "path" (Salvar como, com `target`).
#[tauri::command]
pub async fn editor_save(
    app: AppHandle,
    id: String,
    data: String,
    mode: String,
    target: Option<String>,
    replace: Option<bool>,
) -> Result<Option<String>, String> {
    let raw = data.split_once(',').map(|(_, b)| b).unwrap_or(&data);
    let png = base64::engine::general_purpose::STANDARD.decode(raw).map_err(e)?;
    match mode.as_str() {
        "copy" => {
            let img = image::load_from_memory(&png).map_err(e)?.to_rgba8();
            clip::set_image(&img, Some(&png))?;
            if replace.unwrap_or(false) {
                history::replace_png(&app, &id, &png)?;
            }
            Ok(None)
        }
        "replace" => {
            history::replace_png(&app, &id, &png)?;
            Ok(None)
        }
        "save" => {
            let item = history::replace_png(&app, &id, &png)?;
            let p = history::export(&app, &item)?;
            Ok(Some(p.to_string_lossy().into_owned()))
        }
        "temp" => {
            let dir = std::env::temp_dir().join("CodeShot").join("drag");
            fs::create_dir_all(&dir).map_err(e)?;
            let name = history::file_name(&crate::settings::get(&app).file_pattern);
            let p = dir.join(format!("{name}.png"));
            fs::write(&p, &png).map_err(e)?;
            Ok(Some(p.to_string_lossy().into_owned()))
        }
        "path" => {
            let p = PathBuf::from(target.ok_or("destino ausente")?);
            let is_jpg = matches!(p.extension().and_then(|x| x.to_str()), Some("jpg" | "jpeg"));
            if is_jpg {
                let rgb = image::load_from_memory(&png).map_err(e)?.to_rgb8();
                rgb.save(&p).map_err(e)?;
            } else {
                fs::write(&p, &png).map_err(e)?;
            }
            Ok(Some(p.to_string_lossy().into_owned()))
        }
        _ => Err("modo inválido".into()),
    }
}
