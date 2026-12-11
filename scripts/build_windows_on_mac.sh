#!/bin/sh
# Gera o instalador Windows (NSIS) a partir do macOS, por compilação cruzada.
# Requisitos (uma vez): rustup target add x86_64-pc-windows-gnu
#                       brew install mingw-w64 nsis
set -e
cd "$(dirname "$0")/../windows"
export LC_ALL=en_US.UTF-8 LANG=en_US.UTF-8   # makensis do Homebrew aborta (bad_alloc) sem locale UTF-8
export PATH="$HOME/.cargo/bin:$PATH"
export CARGO_TARGET_X86_64_PC_WINDOWS_GNU_LINKER=x86_64-w64-mingw32-gcc
# Chave do atualizador automático (gerada uma vez; fica fora do repositório).
if [ -f "$HOME/.tauri/codeshot.key" ]; then
  export TAURI_SIGNING_PRIVATE_KEY="$(cat "$HOME/.tauri/codeshot.key")"
  export TAURI_SIGNING_PRIVATE_KEY_PASSWORD="$(cat "$HOME/.tauri/codeshot.key.password" 2>/dev/null)"
fi
[ -d node_modules ] || npm ci
npx tauri build --target x86_64-pc-windows-gnu --bundles nsis
mkdir -p ../dist
cp src-tauri/target/x86_64-pc-windows-gnu/release/bundle/nsis/*-setup.exe ../dist/
ls -lh ../dist/*-setup.exe
