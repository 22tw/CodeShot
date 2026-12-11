//! Imagem na área de transferência sem recodificar.
//!
//! O arboard codifica um PNG com compressão padrão a cada cópia (centenas de ms numa tela
//! inteira). Aqui o PNG já vem pronto (o mesmo que vai para o histórico) e o bitmap é montado
//! direto, então copiar custa poucos milissegundos.

use image::RgbaImage;

#[cfg(windows)]
pub fn set_image(img: &RgbaImage, png: Option<&[u8]>) -> Result<(), String> {
    use clipboard_win::{raw, register_format, Clipboard};
    const CF_DIBV5: u32 = 17;
    let dib = dibv5(img);
    let _open = Clipboard::new_attempts(10).map_err(|e| format!("área de transferência ocupada: {e}"))?;
    raw::empty().map_err(|e| e.to_string())?;
    // PNG primeiro: vários apps pegam o primeiro formato da lista.
    if let (Some(png), Some(fmt)) = (png, register_format("PNG")) {
        raw::set_without_clear(fmt.get(), png).map_err(|e| e.to_string())?;
    }
    raw::set_without_clear(CF_DIBV5, &dib).map_err(|e| e.to_string())
}

#[cfg(not(windows))]
pub fn set_image(img: &RgbaImage, _png: Option<&[u8]>) -> Result<(), String> {
    let mut cb = arboard::Clipboard::new().map_err(|e| e.to_string())?;
    cb.set_image(arboard::ImageData {
        width: img.width() as usize,
        height: img.height() as usize,
        bytes: std::borrow::Cow::Borrowed(img.as_raw()),
    })
    .map_err(|e| e.to_string())
}

/// BITMAPV5HEADER + pixels BGRA de baixo para cima (Word e WordPad não aceitam altura negativa).
#[cfg(windows)]
fn dibv5(img: &RgbaImage) -> Vec<u8> {
    const LCS_SRGB: u32 = 0x7352_4742;
    const LCS_GM_IMAGES: u32 = 4;
    const BI_BITFIELDS: u32 = 3;
    let (w, h) = (img.width() as usize, img.height() as usize);
    let size = w * h * 4;
    let mut out = Vec::with_capacity(124 + size);
    let u32le = |v: &mut Vec<u8>, x: u32| v.extend_from_slice(&x.to_le_bytes());
    u32le(&mut out, 124); // bV5Size
    out.extend_from_slice(&(w as i32).to_le_bytes());
    out.extend_from_slice(&(h as i32).to_le_bytes());
    out.extend_from_slice(&1u16.to_le_bytes()); // planes
    out.extend_from_slice(&32u16.to_le_bytes()); // bpp
    u32le(&mut out, BI_BITFIELDS);
    u32le(&mut out, size as u32);
    for _ in 0..4 {
        u32le(&mut out, 0); // pels/m x, y, ClrUsed, ClrImportant
    }
    for mask in [0x00ff_0000u32, 0x0000_ff00, 0x0000_00ff, 0xff00_0000] {
        u32le(&mut out, mask);
    }
    u32le(&mut out, LCS_SRGB);
    out.extend_from_slice(&[0u8; 36]); // endpoints
    for _ in 0..3 {
        u32le(&mut out, 0); // gamma
    }
    u32le(&mut out, LCS_GM_IMAGES);
    for _ in 0..3 {
        u32le(&mut out, 0); // profile data, profile size, reserved
    }
    debug_assert_eq!(out.len(), 124);
    let raw = img.as_raw();
    for row in (0..h).rev() {
        for px in raw[row * w * 4..(row + 1) * w * 4].chunks_exact(4) {
            out.extend_from_slice(&[px[2], px[1], px[0], px[3]]);
        }
    }
    out
}
