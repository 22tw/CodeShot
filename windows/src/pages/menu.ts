import { getCurrentWebviewWindow } from "@tauri-apps/api/webviewWindow";
import { h, icon, invoke } from "../lib";

/** Menu da bandeja (Windows). Substitui o menu nativo do sistema por um painel desenhado. */

interface MenuInfo { recording: boolean; shortcuts: Record<string, string>; version: string }
interface Entry { id: string; icon: string; label: string; tint?: string }

const CAPTURE: Entry[] = [
  { id: "capture_area", icon: "area", label: "Área", tint: "#4f5bf5" },
  { id: "capture_previous", icon: "repeat", label: "Área anterior", tint: "#7c5cf2" },
  { id: "capture_fullscreen", icon: "monitor", label: "Tela cheia", tint: "#0ea5e9" },
  { id: "capture_window", icon: "window", label: "Janela", tint: "#14b8a6" },
  { id: "self_timer", icon: "timer", label: "Com timer", tint: "#f59e0b" },
  { id: "capture_text", icon: "ocr", label: "Texto (OCR)", tint: "#ec4899" },
  { id: "capture_scrolling", icon: "scroll", label: "Rolagem", tint: "#22c55e" },
];

const COPY: Entry[] = [
  { id: "copy_area", icon: "area", label: "Área" },
  { id: "copy_window", icon: "window", label: "Janela" },
  { id: "copy_fullscreen", icon: "monitor", label: "Tela cheia" },
];

const KEY_NAMES: Record<string, string> = { Shift: "⇧", Super: "Win", Meta: "Win", CommandOrControl: "Ctrl", Control: "Ctrl" };

