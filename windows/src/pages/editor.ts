import { getCurrentWindow } from "@tauri-apps/api/window";
import { save as saveDialog } from "@tauri-apps/plugin-dialog";
import { startDrag } from "@crabnebula/tauri-plugin-drag";
import { h, icon, iconButton, invoke, params, popover, type Settings } from "../lib";

// ---------------- modelo ----------------
type Kind = "rect" | "filled" | "ellipse" | "line" | "arrow" | "pencil" | "highlighter" | "text" | "counter" | "redact" | "spotlight";
type Tool = "select" | "crop" | Kind | "background";
type Redact = "pixel" | "blur" | "black";
type TextStyle = "plain" | "outline" | "box";

interface Obj {
  id: number; kind: Kind;
  x1: number; y1: number; x2: number; y2: number;
  pts?: [number, number][];
  color: string; width: number; shadow: boolean;
  text?: string; size?: number; tstyle?: TextStyle; n?: number; redact?: Redact; inverse?: boolean;
}

const TOOLS: { id: Tool; key: string; title: string; icon: string }[] = [
  { id: "select", key: "V", title: "Mover", icon: "select" },
  { id: "crop", key: "K", title: "Cortar", icon: "crop" },
  { id: "arrow", key: "A", title: "Seta", icon: "arrow" },
  { id: "line", key: "L", title: "Linha", icon: "line" },
  { id: "rect", key: "R", title: "Retângulo", icon: "rect" },
  { id: "filled", key: "F", title: "Retângulo preenchido", icon: "filled" },
  { id: "ellipse", key: "E", title: "Elipse", icon: "ellipse" },
  { id: "pencil", key: "D", title: "Lápis", icon: "pencil" },
  { id: "highlighter", key: "H", title: "Marca-texto", icon: "highlighter" },
  { id: "text", key: "T", title: "Texto", icon: "text" },
  { id: "counter", key: "C", title: "Contador", icon: "counter" },
  { id: "redact", key: "P", title: "Ocultar (pixelizar/desfocar)", icon: "redact" },
  { id: "spotlight", key: "M", title: "Spotlight", icon: "spotlight" },
  { id: "background", key: "B", title: "Fundo", icon: "background" },
];
const GROUPS: Tool[][] = [["select", "crop"], ["arrow", "line", "rect", "filled", "ellipse"], ["pencil", "highlighter", "text", "counter"], ["redact", "spotlight"], ["background"]];
const COLORS = ["#FF3B30", "#FF9500", "#FFCC00", "#34C759", "#30B0C7", "#007AFF", "#5856D6", "#AF52DE", "#FF2D55", "#1C1C1E", "#8E8E93", "#FFFFFF"];
const WIDTHS = [2, 4, 6, 10, 16];
const GRADIENTS: [string, string][] = [
  ["#5B5BF7", "#14B8C4"], ["#FF7A59", "#FFC15E"], ["#7F5AF0", "#2CB67D"], ["#F72585", "#7209B7"],
  ["#0F2027", "#2C5364"], ["#E0EAFC", "#CFDEF3"], ["#11998E", "#38EF7D"], ["#FC5C7D", "#6A82FB"],
];

