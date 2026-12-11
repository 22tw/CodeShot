import { h, icon, invoke } from "../lib";

interface Status { running: boolean; auto: boolean; frames: number; width: number; height: number; maxed: boolean }

/** Painel da captura com rolagem: iniciar/pausar, rolar sozinho, concluir, cancelar. */
export function mount(root: HTMLElement) {
  document.documentElement.style.background = "transparent";
  document.body.style.background = "transparent";
  const control = async (action: string) => { await invoke("scroll_control", { action }); tick(); };

  const state = h("span.state", {}, "Pronto");
  const size = h("span.size", {}, "—");
  const dot = h("i.dot");
  const thumb = h("img.thumb", { alt: "" }) as HTMLImageElement;
  const startBtn = h("button.main", { onclick: () => control("toggle") });
  const autoBtn = h("button.tool", { title: "Rolar a página sozinho (não mexe no seu mouse)", onclick: () => control("auto") });
  const tip = h("div.tip", {}, "Clique em Iniciar e role a página devagar dentro da área (ou ligue Rolar sozinho).");

  root.append(
    h("style", {}, CSS),
    h("div.bar", { "data-tauri-drag-region": "" },
      h("div.preview", {}, thumb),
      h("div.info", { "data-tauri-drag-region": "" }, h("div.row", {}, dot, state), size, tip),
      startBtn,
      autoBtn,
      h("i.sep"),
      h("button.done", { title: "Emendar e salvar (Enter)", onclick: () => control("done") }, icon("check", 16), "Concluir"),
      h("button.tool", { title: "Cancelar (Esc)", onclick: () => control("cancel") }, icon("x", 17), h("span", {}, "Cancelar")),
    ),
  );

  let lastFrames = -1;
  async function tick() {
    const s = await invoke<Status | null>("scroll_status");
    if (!s) return;
    dot.className = `dot ${s.running ? "on" : ""}`;
    state.textContent = s.maxed ? "Altura máxima atingida" : s.running ? (s.auto ? "Rolando sozinho…" : "Capturando: role a página") : s.frames ? "Pausado" : "Pronto";
    size.textContent = s.frames ? `${s.width} × ${s.height} px · ${s.frames} ${s.frames === 1 ? "trecho" : "trechos"}` : `${s.width} px de largura`;
    tip.style.display = s.frames ? "none" : "";
    startBtn.replaceChildren(icon(s.running ? "pause" : "play", 16), s.running ? "Pausar" : s.frames ? "Continuar" : "Iniciar");
    autoBtn.className = `tool ${s.auto ? "on" : ""}`;
    autoBtn.replaceChildren(icon("scroll", 17), h("span", {}, "Rolar sozinho"));
    if (s.frames !== lastFrames) {
      lastFrames = s.frames;
      const b64 = s.frames ? await invoke<string | null>("scroll_preview") : null;
      thumb.style.visibility = b64 ? "visible" : "hidden";
      if (b64) thumb.src = `data:image/png;base64,${b64}`;
    }
  }
  addEventListener("keydown", (e) => {
    if (e.key === "Escape") control("cancel");
    if (e.key === "Enter") control("done");
    if (e.key === " ") { e.preventDefault(); control("toggle"); }
  });
  setInterval(tick, 400);
  tick();
}

const CSS = `
.bar { margin: 4px; height: calc(100% - 8px); display: flex; align-items: center; gap: 4px; padding: 0 8px 0 6px; border-radius: 14px;
  background: rgba(28,28,32,.96); color: #fff; box-shadow: 0 8px 26px rgba(0,0,0,.45), inset 0 0 0 1px rgba(255,255,255,.1);
  font-family: "Segoe UI Variable Text","Segoe UI",sans-serif; user-select: none; }
.preview { width: 44px; height: 64px; border-radius: 6px; overflow: hidden; background: rgba(255,255,255,.08); display: flex; align-items: flex-end; flex: none; }
.thumb { width: 100%; visibility: hidden; }
.info { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; padding: 0 8px; }
.row { display: flex; align-items: center; gap: 7px; }
.dot { width: 9px; height: 9px; border-radius: 50%; background: rgba(255,255,255,.35); }
.dot.on { background: #34c759; }
.state { font-size: 13px; font-weight: 600; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.size { font-size: 11px; color: rgba(255,255,255,.6); }
.tip { font-size: 10.5px; color: rgba(255,255,255,.5); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.main, .done { display: flex; align-items: center; gap: 6px; height: 38px; padding: 0 14px; border: 0; border-radius: 99px; color: #fff;
  font-family: inherit; font-size: 13px; font-weight: 700; cursor: pointer; flex: none; }
.main { background: rgba(255,255,255,.14); } .main:hover { background: rgba(255,255,255,.2); }
.done { background: #2f6fec; } .done:hover { background: #3d7bf5; }
.tool { display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 3px; min-width: 64px; height: 52px; border: 0;
  border-radius: 9px; background: transparent; color: rgba(255,255,255,.75); font-family: inherit; font-size: 10px; font-weight: 500; cursor: pointer; flex: none; }
.tool:hover { background: rgba(255,255,255,.1); }
.tool.on { background: rgba(79,124,255,.28); color: #fff; }
.sep { width: 1px; height: 34px; background: rgba(255,255,255,.14); margin: 0 4px; flex: none; }
`;