export async function mount(root: HTMLElement) {
  const win = getCurrentWebviewWindow();
  document.documentElement.style.background = "transparent";
  Object.assign(document.body.style, { background: "transparent", overflowY: "auto" });

  const panel = h("div.menu", { role: "menu" });
  const wrap = h("div.wrap", {}, panel);
  root.append(h("style", {}, CSS), wrap);

  const run = async (action: string) => {
    await invoke("tray_menu_hide");
    invoke("perform_action", { action });
  };

  function keys(accel: string | undefined) {
    if (!accel) return null;
    return h("span.keys", {}, ...accel.split("+").map((k) => h("kbd", {}, KEY_NAMES[k] ?? k)));
  }

  function render(st: MenuInfo) {
    const sc = (id: string) => st.shortcuts[id] || undefined;
    const row = (e: Entry) =>
      h("button.item", { role: "menuitem", "data-nav": "", onclick: () => run(e.id) },
        h("span.tile", { style: e.tint ? { color: e.tint, background: `color-mix(in srgb, ${e.tint} 15%, transparent)` } : {} }, icon(e.icon, 15)),
        h("span.lbl", {}, e.label),
        keys(sc(e.id)),
      );
    const chip = (e: Entry) => {
      const accel = sc(e.id);
      return h("button.chip", { role: "menuitem", "data-nav": "", title: accel ? `Copiar ${e.label.toLowerCase()} (${accel})` : `Copiar ${e.label.toLowerCase()}`, onclick: () => run(e.id) },
        icon(e.icon, 17), h("span", {}, e.label));
    };
    const recTile = (id: string, ic: string, label: string) =>
      h("button.rtile", { role: "menuitem", "data-nav": "", onclick: () => run(id) },
        h("span.rtop", {}, h("span.rdot", {}, icon(ic, 14)), h("span", {}, label)),
        keys(sc(id)) ?? h("span.keys.empty"),
      );
    const foot = (id: string, ic: string, label: string, cls = "") =>
      h("button", { className: `fbtn ${cls}`.trim(), role: "menuitem", "data-nav": "", onclick: () => run(id) }, icon(ic, 15), h("span", {}, label));

    panel.replaceChildren(
      h("div.head", {},
        h("img.logo", { src: "/logo.png", alt: "", draggable: false }),
        h("b", {}, "CodeShot"),
        h("span.ver", {}, `v${st.version}`),
      ),
      h("button.hero", { role: "menuitem", "data-nav": "", onclick: () => run("all_in_one") },
        h("span.hico", {}, icon("sparkles", 18)),
        h("span.htxt", {}, h("b", {}, "All-In-One"), h("small", {}, "Selecione e escolha o que fazer")),
        keys(sc("all_in_one")),
      ),
      h("div.label", {}, "Capturar"),
      ...CAPTURE.map(row),
      h("div.label", {}, "Copiar direto"),
      h("div.chips", {}, ...COPY.map(chip)),
      h("div.label", {}, "Gravar"),
      st.recording
        ? h("div.rec", {},
            h("button.rtile.stop", { role: "menuitem", "data-nav": "", onclick: () => run("stop_recording") },
              h("span.rtop", {}, h("i.pulse"), h("span", {}, "Parar gravação")),
              h("span.hint", {}, "Para e salva o que foi gravado"),
            ))
        : h("div.rec", {}, recTile("record_video", "video", "Vídeo"), recTile("record_gif", "film", "GIF")),
      h("i.sep"),
      row({ id: "open_editor", icon: "imageplus", label: "Abrir imagem no editor…" }),
      row({ id: "open_history", icon: "history", label: "Histórico de capturas" }),
      h("i.sep"),
      h("div.foot", {},
        foot("open_settings", "settings", "Ajustes"),
        foot("check_updates", "refresh", "Atualizar"),
        foot("quit", "power", "Sair", "danger"),
      ),
    );
  }

  // Setas navegam, Enter escolhe, Esc fecha.
  addEventListener("keydown", (e) => {
    if (e.key === "Escape") { invoke("tray_menu_hide"); return; }
    const items = [...panel.querySelectorAll<HTMLElement>("[data-nav]")];
    if (!items.length) return;
    const i = items.indexOf(document.activeElement as HTMLElement);
    let n = -1;
    if (e.key === "ArrowDown" || (e.key === "Tab" && !e.shiftKey)) n = i < 0 ? 0 : (i + 1) % items.length;
    else if (e.key === "ArrowUp" || (e.key === "Tab" && e.shiftKey)) n = i <= 0 ? items.length - 1 : i - 1;
    else if (e.key === "Home") n = 0;
    else if (e.key === "End") n = items.length - 1;
    if (n >= 0) { e.preventDefault(); items[n].focus(); }
  });

  // Fechar com clique fora fica no Rust (vigia do mouse): o foco do teclado não é confiável aqui.
  await win.listen<MenuInfo>("menu:update", (e) => {
    (document.activeElement as HTMLElement | null)?.blur();
    render(e.payload);
  });

  render(await invoke<MenuInfo>("tray_menu_state"));
  const logo = panel.querySelector<HTMLImageElement>(".logo");
  await logo?.decode().catch(() => undefined);
  await invoke("tray_menu_ready", { height: Math.ceil(wrap.getBoundingClientRect().height) });
}

