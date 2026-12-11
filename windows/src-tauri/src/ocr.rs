use image::RgbaImage;

/// OCR nativo do Windows (Windows.Media.Ocr), usando os idiomas do perfil do usuário.
#[cfg(windows)]
pub fn recognize(img: &RgbaImage) -> Result<String, String> {
    use windows::{
        Graphics::Imaging::{BitmapAlphaMode, BitmapPixelFormat, SoftwareBitmap},
        Media::Ocr::OcrEngine,
        Storage::Streams::DataWriter,
    };
    let e = |x: windows::core::Error| x.message().to_string();

    // O motor tem limite de dimensão; reduz imagens muito grandes.
    let max = OcrEngine::MaxImageDimension().map_err(e)?;
    let img = if img.width() > max || img.height() > max {
        let f = max as f32 / img.width().max(img.height()) as f32;
        image::imageops::resize(
            img,
            (img.width() as f32 * f) as u32,
            (img.height() as f32 * f) as u32,
            image::imageops::FilterType::Triangle,
        )
    } else {
        img.clone()
    };

    // RGBA → BGRA
    let mut bgra = img.as_raw().clone();
    for px in bgra.as_chunks_mut::<4>().0 {
        px.swap(0, 2);
    }
    let writer = DataWriter::new().map_err(e)?;
    writer.WriteBytes(&bgra).map_err(e)?;
    let buffer = writer.DetachBuffer().map_err(e)?;
    let bitmap = SoftwareBitmap::CreateCopyWithAlphaFromBuffer(
        &buffer,
        BitmapPixelFormat::Bgra8,
        img.width() as i32,
        img.height() as i32,
        BitmapAlphaMode::Premultiplied,
    )
    .map_err(e)?;
    let engine = OcrEngine::TryCreateFromUserProfileLanguages()
        .map_err(|_| "nenhum idioma de OCR instalado no Windows (Configurações › Hora e idioma)".to_string())?;
    let result = engine.RecognizeAsync(&bitmap).map_err(e)?.get().map_err(e)?;
    let mut lines = vec![];
    for line in result.Lines().map_err(e)? {
        lines.push(line.Text().map_err(e)?.to_string());
    }
    Ok(lines.join("\n"))
}

#[cfg(not(windows))]
pub fn recognize(_img: &RgbaImage) -> Result<String, String> {
    Err("OCR disponível apenas no Windows".into())
}
