use crate::{
    capture::{e, Area, MonitorInfo},
    history, settings, ui, AppState,
};
use serde::Serialize;
use std::{
    io::Write,
    path::{Path, PathBuf},
    process::{Child, Command, Stdio},
    thread,
    time::Instant,
};
use tauri::{AppHandle, Manager};

/// Gravação em segmentos: pausar encerra o segmento atual, retomar abre outro,
/// e no fim eles são unidos sem recodificar.
pub struct Recording {
    child: Option<Child>,
    segments: Vec<PathBuf>,
    gif: bool,
    started: Instant,
    accumulated: f64,
    width: u32,
    height: u32,
    x: i32,
    y: i32,
    fps: u32,
    cursor: bool,
    mic: Option<String>,
    stamp: String,
}

fn hide_console(cmd: &mut Command) {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        cmd.creation_flags(CREATE_NO_WINDOW);
    }
    #[cfg(not(windows))]
    let _ = cmd;
}

/// Procura o ffmpeg ao lado do executável e depois no PATH.
pub fn ffmpeg() -> Option<PathBuf> {
    if let Ok(exe) = std::env::current_exe() {
        if let Some(dir) = exe.parent() {
            for name in ["ffmpeg.exe", "ffmpeg"] {
                let p = dir.join(name);
                if p.exists() {
                    return Some(p);
                }
            }
        }
    }
    let mut cmd = Command::new("ffmpeg");
    cmd.arg("-version").stdout(Stdio::null()).stderr(Stdio::null());
    hide_console(&mut cmd);
    match cmd.status() {
        Ok(s) if s.success() => Some(PathBuf::from("ffmpeg")),
        _ => None,
    }
}

pub fn is_recording(app: &AppHandle) -> bool {
    app.state::<AppState>().recorder.lock().unwrap().is_some()
}

fn tmp_dir() -> PathBuf {
    let d = std::env::temp_dir().join("CodeShot");
    let _ = std::fs::create_dir_all(&d);
    d
}

/// Microfones DirectShow, na ordem em que o ffmpeg lista.
pub fn mics() -> Vec<String> {
    let Some(ff) = ffmpeg() else { return vec![] };
    let mut cmd = Command::new(ff);
    cmd.args(["-hide_banner", "-list_devices", "true", "-f", "dshow", "-i", "dummy"])
        .stdout(Stdio::null())
        .stderr(Stdio::piped());
    hide_console(&mut cmd);
    let Ok(out) = cmd.output() else { return vec![] };
    let text = String::from_utf8_lossy(&out.stderr);
    let mut audio_section = false;
    let mut list = vec![];
    for line in text.lines() {
        if line.contains("DirectShow audio devices") { audio_section = true; continue; }
        if line.contains("DirectShow video devices") { audio_section = false; continue; }
        if line.contains("Alternative name") { continue; }
        let Some(a) = line.find('"') else { continue };
        let Some(len) = line[a + 1..].find('"') else { continue };
        let name = &line[a + 1..a + 1 + len];
        let is_audio = line.contains("(audio)") || (audio_section && !line.contains("(video)"));
        if is_audio && !name.is_empty() && !list.iter().any(|n| n == name) {
            list.push(name.to_string());
        }
    }
    list
}

#[tauri::command]
pub async fn list_mics() -> Vec<String> {
    mics()
}

fn spawn_segment(r: &mut Recording) -> Result<(), String> {
    let ff = ffmpeg().ok_or("ffmpeg não encontrado")?;
    let out = tmp_dir().join(format!("rec-{}-{}.mp4", r.stamp, r.segments.len()));
    let mut cmd = Command::new(ff);
    cmd.args([
        "-y",
        "-f", "gdigrab",
        "-framerate", &r.fps.to_string(),
        "-draw_mouse", if r.cursor { "1" } else { "0" },
        "-offset_x", &r.x.to_string(),
        "-offset_y", &r.y.to_string(),
        "-video_size", &format!("{}x{}", r.width, r.height),
        "-i", "desktop",
    ]);
    if let Some(mic) = &r.mic {
        cmd.args(["-f", "dshow", "-audio_buffer_size", "50", "-i"]).arg(format!("audio={mic}"));
    }
    cmd.args(["-c:v", "libx264", "-preset", "veryfast", "-crf", "22", "-pix_fmt", "yuv420p"]);
    if r.mic.is_some() {
        cmd.args(["-c:a", "aac", "-b:a", "160k"]);
    }
    cmd.args(["-movflags", "+faststart"])
        .arg(&out)
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    hide_console(&mut cmd);
    r.child = Some(cmd.spawn().map_err(e)?);
    r.segments.push(out);
    r.started = Instant::now();
    Ok(())
}