const CSS = `
.wrap { padding: 12px; }
.menu { display: flex; flex-direction: column; gap: 1px; padding: 8px; border-radius: 14px;
  background: var(--panel); border: 1px solid var(--line);
  box-shadow: 0 8px 22px rgba(0,0,0,.22), 0 1px 4px rgba(0,0,0,.12); }
.menu button { border: 0; background: transparent; color: var(--text); font: inherit; cursor: pointer; outline: none; }

.head { display: flex; align-items: center; gap: 8px; padding: 4px 6px 10px; }
.logo { width: 22px; height: 22px; }
.head b { font-size: 13.5px; letter-spacing: .1px; }
.ver { margin-left: auto; font-size: 11px; color: var(--muted); }

.hero { display: flex; align-items: center; gap: 10px; padding: 10px 10px 10px 10px; margin-bottom: 4px; border-radius: 11px; text-align: left;
  background: linear-gradient(135deg, #5b5bf7, #14b8c4) !important; color: #fff !important;
  box-shadow: 0 4px 12px color-mix(in srgb, #5b5bf7 35%, transparent); transition: filter .12s; }
.hero:hover, .hero:focus-visible { filter: brightness(1.08); }
.hico { display: grid; place-items: center; width: 34px; height: 34px; border-radius: 9px; background: rgba(255,255,255,.2); flex: none; }
.htxt { display: flex; flex-direction: column; gap: 1px; flex: 1; min-width: 0; }
.htxt b { font-size: 13.5px; }
.htxt small { font-size: 11px; opacity: .85; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.hero kbd { background: rgba(255,255,255,.2); border-color: transparent; color: #fff; }

.label { padding: 10px 8px 4px; font-size: 11px; font-weight: 600; color: var(--muted); }

.item { display: flex; align-items: center; gap: 10px; height: 34px; padding: 0 6px; border-radius: 8px; text-align: left; transition: background .1s; }
.item:hover, .item:focus-visible { background: var(--hover); }
.tile { display: grid; place-items: center; width: 24px; height: 24px; border-radius: 7px; flex: none; color: var(--muted); background: var(--hover); }
.lbl { flex: 1; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }

.keys { display: inline-flex; gap: 3px; flex: none; }
.keys.empty { height: 18px; }
kbd { display: inline-grid; place-items: center; min-width: 18px; height: 18px; padding: 0 4px; border-radius: 5px;
  font: 600 10.5px/1 var(--font); color: var(--muted); background: var(--panel-2); border: 1px solid var(--line); }

.chips { display: grid; grid-template-columns: repeat(3, 1fr); gap: 6px; padding: 2px 2px 0; }
.chip { display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 4px; height: 54px; border-radius: 10px;
  background: var(--panel-2) !important; border: 1px solid var(--line) !important; font-size: 11.5px !important; transition: background .1s, color .1s; }
.chip:hover, .chip:focus-visible { background: var(--accent-soft) !important; color: var(--accent) !important; border-color: color-mix(in srgb, var(--accent) 35%, transparent) !important; }

.rec { display: grid; grid-template-columns: 1fr 1fr; gap: 6px; padding: 2px 2px 4px; }
.rtile { display: flex; flex-direction: column; align-items: flex-start; justify-content: center; gap: 6px; height: 54px; padding: 0 10px; border-radius: 10px; text-align: left;
  background: var(--panel-2) !important; border: 1px solid var(--line) !important; font-weight: 600; transition: background .1s; }
.rtile:hover, .rtile:focus-visible { background: color-mix(in srgb, #e8383d 12%, var(--panel-2)) !important; }
.rtop { display: flex; align-items: center; gap: 7px; }
.rdot { display: grid; place-items: center; width: 22px; height: 22px; border-radius: 50%; background: #e8383d; color: #fff; }
.rtile.stop { grid-column: 1 / -1; background: #e8383d !important; border-color: transparent !important; color: #fff !important; }
.rtile.stop:hover, .rtile.stop:focus-visible { background: #f04449 !important; }
.rtile .hint { font-size: 11px; font-weight: 500; opacity: .85; }
.pulse { width: 10px; height: 10px; border-radius: 50%; background: #fff; animation: pulse 1.2s ease-in-out infinite; }
@keyframes pulse { 50% { opacity: .35; } }

.sep { display: block; height: 1px; margin: 6px 6px; background: var(--line); }

.foot { display: grid; grid-template-columns: repeat(3, 1fr); gap: 4px; }
.fbtn { display: flex; align-items: center; justify-content: center; gap: 6px; height: 32px; border-radius: 8px; font-size: 12px !important; color: var(--muted) !important; transition: background .1s, color .1s; }
.fbtn:hover, .fbtn:focus-visible { background: var(--hover) !important; color: var(--text) !important; }
.fbtn.danger:hover, .fbtn.danger:focus-visible { background: color-mix(in srgb, #e8383d 14%, transparent) !important; color: #e8383d !important; }
`;