export async function mount(root: HTMLElement) {
  const id = params.get("id")!;
  const win = getCurrentWindow();

  // estado
  let base = await loadBase(await invoke<string>("read_image_b64", { id }));
  let objs: Obj[] = [];
  let tool: Tool = "arrow";
  let color = localStorage.getItem("cs.color") ?? "#FF3B30";
  let width = Number(localStorage.getItem("cs.width") ?? 4);
  let fontSize = 28;
  let tstyle: TextStyle = "plain";
  let redact: Redact = "pixel";
  let shadow = localStorage.getItem("cs.shadow") !== "0";
  let inverse = false;
  let selected: number | null = null;
  let crop: { x: number; y: number; w: number; h: number } | null = null;
  const bg = { on: false, grad: 0, solid: null as string | null, padding: 64, radius: 12, shadow: true };
  let zoom = 1;
  let dirty = false;
  let seq = 1;
  const undo: { objs: Obj[]; base: HTMLCanvasElement }[] = [];
  const redo: typeof undo = [];

  // DOM
  const cv = h("canvas.cv");
  const ctx = cv.getContext("2d")!;
  const stage = h("div.stage", {}, h("div.paper", {}, cv));
  const toolbar = h("div.tools");
  const props = h("div.props");
  const zoomLabel = h("button.zl", { onclick: (e: MouseEvent) => zoomMenu(e.currentTarget as HTMLElement) });
  const sizeLabel = h("span.dim");
  const undoBtn = iconButton("undo", "Desfazer (Ctrl+Z)", () => doUndo());
  const redoBtn = iconButton("redo", "Refazer (Ctrl+Y)", () => doRedo());

  root.append(
    h("style", {}, CSS),
    h("div.ed", {},
      h("div.top", {}, h("div.spacer"), toolbar, h("div.spacer.r", {}, undoBtn, redoBtn)),
      props,
      stage,
      h("div.bottom", {},
        h("div.zoom", {}, iconButton("minus", "Diminuir (Ctrl -)", () => setZoom(zoom / 1.25)), zoomLabel, iconButton("plus", "Aumentar (Ctrl +)", () => setZoom(zoom * 1.25))),
        sizeLabel,
        h("div.spacer"),
        h("div.dragme", { title: "Arraste a imagem final para qualquer app", onmousedown: dragOut }, icon("hand"), "Arraste-me"),
        h("div.spacer"),
        iconButton("pin", "Fixar na tela", async () => { await exportTo("save"); invoke("item_action", { id, action: "pin" }); }),
        iconButton("more", "Mais", () => undefined, "more"),
        h("button.btn", { title: "Copiar com as edições (Ctrl+C)", onclick: () => exportAndClose("copy") }, "Copiar"),
        h("button.btn.primary", { title: "Salvar com as edições (Ctrl+S)", onclick: () => exportAndClose("save") }, "Salvar"),
      ),
    ),
  );
  root.querySelector<HTMLButtonElement>(".more")!.onclick = (e) => {
    const close = popover(e.currentTarget as HTMLElement, h("div.menu", {},
      h("button", { onclick: () => { close(); saveAs(); } }, icon("download"), "Salvar como…"),
      h("button", { onclick: () => { close(); exportTo("copy"); } }, icon("copy"), "Copiar"),
    ));
  };

  // ---------------- utilidades ----------------
  function loadBase(src: string): Promise<HTMLCanvasElement> {
    return new Promise((res, rej) => {
      const im = new Image();
      im.onload = () => {
        const c = document.createElement("canvas");
        c.width = im.naturalWidth; c.height = im.naturalHeight;
        c.getContext("2d")!.drawImage(im, 0, 0);
        res(c);
      };
      im.onerror = rej;
      im.src = src;
    });
  }
  const pad = () => (bg.on ? bg.padding * dpr() : 0);
  const dpr = () => Math.max(1, Math.round(devicePixelRatio || 1));
  const sel = () => objs.find((o) => o.id === selected) ?? null;
  const norm = (o: { x1: number; y1: number; x2: number; y2: number }) => ({
    x: Math.min(o.x1, o.x2), y: Math.min(o.y1, o.y2), w: Math.abs(o.x2 - o.x1), h: Math.abs(o.y2 - o.y1),
  });
  const isLine = (k: Kind) => k === "line" || k === "arrow";
  const isPath = (k: Kind) => k === "pencil" || k === "highlighter";
  const snapshot = () => { undo.push({ objs: structuredClone(objs), base }); redo.length = 0; dirty = true; refreshBars(); };
  function doUndo() { const s = undo.pop(); if (!s) return; redo.push({ objs: structuredClone(objs), base }); objs = s.objs; base = s.base; selected = null; refreshBars(); render(); }
  function doRedo() { const s = redo.pop(); if (!s) return; undo.push({ objs: structuredClone(objs), base }); objs = s.objs; base = s.base; selected = null; refreshBars(); render(); }

  // ---------------- render ----------------
  function render(withSelection = true) {
    const p = pad();
    const W = base.width + p * 2, H = base.height + p * 2;
    if (cv.width !== W || cv.height !== H) { cv.width = W; cv.height = H; applyZoom(); requestAnimationFrame(() => fitIfOverflow()); }
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    ctx.clearRect(0, 0, W, H);
    if (bg.on) {
      if (bg.solid) ctx.fillStyle = bg.solid;
      else {
        const [a, b] = GRADIENTS[bg.grad];
        const g = ctx.createLinearGradient(0, 0, W, H);
        g.addColorStop(0, a); g.addColorStop(1, b);
        ctx.fillStyle = g;
      }
      ctx.fillRect(0, 0, W, H);
      const r = bg.radius * dpr();
      if (bg.shadow) {
        ctx.save();
        ctx.shadowColor = "rgba(0,0,0,.35)"; ctx.shadowBlur = 36 * dpr(); ctx.shadowOffsetY = 12 * dpr();
        ctx.fillStyle = "#fff";
        ctx.beginPath(); ctx.roundRect(p, p, base.width, base.height, r); ctx.fill();
        ctx.restore();
      }
      ctx.save();
      ctx.beginPath(); ctx.roundRect(p, p, base.width, base.height, r); ctx.clip();
    } else ctx.save();
    ctx.translate(p, p);
    ctx.drawImage(base, 0, 0);
    for (const o of objs) if (o.kind === "redact") drawRedact(o);
    const spots = objs.filter((o) => o.kind === "spotlight");
    if (spots.length) {
      ctx.beginPath();
      ctx.rect(0, 0, base.width, base.height);
      for (const s of spots) { const r = norm(s); ctx.roundRect(r.x, r.y, r.w, r.h, 8 * dpr()); }
      ctx.fillStyle = "rgba(0,0,0,.55)";
      ctx.fill("evenodd");
    }
    for (const o of objs) if (o.kind !== "redact" && o.kind !== "spotlight") drawObj(o);
    if (withSelection) {
      const s = sel();
      if (s) drawSelection(s);
      if (tool === "crop") drawCrop();
    }
    ctx.restore();
  }

  function withShadow(o: Obj, fn: () => void) {
    ctx.save();
    if (o.shadow) { ctx.shadowColor = "rgba(0,0,0,.45)"; ctx.shadowBlur = 6 * dpr(); ctx.shadowOffsetY = 2 * dpr(); }
    fn();
    ctx.restore();
  }

  function drawObj(o: Obj) {
    const lw = o.width * dpr();
    ctx.lineCap = "round"; ctx.lineJoin = "round";
    ctx.strokeStyle = o.color; ctx.fillStyle = o.color; ctx.lineWidth = lw;
    const r = norm(o);
    switch (o.kind) {
      case "rect": withShadow(o, () => { ctx.beginPath(); ctx.roundRect(r.x, r.y, r.w, r.h, Math.min(lw, r.w / 2, r.h / 2)); ctx.stroke(); }); break;
      case "filled": withShadow(o, () => { ctx.beginPath(); ctx.roundRect(r.x, r.y, r.w, r.h, 4 * dpr()); ctx.fill(); }); break;
      case "ellipse": withShadow(o, () => { ctx.beginPath(); ctx.ellipse(r.x + r.w / 2, r.y + r.h / 2, r.w / 2, r.h / 2, 0, 0, Math.PI * 2); ctx.stroke(); }); break;
      case "line": withShadow(o, () => { ctx.beginPath(); ctx.moveTo(o.x1, o.y1); ctx.lineTo(o.x2, o.y2); ctx.stroke(); }); break;
      case "arrow": withShadow(o, () => o.inverse ? arrow(o.x2, o.y2, o.x1, o.y1, lw) : arrow(o.x1, o.y1, o.x2, o.y2, lw)); break;
      case "pencil": withShadow(o, () => { ctx.beginPath(); smooth(o.pts ?? []); ctx.stroke(); }); break;
      case "highlighter":
        ctx.save();
        ctx.globalCompositeOperation = "multiply";
        ctx.globalAlpha = 0.4; ctx.lineWidth = lw * 4; ctx.lineCap = "square";
        ctx.beginPath(); smooth(o.pts ?? []); ctx.stroke();
        ctx.restore();
        break;
      case "text": drawText(o); break;
      case "counter": {
        const rad = counterR(o);
        withShadow(o, () => { ctx.beginPath(); ctx.arc(o.x1, o.y1, rad, 0, Math.PI * 2); ctx.fill(); });
        ctx.fillStyle = contrast(o.color);
        ctx.font = `700 ${rad * 1.1}px "Segoe UI Variable Display","Segoe UI",sans-serif`;
        ctx.textAlign = "center"; ctx.textBaseline = "middle";
        ctx.fillText(String(o.n), o.x1, o.y1 + rad * 0.05);
        ctx.textAlign = "start";
        break;
      }
      default: break;
    }
  }

  function arrow(ax: number, ay: number, bx: number, by: number, w: number) {
    const ang = Math.atan2(by - ay, bx - ax);
    const len = Math.hypot(bx - ax, by - ay);
    const head = Math.min(Math.max(14 * dpr(), w * 4), len * 0.6);
    const hw = head * 0.9;
    ctx.beginPath();
    ctx.moveTo(ax, ay);
    ctx.lineTo(bx - Math.cos(ang) * head * 0.85, by - Math.sin(ang) * head * 0.85);
    ctx.stroke();
    const backX = bx - Math.cos(ang) * head, backY = by - Math.sin(ang) * head;
    const px = -Math.sin(ang) * hw / 2, py = Math.cos(ang) * hw / 2;
    ctx.beginPath();
    ctx.moveTo(bx, by); ctx.lineTo(backX + px, backY + py); ctx.lineTo(backX - px, backY - py);
    ctx.closePath(); ctx.fill();
  }

  function smooth(pts: [number, number][]) {
    if (!pts.length) return;
    ctx.moveTo(pts[0][0], pts[0][1]);
    if (pts.length < 3) { for (const p of pts.slice(1)) ctx.lineTo(p[0], p[1]); ctx.lineTo(pts[0][0] + 0.1, pts[0][1]); return; }
    for (let i = 1; i < pts.length - 1; i++) {
      const mx = (pts[i][0] + pts[i + 1][0]) / 2, my = (pts[i][1] + pts[i + 1][1]) / 2;
      ctx.quadraticCurveTo(pts[i][0], pts[i][1], mx, my);
    }
    const last = pts[pts.length - 1];
    ctx.lineTo(last[0], last[1]);
  }

  const font = (o: Obj) => `600 ${(o.size ?? 28) * dpr()}px "Segoe UI Variable Display","Segoe UI",sans-serif`;
  function textBox(o: Obj) {
    ctx.font = font(o);
    const lines = (o.text ?? "").split("\n");
    const lh = (o.size ?? 28) * dpr() * 1.25;
    const w = Math.max(...lines.map((l) => ctx.measureText(l).width), 4);
    return { lines, lh, w, h: lh * lines.length };
  }
  function drawText(o: Obj) {
    if (!o.text) return;
    const b = textBox(o);
    ctx.font = font(o);
    ctx.textBaseline = "top";
    if (o.tstyle === "box") {
      const p = 10 * dpr();
      withShadow(o, () => { ctx.fillStyle = o.color; ctx.beginPath(); ctx.roundRect(o.x1 - p, o.y1 - p, b.w + p * 2, b.h + p * 2, 8 * dpr()); ctx.fill(); });
      ctx.fillStyle = contrast(o.color);
      b.lines.forEach((l, i) => ctx.fillText(l, o.x1, o.y1 + i * b.lh));
    } else if (o.tstyle === "outline") {
      withShadow(o, () => {
        ctx.lineWidth = Math.max(3, (o.size ?? 28) / 7) * dpr(); ctx.strokeStyle = o.color; ctx.lineJoin = "round";
        b.lines.forEach((l, i) => ctx.strokeText(l, o.x1, o.y1 + i * b.lh));
      });
      ctx.fillStyle = "#fff";
      b.lines.forEach((l, i) => ctx.fillText(l, o.x1, o.y1 + i * b.lh));
    } else {
      withShadow(o, () => { ctx.fillStyle = o.color; b.lines.forEach((l, i) => ctx.fillText(l, o.x1, o.y1 + i * b.lh)); });
    }
  }

  const counterR = (o: Obj) => Math.max(14, (o.size ?? 28) * 0.62) * dpr();

  function drawRedact(o: Obj) {
    const r = norm(o);
    if (r.w < 2 || r.h < 2) return;
    if (o.redact === "black") { ctx.fillStyle = "#000"; ctx.fillRect(r.x, r.y, r.w, r.h); return; }
    ctx.save();
    ctx.beginPath(); ctx.rect(r.x, r.y, r.w, r.h); ctx.clip();
    if (o.redact === "blur") {
      ctx.filter = `blur(${Math.max(8, Math.min(r.w, r.h) / 10)}px)`;
      ctx.drawImage(base, r.x - 20, r.y - 20, r.w + 40, r.h + 40, r.x - 20, r.y - 20, r.w + 40, r.h + 40);
      ctx.filter = "none";
    } else {
      const block = Math.max(8, Math.min(r.w, r.h) / 8);
      const sw = Math.max(1, Math.round(r.w / block)), sh = Math.max(1, Math.round(r.h / block));
      const tmp = document.createElement("canvas");
      tmp.width = sw; tmp.height = sh;
      tmp.getContext("2d")!.drawImage(base, r.x, r.y, r.w, r.h, 0, 0, sw, sh);
      ctx.imageSmoothingEnabled = false;
      ctx.drawImage(tmp, 0, 0, sw, sh, r.x, r.y, r.w, r.h);
      ctx.imageSmoothingEnabled = true;
    }
    ctx.restore();
  }

  function handles(o: Obj): [number, number][] {
    if (isLine(o.kind)) return [[o.x1, o.y1], [o.x2, o.y2]];
    if (isPath(o.kind) || o.kind === "text" || o.kind === "counter") return [];
    const r = norm(o);
    return [[r.x, r.y], [r.x + r.w, r.y], [r.x + r.w, r.y + r.h], [r.x, r.y + r.h]];
  }

  function bounds(o: Obj) {
    if (isPath(o.kind)) {
      const xs = (o.pts ?? []).map((p) => p[0]), ys = (o.pts ?? []).map((p) => p[1]);
      const m = o.width * dpr() * (o.kind === "highlighter" ? 2 : 0.5);
      return { x: Math.min(...xs) - m, y: Math.min(...ys) - m, w: Math.max(...xs) - Math.min(...xs) + m * 2, h: Math.max(...ys) - Math.min(...ys) + m * 2 };
    }
    if (o.kind === "text") { const b = textBox(o); return { x: o.x1, y: o.y1, w: b.w, h: b.h }; }
    if (o.kind === "counter") { const r = counterR(o); return { x: o.x1 - r, y: o.y1 - r, w: r * 2, h: r * 2 }; }
    return norm(o);
  }

  function drawSelection(o: Obj) {
    ctx.save();
    ctx.strokeStyle = "#4f5bf5"; ctx.lineWidth = 1.5 * dpr();
    if (!isLine(o.kind)) {
      ctx.setLineDash([5 * dpr(), 4 * dpr()]);
      const b = bounds(o), m = 4 * dpr();
      ctx.strokeRect(b.x - m, b.y - m, b.w + m * 2, b.h + m * 2);
      ctx.setLineDash([]);
    }
    for (const [x, y] of handles(o)) {
      ctx.beginPath(); ctx.arc(x, y, 5 * dpr(), 0, Math.PI * 2);
      ctx.fillStyle = "#fff"; ctx.fill(); ctx.stroke();
    }
    ctx.restore();
  }

  function drawCrop() {
    const W = base.width, H = base.height;
    if (!crop) { ctx.save(); ctx.setLineDash([6 * dpr(), 4 * dpr()]); ctx.strokeStyle = "#4f5bf5"; ctx.lineWidth = 1.5 * dpr(); ctx.strokeRect(0, 0, W, H); ctx.restore(); return; }
    ctx.save();
    ctx.beginPath(); ctx.rect(0, 0, W, H); ctx.rect(crop.x, crop.y, crop.w, crop.h);
    ctx.fillStyle = "rgba(0,0,0,.5)"; ctx.fill("evenodd");
    ctx.strokeStyle = "#fff"; ctx.lineWidth = 1.5 * dpr(); ctx.strokeRect(crop.x, crop.y, crop.w, crop.h);
    ctx.strokeStyle = "rgba(255,255,255,.4)"; ctx.lineWidth = 1;
    for (const f of [1 / 3, 2 / 3]) {
      ctx.beginPath();
      ctx.moveTo(crop.x + crop.w * f, crop.y); ctx.lineTo(crop.x + crop.w * f, crop.y + crop.h);
      ctx.moveTo(crop.x, crop.y + crop.h * f); ctx.lineTo(crop.x + crop.w, crop.y + crop.h * f);
      ctx.stroke();
    }
    ctx.restore();
  }

  function contrast(hex: string) {
    const n = parseInt(hex.slice(1), 16);
    const l = 0.299 * ((n >> 16) & 255) + 0.587 * ((n >> 8) & 255) + 0.114 * (n & 255);
    return l > 150 ? "#000" : "#fff";
  }

  // ---------------- interação ----------------
  type Drag =
    | { t: "create"; id: number }
    | { t: "move"; id: number; lx: number; ly: number; moved: boolean }
    | { t: "handle"; id: number; i: number; moved: boolean }
    | { t: "crop"; sx: number; sy: number };
  let drag: Drag | null = null;

  function pt(e: MouseEvent): [number, number] {
    const r = cv.getBoundingClientRect();
    return [(e.clientX - r.left) * (cv.width / r.width) - pad(), (e.clientY - r.top) * (cv.height / r.height) - pad()];
  }

  function hit(x: number, y: number): Obj | null {
    const tol = 6 * dpr();
    for (let i = objs.length - 1; i >= 0; i--) {
      const o = objs[i];
      if (isLine(o.kind)) {
        const d = distSeg(x, y, o.x1, o.y1, o.x2, o.y2);
        if (d <= Math.max(tol, o.width * dpr())) return o;
      } else if (isPath(o.kind)) {
        const p = o.pts ?? [];
        for (let j = 1; j < p.length; j++) if (distSeg(x, y, p[j - 1][0], p[j - 1][1], p[j][0], p[j][1]) <= Math.max(tol, o.width * dpr() * (o.kind === "highlighter" ? 2 : 1))) return o;
      } else if (o.kind === "rect" || o.kind === "ellipse") {
        const b = norm(o), m = Math.max(tol, o.width * dpr());
        const inOuter = x >= b.x - m && y >= b.y - m && x <= b.x + b.w + m && y <= b.y + b.h + m;
        const inInner = x > b.x + m && y > b.y + m && x < b.x + b.w - m && y < b.y + b.h - m;
        if (inOuter && !inInner) return o;
      } else {
        const b = bounds(o);
        if (x >= b.x && y >= b.y && x <= b.x + b.w && y <= b.y + b.h) return o;
      }
    }
    return null;
  }
  function distSeg(px: number, py: number, ax: number, ay: number, bx: number, by: number) {
    const dx = bx - ax, dy = by - ay, l = dx * dx + dy * dy;
    const t = l ? Math.max(0, Math.min(1, ((px - ax) * dx + (py - ay) * dy) / l)) : 0;
    return Math.hypot(px - (ax + t * dx), py - (ay + t * dy));
  }

  cv.addEventListener("mousedown", (e) => {
    if (e.button !== 0) return;
    commitText();
    const [x, y] = pt(e);
    const s = sel();
    if (s) {
      const i = handles(s).findIndex(([hx, hy]) => Math.hypot(hx - x, hy - y) <= 8 * dpr());
      if (i >= 0) { drag = { t: "handle", id: s.id, i, moved: false }; return; }
    }
    if (e.detail === 2) { const o = hit(x, y); if (o?.kind === "text") return editText(o); }
    if (tool === "select" || tool === "background") {
      const o = hit(x, y);
      selected = o?.id ?? null;
      if (o) drag = { t: "move", id: o.id, lx: x, ly: y, moved: false };
      refreshBars(); render(); return;
    }
    if (tool === "crop") { drag = { t: "crop", sx: x, sy: y }; crop = { x, y, w: 0, h: 0 }; render(); return; }
    const existing = hit(x, y);
    if (existing && existing.kind === tool) { selected = existing.id; drag = { t: "move", id: existing.id, lx: x, ly: y, moved: false }; refreshBars(); render(); return; }
    snapshot();
    const o: Obj = { id: seq++, kind: tool as Kind, x1: x, y1: y, x2: x, y2: y, color, width, shadow };
    if (tool === "text") { o.size = fontSize; o.tstyle = tstyle; o.text = ""; objs.push(o); selected = o.id; editText(o); return; }
    if (tool === "counter") { o.size = fontSize; o.n = Math.max(0, ...objs.filter((q) => q.kind === "counter").map((q) => q.n ?? 0)) + 1; objs.push(o); selected = o.id; drag = { t: "move", id: o.id, lx: x, ly: y, moved: true }; render(); return; }
    if (tool === "redact") o.redact = redact;
    if (tool === "arrow") o.inverse = inverse;
    if (isPath(o.kind)) o.pts = [[x, y]];
    objs.push(o); selected = o.id;
    drag = { t: "create", id: o.id };
    render();
  });

  addEventListener("mousemove", (e) => {
    if (!drag) return;
    let [x, y] = pt(e);
    const o = "id" in drag ? objs.find((q) => q.id === (drag as { id: number }).id) : null;
    if (drag.t === "create" && o) {
      if (isPath(o.kind)) o.pts!.push([x, y]);
      else {
        if (e.shiftKey) {
          const dx = x - o.x1, dy = y - o.y1;
          if (isLine(o.kind)) { const a = Math.round(Math.atan2(dy, dx) / (Math.PI / 4)) * (Math.PI / 4), l = Math.hypot(dx, dy); x = o.x1 + Math.cos(a) * l; y = o.y1 + Math.sin(a) * l; }
          else { const m = Math.max(Math.abs(dx), Math.abs(dy)); x = o.x1 + Math.sign(dx) * m; y = o.y1 + Math.sign(dy) * m; }
        }
        o.x2 = x; o.y2 = y;
      }
    } else if (drag.t === "move" && o) {
      if (!drag.moved) { snapshot(); drag.moved = true; }
      const dx = x - drag.lx, dy = y - drag.ly;
      o.x1 += dx; o.y1 += dy; o.x2 += dx; o.y2 += dy;
      if (o.pts) o.pts = o.pts.map(([px, py]) => [px + dx, py + dy]);
      drag.lx = x; drag.ly = y;
    } else if (drag.t === "handle" && o) {
      if (!drag.moved) { snapshot(); drag.moved = true; }
      if (isLine(o.kind)) { if (drag.i === 0) { o.x1 = x; o.y1 = y; } else { o.x2 = x; o.y2 = y; } }
      else {
        const r = norm(o);
        const c: [number, number][] = [[r.x, r.y], [r.x + r.w, r.y], [r.x + r.w, r.y + r.h], [r.x, r.y + r.h]];
        const opp = c[(drag.i + 2) % 4];
        o.x1 = opp[0]; o.y1 = opp[1]; o.x2 = x; o.y2 = y;
        drag.i = [[0, 1], [3, 2]][o.y2 < o.y1 ? 0 : 1][o.x2 < o.x1 ? 0 : 1];
      }
    } else if (drag.t === "crop") {
      const x1 = Math.max(0, Math.min(drag.sx, x)), y1 = Math.max(0, Math.min(drag.sy, y));
      const x2 = Math.min(base.width, Math.max(drag.sx, x)), y2 = Math.min(base.height, Math.max(drag.sy, y));
      crop = { x: x1, y: y1, w: x2 - x1, h: y2 - y1 };
      refreshProps();
    }
    render();
  });

  addEventListener("mouseup", () => {
    if (drag?.t === "create") {
      const o = objs.find((q) => q.id === (drag as { id: number }).id);
      if (o) {
        const small = isPath(o.kind) ? (o.pts?.length ?? 0) < 2 : Math.hypot(o.x2 - o.x1, o.y2 - o.y1) < 3;
        if (small) { objs = objs.filter((q) => q !== o); selected = null; undo.pop(); }
      }
    }
    drag = null;
    refreshBars();
    render();
  });

  // ---------------- texto ----------------
  let editor: HTMLTextAreaElement | null = null;
  let editing: Obj | null = null;
  function editText(o: Obj) {
    editing = o;
    selected = o.id;
    const r = cv.getBoundingClientRect();
    const k = r.width / cv.width;
    const ta = h("textarea.textedit", { value: o.text ?? "", placeholder: "Texto" });
    Object.assign(ta.style, {
      left: `${r.left + (o.x1 + pad()) * k}px`, top: `${r.top + (o.y1 + pad()) * k}px`,
      font: `600 ${(o.size ?? 28) * dpr() * k}px "Segoe UI Variable Display","Segoe UI",sans-serif`,
      color: o.tstyle === "box" ? contrast(o.color) : o.color,
      background: o.tstyle === "box" ? o.color : "rgba(255,255,255,.85)",
    });
    const grow = () => { ta.style.height = "auto"; ta.style.height = `${ta.scrollHeight}px`; ta.style.width = `${Math.max(160, ta.scrollWidth + 20)}px`; };
    ta.addEventListener("input", grow);
    ta.addEventListener("keydown", (e) => {
      e.stopPropagation();
      if ((e.key === "Enter" && !e.shiftKey) || e.key === "Escape") { e.preventDefault(); commitText(); }
    });
    ta.addEventListener("blur", () => commitText());
    o.text = "";
    document.body.append(ta);
    editor = ta;
    requestAnimationFrame(() => { grow(); ta.focus(); });
    render();
  }
  function commitText() {
    if (!editor || !editing) return;
    const text = editor.value;
    const o = editing;
    editor.remove(); editor = null; editing = null;
    if (!text.trim()) { objs = objs.filter((q) => q !== o); selected = null; }
    else { o.text = text; dirty = true; }
    refreshBars(); render();
  }

  // ---------------- crop ----------------
  function applyCrop() {
    if (!crop || crop.w < 4 || crop.h < 4) return;
    snapshot();
    const c = document.createElement("canvas");
    c.width = Math.round(crop.w); c.height = Math.round(crop.h);
    c.getContext("2d")!.drawImage(base, crop.x, crop.y, crop.w, crop.h, 0, 0, c.width, c.height);
    const dx = crop.x, dy = crop.y;
    for (const o of objs) { o.x1 -= dx; o.x2 -= dx; o.y1 -= dy; o.y2 -= dy; if (o.pts) o.pts = o.pts.map(([x, y]) => [x - dx, y - dy]); }
    base = c; crop = null; tool = "select";
    refreshBars(); render(); fit();
  }

  // ---------------- zoom ----------------
  function applyZoom() {
    cv.style.width = `${(cv.width / devicePixelRatio) * zoom}px`;
    cv.style.height = `${(cv.height / devicePixelRatio) * zoom}px`;
    zoomLabel.textContent = `${Math.round(zoom * 100)}%`;
    sizeLabel.textContent = `${base.width} × ${base.height}`;
  }
  function setZoom(z: number) { zoom = Math.min(8, Math.max(0.1, z)); applyZoom(); }
  function fit() {
    const r = stage.getBoundingClientRect();
    const z = Math.min((r.width - 80) / (cv.width / devicePixelRatio), (r.height - 80) / (cv.height / devicePixelRatio), 1);
    setZoom(z);
  }
  function fitIfOverflow() {
    const r = stage.getBoundingClientRect();
    if (cv.getBoundingClientRect().width > r.width - 40 || cv.getBoundingClientRect().height > r.height - 40) fit();
  }
  function zoomMenu(anchor: HTMLElement) {
    const close = popover(anchor, h("div.menu", {},
      h("button", { onclick: () => { fit(); close(); } }, "Ajustar à janela"),
      ...[50, 100, 200].map((p) => h("button", { onclick: () => { setZoom(p / 100); close(); } }, `${p}%`)),
    ));
  }
  stage.addEventListener("wheel", (e) => { if (e.ctrlKey) { e.preventDefault(); setZoom(zoom * (e.deltaY < 0 ? 1.1 : 1 / 1.1)); } }, { passive: false });

  // ---------------- toolbar ----------------
  function selectTool(t: Tool) {
    commitText();
    if (t === "background") bg.on = tool === "background" ? !bg.on : true;
    tool = t;
    if (t !== "crop") crop = null;
    refreshBars(); render();
  }

  function refreshTools() {
    toolbar.replaceChildren(...GROUPS.flatMap((g, gi) => [
      gi > 0 ? h("span.sep") : null,
      ...g.map((tid) => {
        const t = TOOLS.find((x) => x.id === tid)!;
        const active = tid === "background" ? tool === "background" || bg.on : tool === tid;
        return h("button", { className: `icon-btn ${active ? "active" : ""}`, title: `${t.title}  ${t.key}`, onclick: () => selectTool(tid) }, icon(t.icon, 17));
      }),
    ]).filter(Boolean) as Node[]);
    undoBtn.disabled = !undo.length;
    redoBtn.disabled = !redo.length;
  }

  const effKind = (): Tool => {
    const s = sel();
    return tool === "select" && s ? s.kind : tool;
  };

  function applyToSel(fn: (o: Obj) => void) {
    const s = sel();
    if (s) { snapshot(); fn(s); render(); }
  }

  function refreshProps() {
    const t = TOOLS.find((x) => x.id === tool)!;
    const k = effKind();
    const parts: (Node | null)[] = [h("span.tname", {}, icon(t.icon, 14), t.title)];
    if (tool === "background") {
      parts.push(
        h("label.switch", {}, h("input", { type: "checkbox", checked: bg.on, onchange: (e: Event) => { bg.on = (e.target as HTMLInputElement).checked; refreshBars(); render(); } }), h("span")),
        h("div.swatches", {}, ...GRADIENTS.map(([a, b], i) => h("button", {
          className: `sw ${!bg.solid && bg.grad === i ? "on" : ""}`, style: { background: `linear-gradient(135deg,${a},${b})` },
          onclick: () => { bg.on = true; bg.solid = null; bg.grad = i; refreshBars(); render(); },
        })),
        h("input", { type: "color", className: "sw color", value: bg.solid ?? "#ffffff", title: "Cor sólida", oninput: (e: Event) => { bg.on = true; bg.solid = (e.target as HTMLInputElement).value; render(); } })),
        h("label.sl", {}, "Margem", h("input", { type: "range", min: 0, max: 200, value: bg.padding, oninput: (e: Event) => { bg.padding = Number((e.target as HTMLInputElement).value); render(); } })),
        h("label.sl", {}, "Cantos", h("input", { type: "range", min: 0, max: 40, value: bg.radius, oninput: (e: Event) => { bg.radius = Number((e.target as HTMLInputElement).value); render(); } })),
        h("button", { className: `pill ${bg.shadow ? "on" : ""}`, onclick: () => { bg.shadow = !bg.shadow; refreshBars(); render(); } }, icon("shadow", 14), "Sombra"),
      );
    } else if (tool === "crop") {
      parts.push(h("span.muted", {}, crop && crop.w > 1 ? `${Math.round(crop.w)} × ${Math.round(crop.h)} px` : "Arraste sobre a imagem para definir o corte"));
      if (crop && crop.w > 1) parts.push(
        h("button.btn.small", { onclick: () => { crop = null; refreshBars(); render(); } }, "Cancelar"),
        h("button.btn.small.primary", { onclick: applyCrop }, "Aplicar corte"),
      );
    } else if (tool === "select" && !sel()) {
      parts.push(h("span.muted", {}, "Clique num objeto para editar · arraste para mover"));
    } else {
      if (k !== "redact" && k !== "spotlight") parts.push(colorWell());
      if (!["text", "counter", "redact", "spotlight", "filled"].includes(k)) parts.push(widthPicker());
      if (k === "text" || k === "counter") parts.push(fontStepper());
      if (k === "text") parts.push(seg([["plain", "Simples"], ["outline", "Contorno"], ["box", "Caixa"]], tstyle, (v) => { tstyle = v as TextStyle; applyToSel((o) => (o.tstyle = tstyle)); }));
      if (k === "redact") parts.push(seg([["pixel", "Pixelizar"], ["blur", "Desfocar"], ["black", "Tarja preta"]], redact, (v) => { redact = v as Redact; applyToSel((o) => (o.redact = redact)); }));
      if (k === "arrow") parts.push(h("button", { className: `pill ${inverse ? "on" : ""}`, onclick: () => { inverse = !inverse; applyToSel((o) => (o.inverse = inverse)); refreshProps(); } }, icon("swap", 14), "Inverter"));
      if (!["redact", "spotlight", "highlighter"].includes(k)) parts.push(h("button", {
        className: `pill ${shadow ? "on" : ""}`,
        onclick: () => { shadow = !shadow; localStorage.setItem("cs.shadow", shadow ? "1" : "0"); applyToSel((o) => (o.shadow = shadow)); refreshProps(); },
      }, icon("shadow", 14), "Sombra"));
      if (k === "spotlight") parts.push(h("span.muted", {}, "Arraste para destacar uma área; o resto escurece"));
    }
    parts.push(h("div.spacer"));
    if (selected !== null) parts.push(
      iconButton("duplicate", "Duplicar (Ctrl+D)", duplicate),
      iconButton("trash", "Apagar (Delete)", del),
    );
    props.replaceChildren(...(parts.filter(Boolean) as Node[]));
  }

  function seg(opts: [string, string][], value: string, put: (v: string) => void) {
    const el = h("div.seg");
    for (const [v, l] of opts) el.append(h("button", { className: v === value ? "on" : "", onclick: () => { put(v); refreshProps(); } }, l));
    return el;
  }

  function colorWell() {
    const b = h("button.well", { title: "Cor" }, h("span.dot", { style: { background: color } }), h("span.chev", {}, "▾"));
    b.onclick = () => {
      const close = popover(b, h("div", {},
        h("div.palette", {}, ...COLORS.map((c) => h("button", {
          className: `pc ${c === color ? "on" : ""}`, style: { background: c },
          onclick: () => { setColor(c); close(); },
        }))),
        h("label.custom", {}, "Personalizada", h("input", { type: "color", value: color, oninput: (e: Event) => setColor((e.target as HTMLInputElement).value) })),
      ));
    };
    return b;
  }
  function setColor(c: string) { color = c; localStorage.setItem("cs.color", c); applyToSel((o) => (o.color = c)); refreshProps(); }

  function widthPicker() {
    const b = h("button.well", { title: "Espessura" }, h("span.line", { style: { height: `${Math.max(1.5, Math.min(width, 10))}px` } }), h("span.muted", {}, String(width)), h("span.chev", {}, "▾"));
    b.onclick = () => {
      const close = popover(b, h("div.widths", {}, ...WIDTHS.map((w) => h("button", {
        className: w === width ? "on" : "",
        onclick: () => { width = w; localStorage.setItem("cs.width", String(w)); applyToSel((o) => (o.width = w)); refreshProps(); close(); },
      }, h("span.line", { style: { height: `${w}px` } }), h("span.muted", {}, `${w} pt`)))));
    };
    return b;
  }

  function fontStepper() {
    const step = (d: number) => { fontSize = Math.min(120, Math.max(10, fontSize + d)); applyToSel((o) => (o.size = fontSize)); refreshProps(); };
    return h("div.stepper", {}, h("button", { onclick: () => step(-2) }, icon("minus", 12)), h("span", {}, String(fontSize)), h("button", { onclick: () => step(2) }, icon("plus", 12)));
  }

  function refreshBars() { refreshTools(); refreshProps(); }

  function del() { if (selected === null) return; snapshot(); objs = objs.filter((o) => o.id !== selected); selected = null; refreshBars(); render(); }
  function duplicate() {
    const s = sel(); if (!s) return;
    snapshot();
    const c = structuredClone(s); c.id = seq++;
    const d = 16 * dpr(); c.x1 += d; c.x2 += d; c.y1 += d; c.y2 += d;
    if (c.pts) c.pts = c.pts.map(([x, y]) => [x + d, y + d]);
    if (c.kind === "counter") c.n = Math.max(0, ...objs.filter((q) => q.kind === "counter").map((q) => q.n ?? 0)) + 1;
    objs.push(c); selected = c.id; refreshBars(); render();
  }

  // ---------------- saída ----------------
  function dataURL() { commitText(); render(false); const d = cv.toDataURL("image/png"); render(); return d; }
  async function exportTo(mode: "copy" | "save") {
    const path = await invoke<string | null>("editor_save", { id, data: dataURL(), mode });
    if (mode === "save") dirty = false;
    toast(mode === "copy" ? "Imagem copiada" : `Salvo em ${path?.split(/[\\/]/).slice(-2, -1)[0] ?? "pasta de exportação"}`);
  }
  /** Ctrl+C / Ctrl+S: copia ou salva com as edições e fecha o editor (configurável). */
  async function exportAndClose(mode: "copy" | "save") {
    const data = dataURL();
    if (mode === "copy") {
      // atualiza o histórico com a versão editada, para o Acesso Rápido/Histórico baterem
      if (dirty) await invoke("editor_save", { id, data, mode: "replace" });
      await invoke("editor_save", { id, data, mode: "copy" });
    } else {
      await invoke("editor_save", { id, data, mode: "save" });
    }
    dirty = false;
    const s = await invoke<Settings>("get_settings");
    if (s.editor_close_after_export) await win.close();
    else toast(mode === "copy" ? "Imagem copiada" : "Imagem salva");
  }
  async function saveAs() {
    const target = await saveDialog({ defaultPath: "CodeShot.png", filters: [{ name: "PNG", extensions: ["png"] }, { name: "JPEG", extensions: ["jpg"] }] });
    if (!target) return;
    await invoke("editor_save", { id, data: dataURL(), mode: "path", target });
    dirty = false;
    toast("Imagem salva");
  }
  async function dragOut(e: MouseEvent) {
    e.preventDefault();
    const path = await invoke<string>("editor_save", { id, data: dataURL(), mode: "temp" });
    startDrag({ item: [path], icon: path }).catch(() => undefined);
  }
  function toast(text: string) {
    const t = h("div.etoast", {}, text);
    document.body.append(t);
    setTimeout(() => t.remove(), 1800);
  }

  // ---------------- teclado ----------------
  addEventListener("keydown", (e) => {
    if (editor) return;
    const k = e.key.toLowerCase();
    if (e.ctrlKey) {
      if (k === "z" && !e.shiftKey) { e.preventDefault(); doUndo(); }
      else if (k === "y" || (k === "z" && e.shiftKey)) { e.preventDefault(); doRedo(); }
      else if (k === "c") { if (getSelection()?.toString()) return; e.preventDefault(); exportAndClose("copy"); }
      else if (k === "s") { e.preventDefault(); e.shiftKey ? saveAs() : exportAndClose("save"); }
      else if (k === "d") { e.preventDefault(); duplicate(); }
      else if (k === "=" || k === "+") { e.preventDefault(); setZoom(zoom * 1.25); }
      else if (k === "-") { e.preventDefault(); setZoom(zoom / 1.25); }
      else if (k === "0") { e.preventDefault(); setZoom(1); }
      return;
    }
    if (e.key === "Delete" || e.key === "Backspace") { del(); return; }
    if (e.key === "Escape") { if (crop) crop = null; else selected = null; refreshBars(); render(); return; }
    if (e.key === "Enter" && tool === "crop") { applyCrop(); return; }
    if (e.key.startsWith("Arrow") && selected !== null) {
      e.preventDefault();
      const d = (e.shiftKey ? 10 : 1) * dpr();
      const [dx, dy] = { ArrowLeft: [-d, 0], ArrowRight: [d, 0], ArrowUp: [0, -d], ArrowDown: [0, d] }[e.key] as [number, number];
      applyToSel((o) => { o.x1 += dx; o.x2 += dx; o.y1 += dy; o.y2 += dy; if (o.pts) o.pts = o.pts.map(([x, y]) => [x + dx, y + dy]); });
      return;
    }
    const t = TOOLS.find((x) => x.key.toLowerCase() === k);
    if (t && !e.altKey) selectTool(t.id);
  });

  win.onCloseRequested(async (ev) => {
    if (dirty && !confirm("Fechar sem salvar as alterações?")) ev.preventDefault();
  });

  refreshBars();
  render();
  requestAnimationFrame(fit);
}