/// Encerra o segmento atual pedindo ao ffmpeg para finalizar o arquivo ("q").
fn end_segment(r: &mut Recording) {
    if let Some(mut child) = r.child.take() {
        if let Some(mut stdin) = child.stdin.take() {
            let _ = stdin.write_all(b"q");
        }
        let _ = child.wait();
        r.accumulated += r.started.elapsed().as_secs_f64();
    }
}

fn kill_and_delete(r: &mut Recording) {
    if let Some(mut child) = r.child.take() {
        let _ = child.kill();
        let _ = child.wait();
    }
    for s in r.segments.drain(..) {
        let _ = std::fs::remove_file(s);
    }
}

pub fn start(app: &AppHandle, area: Area, mon: &MonitorInfo, gif: bool) -> Result<(), String> {
    if is_recording(app) {
        return Err("já existe uma gravação em andamento".into());
    }
    if ffmpeg().is_none() {
        ui::toast(app, "Gravação requer o ffmpeg. Instale com: winget install Gyan.FFmpeg");
        return Ok(());
    }
    let s = settings::get(app);
    let mic = if !gif && s.record_mic {
        let list = mics();
        let chosen = list.iter().find(|n| **n == s.mic_device).or(list.first()).cloned();
        if chosen.is_none() {
            ui::toast(app, "Nenhum microfone encontrado; gravando sem áudio");
        }
        chosen
    } else {
        None
    };
    // H.264 exige dimensões pares
    let mut r = Recording {
        child: None,
        segments: vec![],
        gif,
        started: Instant::now(),
        accumulated: 0.0,
        width: (area.width & !1).max(2),
        height: (area.height & !1).max(2),
        x: mon.x + area.x as i32,
        y: mon.y + area.y as i32,
        fps: if gif { s.gif_fps.max(10) } else { s.video_fps.clamp(10, 60) },
        cursor: s.show_cursor,
        mic,
        stamp: chrono::Local::now().format("%Y%m%d-%H%M%S").to_string(),
    };
    spawn_segment(&mut r)?;
    *app.state::<AppState>().recorder.lock().unwrap() = Some(r);
    ui::show_recbar(app, mon, &area, gif);
    ui::set_tray_recording(app, true);
    Ok(())
}

/// Une os segmentos num único mp4 (sem recodificar).
fn join(r: &Recording) -> Result<PathBuf, String> {
    let parts: Vec<&PathBuf> = r.segments.iter().filter(|p| p.exists()).collect();
    match parts.len() {
        0 => Err("A gravação não gerou arquivo".into()),
        1 => Ok(parts[0].clone()),
        _ => {
            let list = tmp_dir().join(format!("rec-{}.txt", r.stamp));
            let body: String = parts
                .iter()
                .map(|p| format!("file '{}'\n", p.to_string_lossy().replace('\'', "'\\''")))
                .collect();
            std::fs::write(&list, body).map_err(e)?;
            let out = tmp_dir().join(format!("rec-{}.mp4", r.stamp));
            let mut cmd = Command::new(ffmpeg().ok_or("ffmpeg não encontrado")?);
            cmd.args(["-y", "-f", "concat", "-safe", "0", "-i"])
                .arg(&list)
                .args(["-c", "copy", "-movflags", "+faststart"])
                .arg(&out)
                .stdout(Stdio::null())
                .stderr(Stdio::null());
            hide_console(&mut cmd);
            let ok = cmd.status().map(|s| s.success()).unwrap_or(false);
            let _ = std::fs::remove_file(&list);
            if !ok || !out.exists() {
                return Err("Falha ao unir os trechos da gravação".into());
            }
            for p in parts {
                let _ = std::fs::remove_file(p);
            }
            Ok(out)
        }
    }
}

