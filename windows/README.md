# CodeShot para Windows

Versão Windows do CodeShot, feita em **Tauri v2**: backend em Rust e interface web (TypeScript + Vite). O app do Mac continua nativo (Swift) na raiz do repositório. Os dois compartilham o mesmo desenho de telas e os mesmos atalhos do editor.

## O que tem
- Bandeja do sistema com todos os modos de captura e "Iniciar com o Windows" (autostart).
- Atalhos globais configuráveis. Padrão: Ctrl+Shift+2…8.
- Captura de área (tela congelada, lupa, Shift = quadrado, Enter = área anterior), janela, tela cheia, área anterior e timer.
- OCR nativo (`Windows.Media.Ocr`) com o texto indo para a área de transferência.
- Acesso Rápido: miniatura flutuante com Copiar, Salvar, Anotar, Fixar, arrastar para outro app e fechamento automático.
- Editor com ferramentas mover, cortar, seta, linha, retângulo, retângulo preenchido, elipse, lápis, marca-texto, texto, contador, ocultar (pixelizar, desfocar ou tarja), spotlight e fundo. Teclas V K A L R F E D H T C P M B. Tem também desfazer, zoom e "Arraste-me".
- Fixar na tela, histórico com retenção e Ajustes.
- Gravação de vídeo (MP4) e GIF via **ffmpeg** (gdigrab). Instale com `winget install Gyan.FFmpeg` ou coloque `ffmpeg.exe` ao lado do `CodeShot.exe`.
- As janelas do próprio app (Acesso Rápido, barra de gravação, avisos) ficam fora das capturas (`WDA_EXCLUDEFROMCAPTURE`).

## Ainda não tem (em relação ao Mac)
Áudio na gravação, destaque de cliques, teclas na tela, captura com rolagem, editor de vídeo e URL scheme.

## Compilar (no Windows)
Requisitos: Node 22+, Rust stable e as Build Tools do Visual Studio (C++). O WebView2 já vem no Windows 11.

```powershell
npm install
npm run tauri dev        # desenvolvimento
npm run tauri build      # gera src-tauri/target/release/bundle/nsis/*.exe e msi/*.msi
```

Os instaladores também são gerados pelo GitHub Actions a cada tag `v*` (`.github/workflows/release.yml`).

Também dá para gerar o instalador `.exe` (NSIS) no Mac: `scripts/build_windows_on_mac.sh`. Precisa de `brew install mingw-w64 nsis` e `rustup target add x86_64-pc-windows-gnu`. O `.msi` só sai no Windows ou no CI.

Ícones: `npm run icons` gera tudo a partir de `icons-src/icon-1024.png`.