const CSS = `
.ed { display: flex; flex-direction: column; height: 100%; }
.top { display: flex; align-items: center; height: 48px; padding: 0 10px; background: var(--bar); border-bottom: 1px solid var(--line); }
.top .spacer { flex: 1; display: flex; justify-content: flex-end; gap: 2px; }
.tools { display: flex; align-items: center; gap: 1px; }
.tools .icon-btn { width: 34px; height: 32px; }
.props { display: flex; align-items: center; gap: 12px; height: 42px; padding: 0 14px; background: var(--bar); border-bottom: 1px solid var(--line); }
.tname { display: inline-flex; align-items: center; gap: 6px; color: var(--muted); font-weight: 600; font-size: 12px; min-width: 120px; }
.stage { flex: 1; overflow: auto; background: var(--canvas); display: grid; place-items: center; padding: 40px; }
.paper { box-shadow: 0 4px 24px rgba(0,0,0,.28); background:
  conic-gradient(#e9e9ee 25%, #f7f7f9 0 50%, #e9e9ee 0 75%, #f7f7f9 0) 0 0 / 16px 16px; line-height: 0; }
.cv { display: block; cursor: crosshair; }
.bottom { display: flex; align-items: center; gap: 8px; height: 50px; padding: 0 12px; background: var(--bar); border-top: 1px solid var(--line); }
.bottom .spacer { flex: 1; }
.zoom { display: flex; align-items: center; background: var(--hover); border-radius: 99px; }
.zoom .icon-btn { width: 28px; height: 28px; border-radius: 99px; }
.zl { border: 0; background: transparent; font: 600 11.5px var(--font); width: 48px; cursor: pointer; }
.dim { font-size: 11.5px; color: var(--muted); }
.dragme { display: flex; align-items: center; gap: 6px; height: 32px; padding: 0 18px; border-radius: 99px; cursor: grab;
  color: var(--accent); font-weight: 600; background: var(--accent-soft); border: 1px dashed color-mix(in srgb, var(--accent) 60%, transparent); }
.dragme:hover { background: color-mix(in srgb, var(--accent) 24%, transparent); }
.well { display: inline-flex; align-items: center; gap: 6px; height: 26px; padding: 0 9px; border: 0; border-radius: 99px; background: var(--hover); cursor: pointer; }
.well .dot { width: 16px; height: 16px; border-radius: 50%; box-shadow: inset 0 0 0 1px rgba(0,0,0,.2); }
.well .line, .widths .line { display: inline-block; width: 22px; border-radius: 99px; background: var(--text); }
.widths .line { width: 70px; }
.chev { font-size: 9px; color: var(--muted); }
.palette { display: grid; grid-template-columns: repeat(6, 26px); gap: 8px; }
.pc { width: 26px; height: 26px; border-radius: 50%; border: 0; cursor: pointer; box-shadow: inset 0 0 0 1px rgba(0,0,0,.2); }
.pc.on { outline: 2.5px solid var(--accent); outline-offset: 2px; }
.custom { display: flex; align-items: center; justify-content: space-between; margin-top: 12px; padding-top: 10px; border-top: 1px solid var(--line); font-size: 12px; }
.custom input { width: 36px; height: 24px; border: 0; background: none; }
.widths { display: flex; flex-direction: column; gap: 2px; }
.widths button { display: flex; align-items: center; justify-content: space-between; gap: 18px; width: 150px; height: 30px; padding: 0 10px; border: 0; border-radius: 6px; background: transparent; cursor: pointer; }
.widths button:hover { background: var(--hover); } .widths button.on { background: var(--accent-soft); }
.stepper { display: flex; align-items: center; background: var(--hover); border-radius: 99px; height: 26px; }
.stepper button { width: 26px; height: 26px; border: 0; background: transparent; cursor: pointer; display: grid; place-items: center; }
.stepper span { width: 28px; text-align: center; font-weight: 600; font-size: 12px; }
.swatches { display: flex; gap: 5px; align-items: center; }
.sw { width: 22px; height: 22px; border-radius: 6px; border: 0; cursor: pointer; box-shadow: inset 0 0 0 1px rgba(0,0,0,.15); padding: 0; }
.sw.on { outline: 2px solid var(--accent); outline-offset: 2px; }
.sw.color { background: none; }
.sl { display: flex; align-items: center; gap: 6px; font-size: 11.5px; color: var(--muted); }
.sl input { width: 90px; }
.menu { display: flex; flex-direction: column; min-width: 170px; }
.menu button { display: flex; align-items: center; gap: 8px; height: 30px; padding: 0 10px; border: 0; border-radius: 6px; background: transparent; cursor: pointer; text-align: left; }
.menu button:hover { background: var(--hover); }
.popover:has(.menu) { padding: 6px; }
.textedit { position: fixed; z-index: 20; border: 1.5px solid var(--accent); border-radius: 4px; padding: 0 4px; resize: none; overflow: hidden; outline: none; min-width: 160px; line-height: 1.25; }
.etoast { position: fixed; left: 50%; bottom: 66px; transform: translateX(-50%); padding: 8px 16px; border-radius: 99px; background: rgba(20,20,24,.9); color: #fff; font-weight: 600; z-index: 60; }
`;
