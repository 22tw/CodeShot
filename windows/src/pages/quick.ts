import { convertFileSrc } from "@tauri-apps/api/core";
import { getCurrentWindow } from "@tauri-apps/api/window";
import { startDrag } from "@crabnebula/tauri-plugin-drag";
import { h, icon, invoke, params, type Item, type Settings } from "../lib";

export async function mount(root: HTMLElement) {
  const id = params.get("id")!;
  const win = getCurrentWindow();
  const items = await invoke<Item[]>("history_list");
  const item = items.find((i) => i.id === id);
  if (!item) return win.close();
  const settings = await invoke<Settings>("get_settings");
  document.body.style.background = "transparent";

  const act = (action: string) => invoke<string | null>("item_action", { id, action });
  const close = async () => {
    win.close();
  };

  const media =
    item.kind === "video"
      ? h("video", { src: convertFileSrc(item.path), muted: true, autoplay: true, loop: true })
      : h("img", { src: convertFileSrc(item.path), draggable: false });

  const corner = (name: string, title: string, fn: () => void, cls: string) =>
    h("button", { className: `corner ${cls}`, title, onclick: (e: MouseEvent) => { e.stopPropagation(); fn(); } }, icon(name, 14));

  const timerLabel = h("div.timer");
  const card = h("div.card", {},
    media,
    h("div.badge", {}, item.kind === "image" ? `${item.width} × ${item.height}` : item.kind === "gif" ? "GIF" : "Vídeo"),
    h("div.overlay", {},
      h("button.big", { onclick: async () => { await act("copy"); flash("Copiado"); } }, icon("copy"), "Copiar"),
      h("button.big", { onclick: async () => { await act("save"); flash("Salvo"); } }, icon("download"), "Salvar"),
    ),
    corner("x", "Fechar", close, "tl"),
    item.kind === "image" ? corner("pencil", "Anotar", () => { act("editor"); close(); }, "tr") : corner("open", "Abrir", () => act("open"), "tr"),
    item.kind === "image" ? corner("pin", "Fixar na tela", () => { act("pin"); close(); }, "bl") : null,
    corner("folder", "Mostrar no Explorer", () => act("reveal"), "br"),
    timerLabel,
  );

  root.append(
    h("style", {}, `
      .card { position: absolute; inset: 8px; border-radius: 14px; overflow: hidden; background: #111;
        box-shadow: 0 8px 26px rgba(0,0,0,.35), 0 0 0 1px rgba(255,255,255,.08) inset; cursor: grab;}
      .card img, .card video { width: 100%; height: 100%; object-fit: cover; pointer-events: none; display: block; }
      .badge { position: absolute; left: 8px; bottom: 8px; padding: 2px 7px; border-radius: 99px; font-size: 10.5px; font-weight: 600;
        background: rgba(0,0,0,.55); color: #fff; transition: opacity .15s; }
      .overlay { position: absolute; inset: 0; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 8px;
        background: rgba(10,10,14,.5); backdrop-filter: blur(2px); opacity: 0; transition: opacity .15s; }
      .card:hover .overlay, .card:hover .corner { opacity: 1; }
      .card:hover .badge { opacity: 0; }
      .big { width: 118px; height: 32px; border-radius: 99px; border: 0; background: rgba(255,255,255,.94); color: #111;
        font-weight: 600; display: flex; align-items: center; justify-content: center; gap: 6px; cursor: pointer; }
      .big:hover { background: #fff; }
      .corner { position: absolute; width: 26px; height: 26px; border-radius: 50%; border: 0; display: grid; place-items: center;
        background: rgba(255,255,255,.92); color: #111; opacity: 0; transition: opacity .15s; cursor: pointer; z-index: 2; }
      .corner:hover { background: #fff; }
      .tl { top: 8px; left: 8px } .tr { top: 8px; right: 8px } .bl { bottom: 8px; left: 8px } .br { bottom: 8px; right: 8px }
      .timer { position: absolute; right: 10px; bottom: 10px; font-size: 10.5px; color: #fff; opacity: .8; }
      .flash { position: absolute; inset: 0; display: grid; place-items: center; background: rgba(79,91,245,.85); color: #fff;
        font-size: 15px; font-weight: 700; z-index: 5; animation: fade .9s forwards; }
      @keyframes fade { 70% { opacity: 1 } to { opacity: 0 } }`),
    card,
  );

  function flash(text: string) {
    card.append(h("div.flash", {}, text));
    setTimeout(() => card.querySelector(".flash")?.remove(), 900);
  }

  // arrastar o arquivo para outro app
  card.addEventListener("mousedown", (e) => {
    if ((e.target as HTMLElement).closest("button")) return;
    const sx = e.clientX, sy = e.clientY;
    const move = (ev: MouseEvent) => {
      if (Math.hypot(ev.clientX - sx, ev.clientY - sy) < 5) return;
      removeEventListener("mousemove", move);
      startDrag({ item: [item.exported ?? item.path], icon: item.kind === "image" ? item.path : "" }, () => {
        if (settings.qa_auto_close) close();
      }).catch(() => undefined);
    };
    addEventListener("mousemove", move);
    addEventListener("mouseup", () => removeEventListener("mousemove", move), { once: true });
  });
  card.addEventListener("dblclick", () => { act(item.kind === "image" ? "editor" : "open"); close(); });

  // fechamento automático (pausa com o mouse em cima)
  if (settings.qa_auto_close) {
    let left = settings.qa_interval;
    let hovering = false;
    card.addEventListener("mouseenter", () => (hovering = true));
    card.addEventListener("mouseleave", () => (hovering = false));
    setInterval(() => {
      if (hovering) return;
      left -= 1;
      timerLabel.textContent = left <= 10 ? `${left}s` : "";
      if (left <= 0) close();
    }, 1000);
  }
  addEventListener("keydown", (e) => { if (e.key === "Escape") close(); });

  // Janela pré-carregada: aparece (sem roubar o foco) só com a miniatura pronta.
  if (media instanceof HTMLImageElement) await media.decode().catch(() => undefined);
  await invoke("show_inactive");
}
