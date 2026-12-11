use crate::{capture::e, settings};
use base64::Engine as _;
use image::RgbaImage;
use serde::{Deserialize, Serialize};
use std::{
    fs,
    path::{Path, PathBuf},
    sync::Mutex,
};
use tauri::{AppHandle, Manager};

static LOCK: Mutex<()> = Mutex::new(());

#[derive(Clone, Serialize, Deserialize)]
pub struct Item {
    pub id: String,
    pub path: String,
    /// "image" | "video" | "gif"
    pub kind: String,
    pub created: i64,
    pub width: u32,
    pub height: u32,
    #[serde(default)]
    pub exported: Option<String>,
}

pub fn dir(app: &AppHandle) -> PathBuf {
    let d = app
        .path()
        .app_data_dir()
        .unwrap_or_else(|_| std::env::temp_dir().join("CodeShot"))
        .join("history");
    let _ = fs::create_dir_all(&d);
    d
}

fn index(app: &AppHandle) -> PathBuf {
    dir(app).join("history.json")
}

pub fn load(app: &AppHandle) -> Vec<Item> {
    fs::read_to_string(index(app))
        .ok()
        .and_then(|t| serde_json::from_str(&t).ok())
        .unwrap_or_default()
}

fn store(app: &AppHandle, items: &[Item]) {
    if let Ok(t) = serde_json::to_string(items) {
        let _ = fs::write(index(app), t);
    }
}

fn new_id() -> String {
    chrono::Local::now().format("%Y%m%d-%H%M%S-%3f").to_string()
}

pub fn find(app: &AppHandle, id: &str) -> Option<Item> {
    load(app).into_iter().find(|i| i.id == id)
}

/// PNG com compressão rápida (fdeflate): dezenas de ms numa tela inteira, contra centenas no padrão.
pub fn encode_png(img: &RgbaImage) -> Result<Vec<u8>, String> {
    use image::{
        codecs::png::{CompressionType, FilterType, PngEncoder},
        ExtendedColorType, ImageEncoder,
    };
    let mut buf = Vec::with_capacity(img.as_raw().len() / 4);
    PngEncoder::new_with_quality(&mut buf, CompressionType::Fast, FilterType::Up)
        .write_image(img.as_raw(), img.width(), img.height(), ExtendedColorType::Rgba8)
        .map_err(e)?;
    Ok(buf)
}

/// Largura e altura lidas do cabeçalho do PNG, sem decodificar.
pub fn png_size(png: &[u8]) -> Result<(u32, u32), String> {
    image::ImageReader::with_format(std::io::Cursor::new(png), image::ImageFormat::Png)
        .into_dimensions()
        .map_err(e)
}

pub fn add_image(app: &AppHandle, img: &RgbaImage) -> Result<Item, String> {
    add_png(app, &encode_png(img)?, img.width(), img.height())
}

/// Grava um PNG já codificado como novo item.
pub fn add_png(app: &AppHandle, png: &[u8], width: u32, height: u32) -> Result<Item, String> {
    let _g = LOCK.lock().unwrap();
    let id = new_id();
    let path = dir(app).join(format!("{id}.png"));
    fs::write(&path, png).map_err(e)?;
    let item = Item {
        id,
        path: path.to_string_lossy().into_owned(),
        kind: "image".into(),
        created: chrono::Local::now().timestamp(),
        width,
        height,
        exported: None,
    };
    let mut all = load(app);
    all.insert(0, item.clone());
    store(app, &all);
    Ok(item)
}

/// Move um arquivo (vídeo/GIF/imagem importada) para o histórico.
pub fn add_file(app: &AppHandle, src: &Path, kind: &str, width: u32, height: u32) -> Result<Item, String> {
    let _g = LOCK.lock().unwrap();
    let id = new_id();
    let ext = src.extension().and_then(|x| x.to_str()).unwrap_or("bin");
    let path = dir(app).join(format!("{id}.{ext}"));
    if fs::rename(src, &path).is_err() {
        fs::copy(src, &path).map_err(e)?;
    }
    let item = Item {
        id,
        path: path.to_string_lossy().into_owned(),
        kind: kind.into(),
        created: chrono::Local::now().timestamp(),
        width,
        height,
        exported: None,
    };
    let mut all = load(app);
    all.insert(0, item.clone());
    store(app, &all);
    Ok(item)
}