/// Encerra a gravação (em segundo plano) e entrega o arquivo.
pub fn stop(app: &AppHandle) {
    let Some(mut rec) = app.state::<AppState>().recorder.lock().unwrap().take() else { return };
    ui::close_recbar(app);
    ui::set_tray_recording(app, false);
    let app = app.clone();
    thread::spawn(move || {
        end_segment(&mut rec);
        let video = match join(&rec) {
            Ok(v) => v,
            Err(err) => return ui::toast(&app, &err),
        };
        let (file, kind) = if rec.gif {
            ui::toast(&app, "Gerando GIF…");
            match to_gif(&app, &video) {
                Ok(g) => {
                    let _ = std::fs::remove_file(&video);
                    (g, "gif")
                }
                Err(err) => return ui::toast(&app, &format!("Falha ao gerar GIF: {err}")),
            }
        } else {
            (video, "video")
        };
        let item = match history::add_file(&app, &file, kind, rec.width, rec.height) {
            Ok(i) => i,
            Err(err) => return ui::toast(&app, &err),
        };
        let s = settings::get(&app);
        if s.after_recording.iter().any(|a| a == "save") {
            let _ = history::export(&app, &item);
        }
        if s.after_recording.iter().any(|a| a == "quick") || s.after_recording.is_empty() {
            let app2 = app.clone();
            let _ = app.run_on_main_thread(move || ui::show_quick(&app2, &item));
        }
    });
}

fn to_gif(app: &AppHandle, src: &Path) -> Result<PathBuf, String> {
    let s = settings::get(app);
    let out = src.with_extension("gif");
    let scale = if s.gif_width > 0 { format!("scale='min({},iw)':-1:flags=lanczos,", s.gif_width) } else { String::new() };
    let filter = format!(
        "fps={},{}split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle",
        s.gif_fps.clamp(5, 30),
        scale
    );
    let mut cmd = Command::new(ffmpeg().ok_or("ffmpeg não encontrado")?);
    cmd.args(["-y", "-i"])
        .arg(src)
        .args(["-vf", &filter, "-loop", "0"])
        .arg(&out)
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    hide_console(&mut cmd);
    let status = cmd.status().map_err(e)?;
    if status.success() && out.exists() { Ok(out) } else { Err("ffmpeg retornou erro".into()) }
}

#[derive(Serialize)]
pub struct RecStatus {
    elapsed: f64,
    paused: bool,
}

#[tauri::command]
pub fn recording_elapsed(app: AppHandle) -> Option<RecStatus> {
    app.state::<AppState>().recorder.lock().unwrap().as_ref().map(|r| RecStatus {
        elapsed: r.accumulated + if r.child.is_some() { r.started.elapsed().as_secs_f64() } else { 0.0 },
        paused: r.child.is_none(),
    })
}

#[tauri::command]
pub async fn stop_recording(app: AppHandle) {
    stop(&app);
}

/// Barra de gravação: "pause" (alterna), "restart" ou "discard".
#[tauri::command]
pub async fn recording_control(app: AppHandle, action: String) -> Result<(), String> {
    let st = app.state::<AppState>();
    let mut guard = st.recorder.lock().unwrap();
    let Some(r) = guard.as_mut() else { return Ok(()) };
    match action.as_str() {
        "pause" => {
            if r.child.is_some() {
                end_segment(r);
            } else {
                spawn_segment(r)?;
            }
        }
        "restart" => {
            kill_and_delete(r);
            r.accumulated = 0.0;
            spawn_segment(r)?;
        }
        "discard" => {
            kill_and_delete(r);
            *guard = None;
            drop(guard);
            ui::close_recbar(&app);
            ui::set_tray_recording(&app, false);
            ui::toast(&app, "Gravação descartada");
        }
        _ => {}
    }
    Ok(())
}
