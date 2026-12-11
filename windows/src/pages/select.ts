import { getCurrentWebviewWindow } from "@tauri-apps/api/webviewWindow";
import { h, icon, invoke, params, type Settings } from "../lib";

interface MonitorInfo { index: number; x: number; y: number; width: number; height: number; scale: number }
interface WinRect { title: string; x: number; y: number; width: number; height: number }
interface Area { monitor: number; x: number; y: number; width: number; height: number }
/** Uma captura. A janela do seletor fica aberta (oculta) entre as capturas. */
interface Info { session: number; monitor: MonitorInfo; mode: string; windows: WinRect[]; last: Area | null; settings: Settings; focus: boolean }
type Rect = { x: number; y: number; w: number; h: number };
type Handle = "nw" | "n" | "ne" | "e" | "se" | "s" | "sw" | "w";

const HINT: Record<string, string> = {
  scrolling: "Arraste a área que vai rolar (ex.: o conteúdo da página) · Esc cancela",
  area: "Arraste para capturar · Enter usa a área anterior · Esc cancela",
  window: "Clique numa janela para capturar · Esc cancela",
  ocr: "Arraste sobre o texto para reconhecer · Esc cancela",
  timer: "Arraste a área; a captura acontece após o timer · Esc cancela",
  allinone: "Arraste para selecionar uma área · Esc cancela",
  video: "Arraste para escolher a área da gravação, ou clique para usar a tela inteira",
  gif: "Arraste para escolher a área do GIF, ou clique para usar a tela inteira",
};

const CURSORS: Record<Handle, string> = {
  nw: "nwse-resize", se: "nwse-resize", ne: "nesw-resize", sw: "nesw-resize", n: "ns-resize", s: "ns-resize", e: "ew-resize", w: "ew-resize",
};