/// Troca a imagem de um item por um PNG já codificado (vindo do editor).
pub fn replace_png(app: &AppHandle, id: &str, png: &[u8]) -> Result<Item, String> {
    let (width, height) = png_size(png)?;
    let _g = LOCK.lock().unwrap();
    let mut all = load(app);
    let it = all.iter_mut().find(|i| i.id == id).ok_or("item não encontrado")?;
    fs::write(&it.path, png).map_err(e)?;
    it.width = width;
    it.height = height;
    let out = it.clone();
    store(app, &all);
    Ok(out)
}

/// Nome de arquivo a partir do padrão das configurações.
pub fn file_name(pattern: &str) -> String {
    let now = chrono::Local::now();
    let mut s = pattern.to_string();
    for (tok, fmt) in [
        ("{YYYY}", "%Y"),
        ("{YY}", "%y"),
        ("{MM}", "%m"),
        ("{DD}", "%d"),
        ("{hh}", "%H"),
        ("{mm}", "%M"),
        ("{ss}", "%S"),
    ] {
        s = s.replace(tok, &now.format(fmt).to_string());
    }
    let s: String = s.chars().filter(|c| !r#"<>:"/\|?*"#.contains(*c)).collect();
    if s.trim().is_empty() { "CodeShot".into() } else { s.trim().to_string() }
}

pub fn unique(dir: &Path, base: &str, ext: &str) -> PathBuf {
    let mut p = dir.join(format!("{base}.{ext}"));
    let mut n = 2;
    while p.exists() {
        p = dir.join(format!("{base} ({n}).{ext}"));
        n += 1;
    }
    p
}

/// Copia um item para a pasta de exportação, convertendo se o formato for JPEG.
pub fn export(app: &AppHandle, item: &Item) -> Result<PathBuf, String> {
    let s = settings::get(app);
    let out_dir = PathBuf::from(&s.export_dir);
    fs::create_dir_all(&out_dir).map_err(e)?;
    let base = file_name(&s.file_pattern);
    let src = PathBuf::from(&item.path);
    let dst = if item.kind == "image" && s.format == "jpg" {
        let dst = unique(&out_dir, &base, "jpg");
        let img = image::open(&src).map_err(e)?.to_rgb8();
        let mut f = fs::File::create(&dst).map_err(e)?;
        image::codecs::jpeg::JpegEncoder::new_with_quality(&mut f, s.jpeg_quality.clamp(40, 100))
            .encode_image(&img)
            .map_err(e)?;
        dst
    } else {
        let ext = src.extension().and_then(|x| x.to_str()).unwrap_or("png");
        let dst = unique(&out_dir, &base, ext);
        fs::copy(&src, &dst).map_err(e)?;
        dst
    };
    let _g = LOCK.lock().unwrap();
    let mut all = load(app);
    if let Some(it) = all.iter_mut().find(|i| i.id == item.id) {
        it.exported = Some(dst.to_string_lossy().into_owned());
    }
    store(app, &all);
    Ok(dst)
}

/// Remove itens mais antigos que a retenção (0 = não guardar: apaga após 10 min).
pub fn cleanup(app: &AppHandle) {
    let days = settings::get(app).history_days;
    let max_age = if days == 0 { 600 } else { days as i64 * 86_400 };
    let now = chrono::Local::now().timestamp();
    let _g = LOCK.lock().unwrap();
    let (keep, drop): (Vec<Item>, Vec<Item>) = load(app).into_iter().partition(|i| now - i.created < max_age);
    for i in &drop {
        let _ = fs::remove_file(&i.path);
    }
    if !drop.is_empty() {
        store(app, &keep);
    }
}

#[tauri::command]
pub fn history_list(app: AppHandle) -> Vec<Item> {
    load(&app).into_iter().filter(|i| Path::new(&i.path).exists()).collect()
}

#[tauri::command]
pub fn history_delete(app: AppHandle, id: String) {
    let _g = LOCK.lock().unwrap();
    let mut all = load(&app);
    if let Some(pos) = all.iter().position(|i| i.id == id) {
        let it = all.remove(pos);
        let _ = fs::remove_file(it.path);
        store(&app, &all);
    }
}

#[tauri::command]
pub fn history_clear(app: AppHandle) {
    let _g = LOCK.lock().unwrap();
    for i in load(&app) {
        let _ = fs::remove_file(i.path);
    }
    store(&app, &[]);
}

/// Imagem do histórico como data URL (o editor precisa de origem própria para exportar o canvas).
#[tauri::command]
pub fn read_image_b64(app: AppHandle, id: String) -> Result<String, String> {
    let it = find(&app, &id).ok_or("item não encontrado")?;
    let bytes = fs::read(&it.path).map_err(e)?;
    Ok(format!(
        "data:image/png;base64,{}",
        base64::engine::general_purpose::STANDARD.encode(bytes)
    ))
}
