# CodeShot

> Versão Windows (Tauri v2) em [`windows/`](windows/README.md).

App nativo de captura de tela para macOS 14+ (Swift/AppKit/SwiftUI, ScreenCaptureKit, AVFoundation, Vision). Ícones: SF Symbols; ícone do app desenhado por código (`scripts/make_art.swift`).

## Compilar

```bash
swift build                      # debug
scripts/build_mac.sh             # Universal (arm64+x86_64) → dist/CodeShot.app + dist/CodeShot-<versão>.dmg
VERSION=1.2.0 scripts/build_mac.sh
SKIP_DMG_LAYOUT=1 scripts/build_mac.sh   # sem AppleScript no Finder (CI)
```

Assinatura é ad-hoc (`codesign --deep --force -s -`). Sem Developer ID, o macOS pede de novo as permissões de Gravação de Tela/Acessibilidade a cada build novo, e o Gatekeeper exige "Abrir" pelo menu de contexto na primeira vez.

Release automático: `git tag v1.0.0 && git push --tags` → `.github/workflows/release.yml` publica o `.dmg`.

## Permissões
- Gravação de Tela — capturas e gravações.
- Acessibilidade / Monitoramento de Entrada — destaque de cliques, teclas na gravação, rolagem automática.
- Microfone / Câmera — opcionais.

## URL scheme
`codeshot://<comando>?param=valor` (liberar em Ajustes › Avançado):
`all-in-one`, `capture-area?x=&y=&width=&height=`, `capture-previous-area`, `capture-fullscreen?display=1`, `capture-window`, `self-timer`, `scrolling-capture`, `capture-text`, `record-screen`, `record-gif`, `stop-recording`, `open-annotate?filepath=`, `open-from-clipboard`, `pin?filepath=`, `open-history`, `toggle-desktop-icons`, `hide-desktop-icons`, `show-desktop-icons`, `restore-recently-closed`, `add-quick-access-overlay?filepath=`, `open-settings`.

## Atalhos do editor
V mover · K cortar · R retângulo · F retângulo preenchido · E elipse · L linha · A seta · D lápis · H marca-texto · T texto · C contador · P ocultar · M spotlight · B fundo · ⌫ apagar · ⌘Z/⇧⌘Z · ⌘D duplicar · ⌘S salvar · ⌘0/⌘+/⌘−.