export async function mount(root: HTMLElement) {
  const m = Number(params.get("m") ?? 0);
  const win = getCurrentWebviewWindow();
  const cv = document.createElement("canvas");
  const hud = h("div.hud-layer");
  root.append(h("style", {}, CSS), cv, hud);
  // Janela transparente: com o canvas limpo ela some de vez, sem piscar a captura anterior.
  document.documentElement.style.background = "transparent";
  Object.assign(document.body.style, { cursor: "crosshair", background: "transparent" });
  Object.assign(cv.style, { position: "fixed", inset: "0", width: "100vw", height: "100vh" });

  const dpr = () => devicePixelRatio || 1;
  const ctx = cv.getContext("2d")!;

  // estado da sessão atual
  let info = {} as Info;
  let s = {} as Settings;
  let frame: ImageBitmap | null = null;
  let session = -1;
  let ended = -1;
  let active = false;
  let endSeq = 0;
  let mode = ""; // "allinone" vira "video"/"gif" quando o usuário escolhe gravar
  const adjustable = () => mode === "allinone" || mode === "video" || mode === "gif";
  const toPx = (v: number) => (v * info.monitor.width) / innerWidth;
  const fromPx = (v: number) => (v * innerWidth) / info.monitor.width;

  let cur = { x: -1, y: -1 };
  let ctrl = false;
  let sel: Rect | null = null;
  let drag: { kind: "create" | "move" | "resize"; handle?: Handle; sx: number; sy: number; orig: Rect | null } | null = null;
  let hoverWin: WinRect | null = null;

  const resize = () => {
    cv.width = Math.round(innerWidth * dpr());
    cv.height = Math.round(innerHeight * dpr());
    if (!active) return;
    draw();
    updateHud();
  };

  // ---------------- sessão ----------------
  async function start(p: Info) {
    if (p.session === session) return;
    session = p.session;
    endSeq++; // cancela um "esconder" pendente da sessão anterior
    let buf: ArrayBuffer;
    try {
      buf = await invoke<ArrayBuffer>("selection_frame", { monitor: m, session: p.session });
    } catch {
      return; // sessão já encerrada
    }
    const bmp = await createImageBitmap(new ImageData(new Uint8ClampedArray(buf), p.monitor.width, p.monitor.height));
    if (session !== p.session || ended === p.session) { bmp.close(); return; }
    frame?.close();
    frame = bmp;
    info = p;
    s = p.settings;
    mode = p.mode;
    cur = { x: -1, y: -1 };
    ctrl = false;
    drag = null;
    hoverWin = null;
    micList = null;
    sel = null;
    // Gravação: começa com a última área usada (ajustável).
    if ((mode === "video" || mode === "gif") && p.last) {
      sel = { x: fromPx(p.last.x), y: fromPx(p.last.y), w: fromPx(p.last.width), h: fromPx(p.last.height) };
    }
    cv.style.cursor = "crosshair";
    active = true;
    resize();
    await invoke("selector_show", { focus: p.focus });
  }

  /** Limpa a tela, espera o quadro limpo ser exibido e esconde a janela. */
  async function end(sid = session) {
    if (sid !== session) return;
    ended = sid;
    active = false;
    drag = null;
    sel = null;
    hud.replaceChildren();
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    ctx.clearRect(0, 0, cv.width, cv.height);
    const my = ++endSeq;
    await frames();
    if (my === endSeq && !active) invoke("selector_hide");
  }

  // ---------------- desenho ----------------
  function draw() {
    if (!active || !frame) return;
    const W = cv.width, H = cv.height;
    const k = W / innerWidth;
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    ctx.drawImage(frame, 0, 0, W, H);
    let r: Rect | null = sel;
    if (mode === "window" && hoverWin) {
      r = { x: fromPx(hoverWin.x), y: fromPx(hoverWin.y), w: fromPx(hoverWin.width), h: fromPx(hoverWin.height) };
    }
    const dim = Math.min(0.6, Math.max(0, s.overlay_dim ?? 0.2));
    if (dim > 0) {
      ctx.fillStyle = `rgba(0,0,0,${dim})`;
      ctx.beginPath();
      ctx.rect(0, 0, W, H);
      if (r) ctx.rect(r.x * k, r.y * k, r.w * k, r.h * k);
      ctx.fill("evenodd");
    }
    if (r) {
      ctx.strokeStyle = "#fff";
      ctx.lineWidth = 1.5 * k;
      ctx.strokeRect(r.x * k, r.y * k, r.w * k, r.h * k);
      const label = mode === "window" && hoverWin ? hoverWin.title : `${Math.round(toPx(r.w))} × ${Math.round(toPx(r.h))}`;
      if (!adjustable() || drag) pill(label, r.x * k, (r.y + r.h + 8) * k, k);
      if (adjustable() && sel && drag?.kind !== "create") handles(sel, k);
    }
    const creating = !sel || drag?.kind === "create";
    if (mode !== "window" && cur.x >= 0 && creating) {
      const guides = s.crosshair === "always" || (s.crosshair === "ctrl" && ctrl);
      if (guides) {
        ctx.strokeStyle = "rgba(255,255,255,0.55)";
        ctx.lineWidth = 1;
        ctx.setLineDash([4 * k, 4 * k]);
        ctx.beginPath();
        ctx.moveTo(cur.x * k, 0); ctx.lineTo(cur.x * k, H);
        ctx.moveTo(0, cur.y * k); ctx.lineTo(W, cur.y * k);
        ctx.stroke();
        ctx.setLineDash([]);
        if (!drag) pill(`${Math.round(toPx(cur.x))}, ${Math.round(toPx(cur.y))}`, (cur.x + 14) * k, (cur.y + 14) * k, k);
      }
      if (s.magnifier) magnifier(k);
    }
  }

  function handles(r: Rect, k: number) {
    for (const [, x, y] of handlePoints(r)) {
      ctx.beginPath();
      ctx.arc(x * k, y * k, 4.5 * k, 0, Math.PI * 2);
      ctx.fillStyle = "#fff";
      ctx.fill();
      ctx.strokeStyle = "rgba(0,0,0,.35)";
      ctx.lineWidth = 1 * k;
      ctx.stroke();
    }
  }

  function handlePoints(r: Rect): [Handle, number, number][] {
    const { x, y, w, h: hh } = r;
    return [["nw", x, y], ["n", x + w / 2, y], ["ne", x + w, y], ["e", x + w, y + hh / 2],
      ["se", x + w, y + hh], ["s", x + w / 2, y + hh], ["sw", x, y + hh], ["w", x, y + hh / 2]];
  }

  function hit(x: number, y: number): { handle?: Handle; inside: boolean } {
    if (!sel || !adjustable()) return { inside: false };
    for (const [hd, hx, hy] of handlePoints(sel)) if (Math.abs(hx - x) <= 8 && Math.abs(hy - y) <= 8) return { handle: hd, inside: true };
    return { inside: x >= sel.x && y >= sel.y && x <= sel.x + sel.w && y <= sel.y + sel.h };
  }

  function roundRect(x: number, y: number, w: number, hh: number, r: number, fill: string) {
    ctx.fillStyle = fill;
    ctx.beginPath();
    ctx.roundRect(x, y, w, hh, r);
    ctx.fill();
  }

  function pill(text: string, x: number, y: number, k: number) {
    ctx.font = `600 ${12 * k}px "Segoe UI Variable Text","Segoe UI",sans-serif`;
    const w = Math.min(ctx.measureText(text).width + 16 * k, 420 * k);
    x = Math.min(x, cv.width - w - 6 * k);
    y = Math.min(y, cv.height - 28 * k);
    roundRect(x, y, w, 22 * k, 6 * k, "rgba(20,20,24,0.85)");
    ctx.fillStyle = "#fff";
    ctx.textBaseline = "middle";
    ctx.save();
    ctx.beginPath(); ctx.rect(x, y, w - 6 * k, 22 * k); ctx.clip();
    ctx.fillText(text, x + 8 * k, y + 11 * k);
    ctx.restore();
  }

  function magnifier(k: number) {
    const size = 112 * k, zoom = 8;
    const sx = toPx(cur.x) - size / zoom / 2 * (info.monitor.width / cv.width);
    const sy = toPx(cur.y) - size / zoom / 2 * (info.monitor.width / cv.width);
    const src = (size / zoom) * (info.monitor.width / cv.width);
    let x = (cur.x + 22) * k, y = (cur.y + 44) * k;
    if (x + size > cv.width) x = (cur.x - 22) * k - size;
    if (y + size > cv.height) y = (cur.y - 22) * k - size;
    ctx.save();
    ctx.beginPath();
    ctx.roundRect(x, y, size, size, 12 * k);
    ctx.clip();
    ctx.imageSmoothingEnabled = false;
    const fx = frame!.width / info.monitor.width;
    ctx.drawImage(frame!, sx * fx, sy * fx, src * fx, src * fx, x, y, size, size);
    ctx.imageSmoothingEnabled = true;
    ctx.strokeStyle = "rgba(255,80,80,0.9)";
    ctx.lineWidth = 1.5 * k;
    ctx.beginPath();
    ctx.moveTo(x + size / 2, y); ctx.lineTo(x + size / 2, y + size);
    ctx.moveTo(x, y + size / 2); ctx.lineTo(x + size, y + size / 2);
    ctx.stroke();
    ctx.restore();
    ctx.strokeStyle = "#fff";
    ctx.lineWidth = 2 * k;
    ctx.beginPath(); ctx.roundRect(x, y, size, size, 12 * k); ctx.stroke();
  }

  // ---------------- painéis ----------------
  const saveSettings = (patch: Partial<Settings>) => {
    s = { ...s, ...patch };
    invoke("set_settings", { settings: s }).catch(() => undefined);
  };

  let micList: string[] | null = null;
  async function loadMics() {
    if (micList) return;
    micList = await invoke<string[]>("list_mics").catch(() => []);
    updateHud();
  }

  const btn = (ic: string, label: string, onClick: () => void, cls = "") =>
    h("button", { className: `hb ${cls}`.trim(), title: label, onclick: onClick }, icon(ic, 17), h("span", {}, label));
  const div = () => h("i.hd");

  function allInOneHud() {
    return h("div.hud",
      {},
      btn("camera", "Capturar", () => finish("capture"), "prominent"),
      btn("copy", "Copiar", () => finish("copy")),
      btn("pencil", "Anotar", () => finish("annotate")),
      btn("pin", "Fixar", () => finish("pin")),
      div(),
      btn("ocr", "Texto", () => finish("ocr")),
      btn("timer", "Timer", () => finish("timer")),
      btn("scroll", "Rolagem", () => finish("scrolling")),
      div(),
      btn("video", "Vídeo", () => { mode = "video"; update(); }),
      btn("film", "GIF", () => { mode = "gif"; update(); }),
      div(),
      btn("x", "Cancelar", cancel),
    );
  }

  function recordHud(r: Rect) {
    const gif = mode === "gif";
    const seg = h("div.seg",
      {},
      h("button", { className: gif ? "" : "on", onclick: () => { mode = "video"; update(); } }, icon("video", 15), "Vídeo"),
      h("button", { className: gif ? "on" : "", onclick: () => { mode = "gif"; update(); } }, icon("film", 15), "GIF"),
    );
    const toggle = (ic: string, label: string, on: boolean, put: (v: boolean) => void, disabled = false) =>
      h("button", {
        className: `hb toggle ${on ? "on" : ""} ${disabled ? "disabled" : ""}`,
        title: label,
        onclick: () => { if (!disabled) { put(!on); updateHud(); } },
      }, icon(ic, 17), h("span", {}, label));

    const micOn = !gif && s.record_mic;
    const mic = toggle("mic", "Microfone", micOn, (v) => { saveSettings({ record_mic: v }); if (v) loadMics(); }, gif);
    let micPick: Node | null = null;
    if (micOn) {
      loadMics();
      const picker = h("select.micsel", { title: "Microfone", onchange: (e: Event) => saveSettings({ mic_device: (e.target as HTMLSelectElement).value }) });
      const list = micList ?? [];
      if (!micList) picker.append(h("option", {}, "Procurando…"));
      else if (!list.length) picker.append(h("option", {}, "Nenhum microfone"));
      for (const n of list) picker.append(h("option", { value: n, selected: n === s.mic_device || (!s.mic_device && n === list[0]) }, n));
      micPick = picker;
    }
    return h("div.hud",
      {},
      seg,
      div(),
      mic,
      micPick,
      toggle("select", "Cursor", s.show_cursor, (v) => saveSettings({ show_cursor: v })),
      toggle("timer", "Contagem", s.show_countdown, (v) => saveSettings({ show_countdown: v })),
      div(),
      btn("fullscreen", "Tela inteira", () => { sel = { x: 0, y: 0, w: innerWidth, h: innerHeight }; update(); }),
      h("div.size", {}, h("b", {}, `${Math.round(toPx(r.w))} × ${Math.round(toPx(r.h))}`), h("small", {}, "px")),
      div(),
      btn("x", "Cancelar", cancel),
      h("button.rec", { title: "Começar a gravar (Enter)", onclick: () => finish(gif ? "gif" : "video") },
        h("i.recdot"), gif ? "Gravar GIF" : "Gravar"),
    );
  }

  function updateHud() {
    hud.replaceChildren();
    if (drag) return;
    let panel: HTMLElement;
    if (sel && adjustable()) {
      panel = mode === "allinone" ? allInOneHud() : recordHud(sel);
    } else if (!sel) {
      panel = h("div.hint", {}, HINT[mode] ?? HINT.area);
    } else return;
    hud.append(panel);
    const pw = panel.offsetWidth, ph = panel.offsetHeight;
    let x: number, y: number;
    if (sel && adjustable()) {
      x = sel.x + sel.w / 2 - pw / 2;
      y = sel.y + sel.h + 12;                                   // embaixo
      if (y + ph > innerHeight - 8) y = sel.y - ph - 12;        // em cima
      if (y < 8) y = sel.y + sel.h - ph - 16;                   // dentro
    } else {
      x = innerWidth / 2 - pw / 2;
      y = 24;
    }
    x = Math.min(Math.max(8, x), innerWidth - pw - 8);
    Object.assign(panel.style, { left: `${x}px`, top: `${y}px` });
  }

  function update() {
    if (!active) return;
    requestAnimationFrame(draw);
    updateHud();
  }

  // ---------------- ações ----------------
  async function finish(action?: string, r: Rect | null = sel) {
    if (!r || !active) return;
    const area: Area = {
      monitor: info.monitor.index,
      x: Math.max(0, Math.round(toPx(r.x))),
      y: Math.max(0, Math.round(toPx(r.y))),
      width: Math.round(toPx(r.w)),
      height: Math.round(toPx(r.h)),
    };
    void end();
    await invoke("finish_selection", { area, action: action ?? null });
  }
  const cancel = () => {
    if (!active) return;
    void end();
    invoke("cancel_selection");
  };

  function windowAt(x: number, y: number) {
    const px = toPx(x), py = toPx(y);
    return info.windows.find((w) => px >= w.x && py >= w.y && px < w.x + w.width && py < w.y + w.height) ?? null;
  }

  const clamp = (r: Rect): Rect => {
    const w = Math.min(r.w, innerWidth), hh = Math.min(r.h, innerHeight);
    return { x: Math.min(Math.max(0, r.x), innerWidth - w), y: Math.min(Math.max(0, r.y), innerHeight - hh), w, h: hh };
  };

  cv.addEventListener("mousemove", (e) => {
    if (!active) return;
    cur = { x: e.clientX, y: e.clientY };
    ctrl = e.ctrlKey;
    if (mode === "window") { hoverWin = windowAt(e.clientX, e.clientY); requestAnimationFrame(draw); return; }
    if (drag) {
      const dx = e.clientX - drag.sx, dy = e.clientY - drag.sy;
      if (drag.kind === "create") {
        let w = dx, hh = dy;
        if (e.shiftKey) { const q = Math.max(Math.abs(w), Math.abs(hh)); w = Math.sign(w) * q; hh = Math.sign(hh) * q; }
        sel = { x: Math.min(drag.sx, drag.sx + w), y: Math.min(drag.sy, drag.sy + hh), w: Math.abs(w), h: Math.abs(hh) };
      } else if (drag.kind === "move" && drag.orig) {
        sel = clamp({ ...drag.orig, x: drag.orig.x + dx, y: drag.orig.y + dy });
      } else if (drag.kind === "resize" && drag.orig && drag.handle) {
        const o = drag.orig, hd = drag.handle;
        let x1 = o.x, y1 = o.y, x2 = o.x + o.w, y2 = o.y + o.h;
        if (hd.includes("w")) x1 += dx;
        if (hd.includes("e")) x2 += dx;
        if (hd.includes("n")) y1 += dy;
        if (hd.includes("s")) y2 += dy;
        sel = { x: Math.min(x1, x2), y: Math.min(y1, y2), w: Math.abs(x2 - x1), h: Math.abs(y2 - y1) };
      }
    } else {
      const t = hit(e.clientX, e.clientY);
      cv.style.cursor = t.handle ? CURSORS[t.handle] : t.inside ? "move" : "crosshair";
    }
    requestAnimationFrame(draw);
  });

  cv.addEventListener("mousedown", (e) => {
    if (!active) return;
    if (e.button !== 0) { cancel(); return; }
    if (mode === "window") {
      const w = windowAt(e.clientX, e.clientY);
      if (w) finish(undefined, { x: fromPx(w.x), y: fromPx(w.y), w: fromPx(w.width), h: fromPx(w.height) });
      return;
    }
    const t = hit(e.clientX, e.clientY);
    if (t.handle) drag = { kind: "resize", handle: t.handle, sx: e.clientX, sy: e.clientY, orig: sel };
    else if (t.inside) drag = { kind: "move", sx: e.clientX, sy: e.clientY, orig: sel };
    else { drag = { kind: "create", sx: e.clientX, sy: e.clientY, orig: sel }; sel = null; }
    updateHud();
  });

  addEventListener("mouseup", () => {
    if (!drag || !active) return;
    const kind = drag.kind, orig = drag.orig;
    drag = null;
    const tiny = !sel || sel.w < 4 || sel.h < 4;
    if (kind === "create" && tiny) {
      if (mode === "video" || mode === "gif") sel = { x: 0, y: 0, w: innerWidth, h: innerHeight }; // clique = tela inteira (ainda não grava)
      else sel = adjustable() ? orig : null;
    } else if (!adjustable() && sel) {
      finish();
      return;
    }
    update();
  });

  addEventListener("keydown", (e) => {
    if (!active) return;
    ctrl = e.ctrlKey;
    if (e.key === "Control") { requestAnimationFrame(draw); return; }
    if (e.key === "Escape") { cancel(); return; }
    if (e.key === "Enter") {
      if (sel && adjustable()) finish(mode === "allinone" ? "capture" : mode);
      else if (info.last && mode !== "window") finish(undefined, { x: fromPx(info.last.x), y: fromPx(info.last.y), w: fromPx(info.last.width), h: fromPx(info.last.height) });
      return;
    }
    if (e.key.startsWith("Arrow") && sel && adjustable()) {
      e.preventDefault();
      const d = e.shiftKey ? 10 : 1;
      const [dx, dy] = ({ ArrowLeft: [-d, 0], ArrowRight: [d, 0], ArrowUp: [0, -d], ArrowDown: [0, d] } as Record<string, [number, number]>)[e.key];
      sel = clamp({ ...sel, x: sel.x + dx, y: sel.y + dy });
      update();
    }
  });
  addEventListener("keyup", (e) => { if (active && e.key === "Control") { ctrl = false; requestAnimationFrame(draw); } });
  addEventListener("resize", resize);

  await win.listen<Info>("select:begin", (e) => { start(e.payload); });
  await win.listen<number>("select:end", (e) => { end(e.payload); });
  // Avisa que está pronta; se uma captura já estava esperando por esta janela, começa.
  const pending = await invoke<Info | null>("selector_ready");
  if (pending) start(pending);
}

