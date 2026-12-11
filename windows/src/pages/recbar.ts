import { h, icon, invoke, params } from "../lib";

interface RecStatus { elapsed: number; paused: boolean }

export function mount(root: HTMLElement) {
  document.body.style.background = "transparent";
  const gif = params.get("gif") === "1";
  const time = h("span.time", {}, "00:00");
  const state = h("span.state");
  const dot = h("div.dot");
  const tool = (ic: string, label: string, onClick: () => void) => {
    const b = h("button.tool", { title: label, onclick: onClick }, icon(ic, 16), h("span", {}, label));
    return b;
  };
  const pauseBtn = tool("pause", "Pausar", () => control("pause"));
  const control = async (action: string) => { await invoke("recording_control", { action }); tick(); };

  root.append(
    h("style", {}, `
      .bar { margin: 4px; height: calc(100% - 8px); display: flex; align-items: center; gap: 2px; padding: 0 6px 0 14px;
        border-radius: 14px; background: rgba(28,28,32,.95); color: #fff; box-shadow: 0 6px 22px rgba(0,0,0,.4), inset 0 0 0 1px rgba(255,255,255,.1);
        font-family: "Segoe UI Variable Text","Segoe UI",sans-serif; user-select: none; }
      .info { display: flex; align-items: center; gap: 8px; padding-right: 10px; }
      .dot { width: 10px; height: 10px; border-radius: 50%; background: #e8383d; }
      .dot.paused { background: #f5a623; }
      .time { font: 600 15px "Cascadia Mono", Consolas, monospace; min-width: 52px; }
      .tag { font-size: 10px; font-weight: 700; padding: 2px 6px; border-radius: 4px; background: rgba(255,255,255,.18); }
      .state { font-size: 11px; font-weight: 600; color: #f5a623; }
      .sep { width: 1px; height: 30px; background: rgba(255,255,255,.14); margin: 0 4px; }
      .tool { display: flex; flex-direction: column; align-items: center; gap: 3px; min-width: 58px; height: 44px; border: 0; border-radius: 9px;
        background: transparent; color: #fff; font-family: inherit; font-size: 10px; font-weight: 500; cursor: pointer; }
      .tool:hover { background: rgba(255,255,255,.1); }
      .stop { margin-left: 6px; height: 38px; padding: 0 16px; border: 0; border-radius: 99px; background: #e8383d; color: #fff;
        display: flex; align-items: center; gap: 7px; font-family: inherit; font-size: 13px; font-weight: 700; cursor: pointer; }
      .stop:hover { background: #f04449; }
      .sq { width: 10px; height: 10px; border-radius: 2px; background: #fff; }`),
    h("div.bar", { "data-tauri-drag-region": "" },
      h("div.info", { "data-tauri-drag-region": "" }, dot, time, gif ? h("span.tag", {}, "GIF") : null, state),
      h("i.sep"),
      pauseBtn,
      tool("restart", "Reiniciar", () => control("restart")),
      tool("trash", "Descartar", () => { if (confirm("Descartar esta gravação?")) control("discard"); }),
      h("button.stop", { title: "Parar e salvar", onclick: () => invoke("stop_recording") }, h("i.sq"), "Parar"),
    ),
  );

  async function tick() {
    const s = await invoke<RecStatus | null>("recording_elapsed");
    if (s == null) return;
    const t = Math.floor(s.elapsed);
    time.textContent = `${String(Math.floor(t / 60)).padStart(2, "0")}:${String(t % 60).padStart(2, "0")}`;
    dot.classList.toggle("paused", s.paused);
    state.textContent = s.paused ? "Pausado" : "";
    pauseBtn.replaceChildren(icon(s.paused ? "play" : "pause", 16), h("span", {}, s.paused ? "Retomar" : "Pausar"));
  }
  setInterval(tick, 500);
  tick();
}
