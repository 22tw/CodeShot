//! Atualizações automáticas pelo GitHub Releases (latest.json assinado pelo CI).
use crate::{settings, ui};
use std::time::Duration;
use tauri::AppHandle;
use tauri_plugin_dialog::{DialogExt, MessageDialogButtons, MessageDialogKind};
use tauri_plugin_updater::UpdaterExt;

/// Verifica 20 s após abrir e depois a cada 6 h (se ativado nos Ajustes).
pub fn start(app: &AppHandle) {
    let app = app.clone();
    tauri::async_runtime::spawn(async move {
        tokio_sleep(Duration::from_secs(20)).await;
        loop {
            if settings::get(&app).auto_update {
                check(app.clone(), false).await;
            }
            tokio_sleep(Duration::from_secs(6 * 3600)).await;
        }
    });
}

async fn tokio_sleep(d: Duration) {
    let _ = tauri::async_runtime::spawn_blocking(move || std::thread::sleep(d)).await;
}

/// `user`: veio do menu → avisa também quando já está atualizado ou deu erro.
pub async fn check(app: AppHandle, user: bool) {
    let result = async {
        let update = app.updater().map_err(|e| e.to_string())?.check().await.map_err(|e| e.to_string())?;
        Ok::<_, String>(update)
    }
    .await;
    let update = match result {
        Ok(Some(u)) => u,
        Ok(None) => {
            if user {
                ui::toast(&app, &format!("O CodeShot está atualizado ({})", app.package_info().version));
            }
            return;
        }
        Err(err) => {
            if user {
                ui::toast(&app, &format!("Não foi possível verificar atualizações: {err}"));
            }
            return;
        }
    };
    let s = settings::get(&app);
    if !user && s.skipped_version == update.version {
        return;
    }
    let notes = update.body.clone().unwrap_or_default();
    let text = format!(
        "Versão {} disponível (você tem a {}).\n\nO CodeShot vai baixar, instalar e reabrir sozinho; ajustes e atalhos continuam.{}",
        update.version,
        update.current_version,
        if notes.trim().is_empty() { String::new() } else { format!("\n\nNovidades:\n{}", notes.chars().take(900).collect::<String>()) }
    );
    let app2 = app.clone();
    app.dialog()
        .message(text)
        .title("Atualização do CodeShot")
        .kind(MessageDialogKind::Info)
        .buttons(MessageDialogButtons::YesNoCancelCustom(
            "Atualizar agora".into(),
            "Depois".into(),
            "Pular esta versão".into(),
        ))
        .show_with_result(move |r| {
            use tauri_plugin_dialog::MessageDialogResult as R;
            match r {
                R::Custom(ref b) if b == "Atualizar agora" => install(app2, update),
                R::Yes => install(app2, update),
                R::Custom(ref b) if b == "Pular esta versão" => skip(&app2, &update.version),
                R::Cancel => skip(&app2, &update.version),
                _ => {}
            }
        });
}

fn skip(app: &AppHandle, version: &str) {
    let mut s = settings::get(app);
    s.skipped_version = version.to_string();
    let _ = settings::save(app, s);
}

fn install(app: AppHandle, update: tauri_plugin_updater::Update) {
    tauri::async_runtime::spawn(async move {
        ui::toast(&app, &format!("Baixando CodeShot {}…", update.version));
        // A assinatura do pacote é conferida com a chave pública do tauri.conf.json antes de instalar.
        match update.download_and_install(|_, _| {}, || {}).await {
            Ok(()) => app.restart(),
            Err(err) => ui::toast(&app, &format!("Falha ao atualizar: {err}")),
        }
    });
}