/** Dois quadros (o segundo garante que o primeiro já foi exibido), com limite se a janela estiver oculta. */
function frames() {
  return new Promise<void>((resolve) => {
    let done = false;
    const finish = () => { if (!done) { done = true; resolve(); } };
    requestAnimationFrame(() => requestAnimationFrame(finish));
    setTimeout(finish, 80);
  });
}

const CSS = `
.hud-layer { position: fixed; inset: 0; pointer-events: none; }
.hud, .hint { position: absolute; pointer-events: auto; display: flex; align-items: center; gap: 2px; padding: 6px;
  border-radius: 14px; background: rgba(28,28,32,.95); color: #fff; box-shadow: 0 10px 30px rgba(0,0,0,.45), inset 0 0 0 1px rgba(255,255,255,.1);
  font: 500 12px "Segoe UI Variable Text","Segoe UI",sans-serif; cursor: default; user-select: none; white-space: nowrap; }
.hint { padding: 9px 16px; border-radius: 99px; font-weight: 600; }
.hb { display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 3px; min-width: 62px; height: 52px; padding: 0 8px;
  border: 0; border-radius: 10px; background: transparent; color: #fff; font: inherit; font-size: 11px; cursor: pointer; }
.hb:hover { background: rgba(255,255,255,.1); }
.hb.prominent { background: #2f6fec; }
.hb.prominent:hover { background: #3d7bf5; }
.hb.toggle { color: rgba(255,255,255,.55); }
.hb.toggle.on { color: #fff; background: rgba(255,255,255,.12); }
.hb.disabled { opacity: .35; cursor: default; }
.hd { width: 1px; height: 32px; margin: 0 4px; background: rgba(255,255,255,.14); }
.seg { display: flex; padding: 3px; gap: 2px; border-radius: 10px; background: rgba(255,255,255,.08); }
.seg button { display: flex; align-items: center; gap: 6px; height: 40px; padding: 0 14px; border: 0; border-radius: 8px;
  background: transparent; color: rgba(255,255,255,.55); font: 600 13px "Segoe UI Variable Text","Segoe UI",sans-serif; cursor: pointer; }
.seg button.on { background: rgba(255,255,255,.16); color: #fff; }
.micsel { max-width: 150px; height: 30px; margin: 0 4px; border-radius: 8px; border: 0; background: rgba(255,255,255,.1); color: #fff; font: inherit; padding: 0 6px; }
.micsel option { color: #111; }
.size { display: flex; flex-direction: column; align-items: center; min-width: 92px; font-size: 13px; }
.size small { color: rgba(255,255,255,.5); font-size: 10px; }
.rec { display: flex; align-items: center; gap: 8px; height: 40px; margin-left: 4px; padding: 0 18px; border: 0; border-radius: 99px;
  background: #e8383d; color: #fff; font: 700 14px "Segoe UI Variable Text","Segoe UI",sans-serif; cursor: pointer; }
.rec:hover { background: #f04449; }
.recdot { width: 10px; height: 10px; border-radius: 50%; background: #fff; }
`;
