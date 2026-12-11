import { getCurrentWindow } from "@tauri-apps/api/window";
import { ask, save as saveDialog } from "@tauri-apps/plugin-dialog";
import { startDrag } from "@crabnebula/tauri-plugin-drag";
import { h, icon, iconButton, invoke, params, popover, type Settings } from "../lib";
import "@fontsource/poppins/400.css";
import "@fontsource/poppins/400-italic.css";
import "@fontsource/poppins/700.css";
import "@fontsource/poppins/700-italic.css";

// ---------------- modelo ----------------
type Kind = "rect" | "filled" | "ellipse" | "line" | "arrow" | "pencil" | "highlighter" | "text" | "counter" | "redact" | "spotlight";
type Tool = "select" | "crop" | Kind | "background";
type Redact = "pixel" | "blur" | "black";
type TextStyle = "plain" | "outline" | "box";
type TCase = "none" | "upper" | "lower";
type Align = "left" | "center" | "right" | "justify";
type Family = "poppins" | "sans" | "serif" | "mono";
interface TextFmt { bold: boolean; italic: boolean; underline: boolean; tcase: TCase; align: Align; family: Family }

interface Obj {
  id: number; kind: Kind;
  x1: number; y1: number; x2: number; y2: number;
  pts?: [number, number][];
  color: string; width: number; shadow: boolean;
  text?: string; size?: number; tstyle?: TextStyle; tw?: number; auto?: boolean;
  bold?: boolean; italic?: boolean; underline?: boolean; tcase?: TCase; align?: Align; family?: Family;
  /** rotação em radianos, em volta do centro da caixa */
  rot?: number;
  hidden?: boolean; n?: number; redact?: Redact; inverse?: boolean;
}

const TOOLS: { id: Tool; key: string; title: string; icon: string }[] = [
  { id: "select", key: "V", title: "Mover", icon: "select" },
  { id: "crop", key: "C", title: "Cortar", icon: "crop" },
  { id: "arrow", key: "M", title: "Seta", icon: "arrow" },
  { id: "line", key: "M", title: "Linha", icon: "line" },
  { id: "rect", key: "M", title: "Retângulo", icon: "rect" },
  { id: "filled", key: "M", title: "Retângulo preenchido", icon: "filled" },
  { id: "ellipse", key: "M", title: "Elipse", icon: "ellipse" },
  { id: "pencil", key: "L", title: "Lápis", icon: "pencil" },
  { id: "highlighter", key: "B", title: "Marca-texto", icon: "highlighter" },
  { id: "text", key: "T", title: "Texto", icon: "text" },
  { id: "counter", key: "N", title: "Números", icon: "counter" },
  { id: "redact", key: "O", title: "Ocultar (pixelizar/desfocar)", icon: "redact" },
  { id: "spotlight", key: "P", title: "Lanterna", icon: "spotlight" },
  { id: "background", key: "G", title: "Fundo", icon: "background" },
];
const FAMILIES: Record<Family, [string, string]> = {
  poppins: ["Poppins", `"Poppins","Segoe UI",sans-serif`],
  sans: ["Sistema", `"Segoe UI Variable Text","Segoe UI",sans-serif`],
  serif: ["Serifa", `Georgia,"Times New Roman",serif`],
  mono: ["Mono", `"Cascadia Mono",Consolas,monospace`],
};
const DEFAULT_FMT: TextFmt = { bold: true, italic: false, underline: false, tcase: "none", align: "left", family: "poppins" };
type Pt = [number, number];
type Box = { x: number; y: number; w: number; h: number };
/** Formas que a tecla M alterna, na ordem da barra. */
const SHAPES: Tool[] = ["arrow", "line", "rect", "filled", "ellipse"];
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
  await Promise.all(["400", "700", "italic 400", "italic 700"].map((w) => document.fonts.load(`${w} 28px "Poppins"`))).catch(() => {});
  let objs: Obj[] = [];
  let tool: Tool = "arrow";
  let color = localStorage.getItem("cs.color") ?? "#FF3B30";
  let width = Number(localStorage.getItem("cs.width") ?? 4);
  let fontSize = 28;
  let tstyle: TextStyle = "plain";
  const tfmt: TextFmt = { ...DEFAULT_FMT, ...JSON.parse(localStorage.getItem("cs.tfmt") ?? "{}") };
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
  let layersOpen = localStorage.getItem("cs.layers") !== "0";
  const layersList = h("div.llist");
  const layersPanel = h("aside.layers", { className: `layers ${layersOpen ? "open" : ""}` },
    h("div.lin", {},
      h("div.lhead", {}, h("span", {}, "Camadas"), iconButton("panelclose", "Fechar camadas", () => setLayers(false))),
      layersList,
    ),
  );
  const layersBtn = iconButton("layers", "Mostrar ou ocultar camadas", () => setLayers(!layersOpen), layersOpen ? "active" : "");

  // Topo: ferramentas na primeira linha, opções da ferramenta na segunda.
  root.append(
    h("style", {}, CSS),
    h("div.ed", {},
      // ferramentas no centro; desfazer/refazer e camadas no canto direito
      h("div.top", {}, h("div"), toolbar, h("div.tright", {}, undoBtn, redoBtn, h("span.sep.tall"), layersBtn)),
      // segunda barra: opções da ferramenta (cor, espessura, fonte…); não somem em janela estreita
      h("div.sub", {}, props),
      h("div.mid", {}, stage, layersPanel),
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
    const shown = objs.filter((o) => !o.hidden);
    for (const o of shown) if (o.kind === "redact") drawRedact(o);
    const spots = shown.filter((o) => o.kind === "spotlight");
    if (spots.length) {
      ctx.beginPath();
      ctx.rect(0, 0, base.width, base.height);
      for (const s of spots) {
        const r = norm(s);
        if (s.rot) polygon(rectCorners(s));
        else ctx.roundRect(r.x, r.y, r.w, r.h, 8 * dpr());
      }
      ctx.fillStyle = "rgba(0,0,0,.55)";
      ctx.fill("evenodd");
    }
    for (const o of shown) if (o.kind !== "redact" && o.kind !== "spotlight") withRot(o, () => drawObj(o));
    if (withSelection) {
      const s = sel();
      if (s && s !== editing && !s.hidden) drawSelection(s);
      if (tool === "crop") drawCrop();
    }
    ctx.restore();
  }

  // ---------------- geometria (rotação) ----------------
  function rotPt([x, y]: Pt, [cx, cy]: Pt, a: number): Pt {
    const c = Math.cos(a), s = Math.sin(a), dx = x - cx, dy = y - cy;
    return [cx + dx * c - dy * s, cy + dx * s + dy * c];
  }
  function centerOf(o: Obj): Pt { const b = bounds(o); return [b.x + b.w / 2, b.y + b.h / 2]; }
  /** Desenha o objeto girado em volta do centro da caixa dele. */
  function withRot(o: Obj, fn: () => void) {
    if (!o.rot || isLine(o.kind)) return fn();
    const [cx, cy] = centerOf(o);
    ctx.save(); ctx.translate(cx, cy); ctx.rotate(o.rot); ctx.translate(-cx, -cy);
    fn();
    ctx.restore();
  }
  /** Cantos do retângulo do objeto já girados (ocultar/lanterna). */
  function rectCorners(o: Obj): Pt[] {
    const r = norm(o), c: Pt = [r.x + r.w / 2, r.y + r.h / 2];
    return ([[r.x, r.y], [r.x + r.w, r.y], [r.x + r.w, r.y + r.h], [r.x, r.y + r.h]] as Pt[]).map((p) => rotPt(p, c, o.rot ?? 0));
  }
  function polygon(pts: Pt[]) { ctx.moveTo(pts[0][0], pts[0][1]); for (const p of pts.slice(1)) ctx.lineTo(p[0], p[1]); ctx.closePath(); }
  function translate(o: Obj, dx: number, dy: number) {
    o.x1 += dx; o.y1 += dy; o.x2 += dx; o.y2 += dy;
    if (o.pts) o.pts = o.pts.map(([px, py]) => [px + dx, py + dy]);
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
        // cor viva e translúcida; um único traço, então as voltas não escurecem
        ctx.save();
        ctx.globalAlpha = 0.45; ctx.lineWidth = lw * 4; ctx.lineCap = "round"; ctx.lineJoin = "round";
        ctx.beginPath(); smooth(o.pts ?? []); ctx.stroke();
        ctx.restore();
        break;
      case "text": drawText(o); break;
      case "counter": {
        const rad = counterR(o);
        withShadow(o, () => { ctx.beginPath(); ctx.arc(o.x1, o.y1, rad, 0, Math.PI * 2); ctx.fill(); });
        ctx.fillStyle = contrast(o.color);
        ctx.font = `700 ${rad * 1.1}px "Poppins","Segoe UI",sans-serif`;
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

  const fmt = (o: Obj): TextFmt => ({
    bold: o.bold ?? true, italic: o.italic ?? false, underline: o.underline ?? false,
    tcase: o.tcase ?? "none", align: o.align ?? "left", family: o.family ?? "poppins",
  });
  const fontCSS = (o: Obj, px: number) => { const f = fmt(o); return `${f.italic ? "italic " : ""}${f.bold ? 700 : 400} ${px}px ${FAMILIES[f.family][1]}`; };
  const font = (o: Obj) => fontCSS(o, (o.size ?? 28) * dpr());
  const caseText = (o: Obj) => { const t = o.text ?? "", c = fmt(o).tcase; return c === "upper" ? t.toLocaleUpperCase("pt-BR") : c === "lower" ? t.toLocaleLowerCase("pt-BR") : t; };
  /** Largura padrão da caixa de texto, em pixels da imagem; não passa da borda direita. */
  function defaultTextWidth(o: Obj) {
    const s = (o.size ?? 28) * dpr();
    return Math.max(s * 4, Math.min(s * 10, base.width - o.x1 - 8 * dpr()));
  }
  /** Quebra o texto em linhas que cabem na largura da caixa (por palavra; palavra longa quebra por letra). */
  function wrap(text: string, max: number): { s: string; end: boolean }[] {
    const fits = (t: string) => ctx.measureText(t).width <= max;
    const out: { s: string; end: boolean }[] = [];
    for (const para of text.split("\n")) {
      let line = "";
      for (const word of para.split(/(\s+)/)) {
        if (!word) continue;
        if (fits(line + word)) { line += word; continue; }
        if (!word.trim()) { out.push({ s: line, end: false }); line = ""; continue; }
        if (line.trim()) { out.push({ s: line.trimEnd(), end: false }); line = ""; }
        if (fits(word)) { line = word; continue; }
        for (const ch of word) {
          if (line && !fits(line + ch)) { out.push({ s: line, end: false }); line = ""; }
          line += ch;
        }
      }
      out.push({ s: line.trimEnd(), end: true });
    }
    return out;
  }
  function textBox(o: Obj) {
    ctx.font = font(o);
    const tw = o.tw ?? defaultTextWidth(o);
    const lines = wrap(caseText(o), tw);
    const lh = (o.size ?? 28) * dpr() * 1.25;
    const align = fmt(o).align;
    const just = (i: number) => align === "justify" && !lines[i].end && /\s/.test(lines[i].s.trim());
    const widths = lines.map((l, i) => (just(i) ? tw : ctx.measureText(l.s).width));
    const offs = widths.map((w) => (align === "center" ? (tw - w) / 2 : align === "right" ? tw - w : 0));
    const inner = Math.max(...widths, 4);
    return { lines, lh, w: tw, inner, widths, offs, just, h: lh * lines.length };
  }
  function drawText(o: Obj) {
    if (!o.text) return;
    const b = textBox(o);
    ctx.font = font(o);
    // "middle" na metade da linha divide o espaço entre cima e baixo, como no CSS
    ctx.textBaseline = "middle";
    const y0 = o.y1 + b.lh / 2;
    const each = (fn: (s: string, x: number, y: number) => void) => b.lines.forEach((l, i) => {
      const y = y0 + i * b.lh;
      if (!b.just(i)) return fn(l.s, o.x1 + b.offs[i], y);
      const words = l.s.trim().split(/\s+/);
      const total = words.reduce((a, w) => a + ctx.measureText(w).width, 0);
      const gap = (b.w - total) / (words.length - 1);
      let x = o.x1;
      for (const w of words) { fn(w, x, y); x += ctx.measureText(w).width + gap; }
    });
    const underline = (c: string) => {
      if (!fmt(o).underline) return;
      const size = (o.size ?? 28) * dpr(), t = Math.max(1, size / 14);
      ctx.fillStyle = c;
      b.lines.forEach((l, i) => { if (l.s.trim()) ctx.fillRect(o.x1 + b.offs[i], y0 + i * b.lh + size * 0.42, b.widths[i], t); });
    };
    if (o.tstyle === "box") {
      const p = 10 * dpr();
      const left = Math.min(...b.offs), right = Math.max(...b.offs.map((x, i) => x + b.widths[i]));
      withShadow(o, () => { ctx.fillStyle = o.color; ctx.beginPath(); ctx.roundRect(o.x1 + left - p, o.y1 - p, right - left + p * 2, b.h + p * 2, 8 * dpr()); ctx.fill(); });
      ctx.fillStyle = contrast(o.color);
      each((t, x, y) => ctx.fillText(t, x, y));
      underline(contrast(o.color));
    } else if (o.tstyle === "outline") {
      withShadow(o, () => {
        ctx.lineWidth = Math.max(3, (o.size ?? 28) / 7) * dpr(); ctx.strokeStyle = o.color; ctx.lineJoin = "round";
        each((t, x, y) => ctx.strokeText(t, x, y));
      });
      ctx.fillStyle = "#fff";
      each((t, x, y) => ctx.fillText(t, x, y));
      underline("#fff");
    } else {
      withShadow(o, () => { ctx.fillStyle = o.color; each((t, x, y) => ctx.fillText(t, x, y)); underline(o.color); });
    }
  }

  const counterR = (o: Obj) => Math.max(14, (o.size ?? 28) * 0.62) * dpr();

  function drawRedact(o: Obj) {
    const n = norm(o);
    if (n.w < 2 || n.h < 2) return;
    // girado: recorta no polígono e processa o retângulo que o envolve
    const poly = rectCorners(o);
    const xs = poly.map((p) => p[0]), ys = poly.map((p) => p[1]);
    const r = o.rot ? { x: Math.min(...xs), y: Math.min(...ys), w: Math.max(...xs) - Math.min(...xs), h: Math.max(...ys) - Math.min(...ys) } : n;
    if (o.redact === "black") { ctx.fillStyle = "#000"; ctx.beginPath(); polygon(poly); ctx.fill(); return; }
    ctx.save();
    ctx.beginPath(); polygon(poly); ctx.clip();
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

  /** Caixa de seleção (sem rotação). Texto ganha uma folga em volta. */
  function boxOf(o: Obj): Box {
    const b = bounds(o), m = o.kind === "text" ? 6 * dpr() : 0;
    return { x: b.x - m, y: b.y - m, w: b.w + m * 2, h: b.h + m * 2 };
  }
  const boxCorners = (b: Box): Pt[] => [[b.x, b.y], [b.x + b.w, b.y], [b.x + b.w, b.y + b.h], [b.x, b.y + b.h]];
  /**
   * Alças do objeto, em coordenadas da imagem (já giradas).
   * 0-3: cantos (redimensiona) · 4/5: laterais do texto (largura) · 6: girar · linhas: 0/1 nas pontas.
   */
  function handles(o: Obj): { i: number; p: Pt }[] {
    if (isLine(o.kind)) return [{ i: 0, p: [o.x1, o.y1] }, { i: 1, p: [o.x2, o.y2] }];
    const b = boxOf(o), c: Pt = [b.x + b.w / 2, b.y + b.h / 2], a = o.rot ?? 0;
    const out = boxCorners(b).map((p, i) => ({ i, p: rotPt(p, c, a) }));
    if (o.kind === "text") out.push({ i: 4, p: rotPt([b.x, c[1]], c, a) }, { i: 5, p: rotPt([b.x + b.w, c[1]], c, a) });
    out.push({ i: 6, p: rotPt([c[0], b.y - 24 * dpr()], c, a) });
    return out;
  }
  function handleAt(o: Obj, x: number, y: number) {
    const hs = handles(o);
    const order = isLine(o.kind) ? hs : [...hs.filter((q) => q.i === 6), ...hs.filter((q) => q.i !== 6)];
    return order.find((q) => Math.hypot(q.p[0] - x, q.p[1] - y) <= 9 * dpr()) ?? null;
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
    const accent = "#4f5bf5";
    ctx.strokeStyle = accent; ctx.lineWidth = 1.5 * dpr();
    if (!isLine(o.kind)) {
      const b = boxOf(o), c: Pt = [b.x + b.w / 2, b.y + b.h / 2];
      ctx.save();
      ctx.translate(c[0], c[1]); ctx.rotate(o.rot ?? 0); ctx.translate(-c[0], -c[1]);
      ctx.strokeRect(b.x, b.y, b.w, b.h);
      ctx.beginPath(); ctx.moveTo(c[0], b.y); ctx.lineTo(c[0], b.y - 24 * dpr()); ctx.stroke();
      ctx.restore();
    }
    for (const { i, p: [x, y] } of handles(o)) {
      ctx.beginPath();
      if (!isLine(o.kind) && (i === 4 || i === 5)) {
        // lateral do texto: pílula vertical (muda só a largura)
        ctx.save(); ctx.translate(x, y); ctx.rotate(o.rot ?? 0);
        ctx.roundRect(-3 * dpr(), -8 * dpr(), 6 * dpr(), 16 * dpr(), 3 * dpr());
        ctx.restore();
        ctx.fillStyle = "#fff"; ctx.fill(); ctx.stroke();
      } else if (!isLine(o.kind) && i === 6) {
        ctx.arc(x, y, 5.5 * dpr(), 0, Math.PI * 2);
        ctx.fillStyle = accent; ctx.fill();
        ctx.strokeStyle = "#fff"; ctx.stroke(); ctx.strokeStyle = accent;
      } else {
        ctx.arc(x, y, 5 * dpr(), 0, Math.PI * 2);
        ctx.fillStyle = "#fff"; ctx.fill(); ctx.stroke();
      }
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

  /** Texto simples com cor automática: preto sobre fundo claro, branco sobre fundo escuro. */
  function autoColor(o: Obj) {
    if (o.kind !== "text" || !o.auto || (o.tstyle ?? "plain") !== "plain") return;
    const b = textBox(o);
    const x = Math.max(0, Math.floor(o.x1)), y = Math.max(0, Math.floor(o.y1));
    const w = Math.min(base.width - x, Math.ceil(b.w)), hh = Math.min(base.height - y, Math.ceil(b.h));
    if (w < 1 || hh < 1) return;
    const d = base.getContext("2d")!.getImageData(x, y, w, hh).data;
    const step = Math.max(1, Math.floor((w * hh) / 4000)) * 4;
    let sum = 0, n = 0;
    for (let i = 0; i < d.length; i += step) { sum += 0.299 * d[i] + 0.587 * d[i + 1] + 0.114 * d[i + 2]; n++; }
    o.color = sum / n > 140 ? "#000000" : "#FFFFFF";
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
    | { t: "scale"; id: number; i: number; orig: Obj; box: Box; moved: boolean }
    | { t: "rotate"; id: number; c: Pt; moved: boolean }
    | { t: "crop"; sx: number; sy: number };
  let drag: Drag | null = null;

  function pt(e: MouseEvent): [number, number] {
    const r = cv.getBoundingClientRect();
    return [(e.clientX - r.left) * (cv.width / r.width) - pad(), (e.clientY - r.top) * (cv.height / r.height) - pad()];
  }

  function hit(x: number, y: number): Obj | null {
    const tol = 6 * dpr();
    const px = x, py = y;
    for (let i = objs.length - 1; i >= 0; i--) {
      const o = objs[i];
      if (o.hidden) continue;
      [x, y] = o.rot && !isLine(o.kind) ? rotPt([px, py], centerOf(o), -o.rot) : [px, py];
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
    if (s && !s.hidden) {
      const hd = handleAt(s, x, y);
      if (hd) {
        if (isLine(s.kind)) drag = { t: "handle", id: s.id, i: hd.i, moved: false };
        else if (hd.i === 6) drag = { t: "rotate", id: s.id, c: centerOf(s), moved: false };
        else drag = { t: "scale", id: s.id, i: hd.i, orig: structuredClone(s), box: boxOf(s), moved: false };
        return;
      }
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
    if (tool === "text") { Object.assign(o, tfmt); o.size = fontSize; o.tstyle = tstyle; o.text = ""; o.auto = true; o.tw = defaultTextWidth(o); autoColor(o); objs.push(o); selected = o.id; editText(o); return; }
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
      translate(o, x - drag.lx, y - drag.ly);
      autoColor(o);
      drag.lx = x; drag.ly = y;
    } else if (drag.t === "handle" && o) {
      if (!drag.moved) { snapshot(); drag.moved = true; }
      if (drag.i === 0) { o.x1 = x; o.y1 = y; } else { o.x2 = x; o.y2 = y; }
    } else if (drag.t === "scale" && o) {
      if (!drag.moved) { snapshot(); drag.moved = true; }
      resizeFrom(o, drag.orig, drag.box, drag.i, [x, y], e.shiftKey);
    } else if (drag.t === "rotate" && o) {
      if (!drag.moved) { snapshot(); drag.moved = true; }
      let a = Math.atan2(y - drag.c[1], x - drag.c[0]) + Math.PI / 2;
      const right = Math.PI / 2, step = Math.PI / 12; // Shift: de 15 em 15 graus; perto do reto, encaixa
      if (e.shiftKey) a = Math.round(a / step) * step;
      else if (Math.abs(Math.round(a / right) * right - a) < 0.05) a = Math.round(a / right) * right;
      o.rot = ((a % (Math.PI * 2)) + Math.PI * 2) % (Math.PI * 2);
    } else if (drag.t === "crop") {
      const x1 = Math.max(0, Math.min(drag.sx, x)), y1 = Math.max(0, Math.min(drag.sy, y));
      const x2 = Math.min(base.width, Math.max(drag.sx, x)), y2 = Math.min(base.height, Math.max(drag.sy, y));
      crop = { x: x1, y: y1, w: x2 - x1, h: y2 - y1 };
      refreshProps();
    }
    render();
  });

  /**
   * Redimensiona pelo canto i (0-3) ou pela lateral do texto (4/5), a partir do estado do início do arrasto.
   * O canto oposto fica parado na tela, mesmo com o objeto girado.
   */
  function resizeFrom(o: Obj, src: Obj, b: Box, i: number, p: Pt, shift: boolean) {
    const a = src.rot ?? 0, c0: Pt = [b.x + b.w / 2, b.y + b.h / 2];
    const lp = rotPt(p, c0, -a); // ponteiro no referencial do objeto
    let anchor: Pt;
    let sx = 1, sy = 1;
    Object.assign(o, structuredClone(src));
    if (i === 4 || i === 5) {
      const m = 6 * dpr(), minW = (src.size ?? 28) * dpr() * 1.5, tw = src.tw ?? defaultTextWidth(src);
      if (i === 5) { o.tw = Math.max(minW, lp[0] - m - src.x1); anchor = [b.x, b.y]; }
      else { const right = src.x1 + tw, nx = Math.min(lp[0] + m, right - minW); o.x1 = o.x2 = nx; o.tw = right - nx; anchor = [b.x + b.w, b.y]; }
    } else {
      const cs = boxCorners(b), corner = cs[i], opp = cs[(i + 2) % 4];
      anchor = opp;
      const ux = corner[0] - opp[0] || 1, uy = corner[1] - opp[1] || 1;
      sx = (lp[0] - opp[0]) / ux; sy = (lp[1] - opp[1]) / uy;
      // texto, número e desenho livre mantêm a proporção (nas outras formas, Shift trava)
      if (shift || o.kind === "text" || o.kind === "counter" || isPath(o.kind)) {
        const k = Math.max(0.05, ((lp[0] - opp[0]) * ux + (lp[1] - opp[1]) * uy) / (ux * ux + uy * uy));
        sx = sy = k;
      }
      if (Math.abs(sx) < 0.01) sx = 0.01;
      if (Math.abs(sy) < 0.01) sy = 0.01;
      const fx = (x: number) => opp[0] + (x - opp[0]) * sx, fy = (y: number) => opp[1] + (y - opp[1]) * sy;
      o.x1 = fx(src.x1); o.y1 = fy(src.y1); o.x2 = fx(src.x2); o.y2 = fy(src.y2);
      if (src.pts) o.pts = src.pts.map(([x, y]) => [fx(x), fy(y)]);
      if (o.kind === "text") { o.size = Math.max(6, (src.size ?? 28) * sx); o.tw = (src.tw ?? defaultTextWidth(src)) * sx; }
      if (o.kind === "counter") o.size = Math.max(6, (src.size ?? 28) * sx);
    }
    // Prende o âncora no lugar: compensa a rotação em volta do centro novo e a folga fixa da caixa do texto.
    const before = rotPt(anchor, c0, a);
    const nb = boxOf(o), c1: Pt = [nb.x + nb.w / 2, nb.y + nb.h / 2];
    const left = (anchor[0] === b.x) === (sx >= 0), top = (anchor[1] === b.y) === (sy >= 0);
    const after = rotPt([left ? nb.x : nb.x + nb.w, top ? nb.y : nb.y + nb.h], c1, a);
    translate(o, before[0] - after[0], before[1] - after[1]);
    autoColor(o);
  }

  // cursor conforme o que está embaixo do ponteiro
  cv.addEventListener("mousemove", (e) => {
    if (drag) return;
    const [x, y] = pt(e);
    const s = sel();
    const hd = s && !s.hidden ? handleAt(s, x, y) : null;
    let cur = tool === "select" || tool === "background" ? "default" : "crosshair";
    if (hd && s) {
      if (isLine(s.kind)) cur = "move";
      else if (hd.i === 6) cur = "grab";
      else if (hd.i === 4 || hd.i === 5) cur = "ew-resize";
      else {
        const ang = ((((s.rot ?? 0) * 180) / Math.PI + (hd.i % 2 === 0 ? 45 : 135)) % 180 + 180) % 180;
        cur = ang < 22.5 || ang >= 157.5 ? "ew-resize" : ang < 67.5 ? "nwse-resize" : ang < 112.5 ? "ns-resize" : "nesw-resize";
      }
    } else if ((tool === "select" || tool === "background") && hit(x, y)) cur = "move";
    cv.style.cursor = cur;
  });

  addEventListener("mouseup", () => {
    // Sem arrasto ativo não mexe nas barras: recriar os botões aqui engolia o click das ferramentas.
    if (!drag) return;
    if (drag.t === "create") {
      const o = objs.find((q) => q.id === (drag as { id: number }).id);
      if (o) {
        const small = isPath(o.kind) ? (o.pts?.length ?? 0) < 2 : Math.hypot(o.x2 - o.x1, o.y2 - o.y1) < 3;
        if (small) { objs = objs.filter((q) => q !== o); selected = null; undo.pop(); }
        // desenho livre não fica selecionado: a moldura só aparece ao clicar nele com a seta
        else if (isPath(o.kind)) selected = null;
      }
    }
    drag = null;
    refreshBars();
    render();
  });

  // ---------------- texto ----------------
  let editor: HTMLTextAreaElement | null = null;
  let editing: Obj | null = null;
  /** Posiciona e estiliza o campo de edição igual ao texto desenhado (fonte, alinhamento, rotação…). */
  function styleEditor() {
    if (!editor || !editing) return;
    const o = editing, ta = editor, box = ta.parentElement as HTMLElement;
    const r = cv.getBoundingClientRect();
    const k = r.width / cv.width;
    o.tw ??= defaultTextWidth(o);
    const f = fmt(o);
    const size = (o.size ?? 28) * dpr() * k;
    // a moldura tem 5px de folga + 1.5px de borda; o texto fica exatamente em (x1, y1)
    Object.assign(box.style, {
      left: `${r.left + (o.x1 + pad()) * k - 6.5}px`, top: `${r.top + (o.y1 + pad()) * k - 6.5}px`,
      background: o.tstyle === "box" ? o.color : "transparent",
      transform: o.rot ? `rotate(${o.rot}rad)` : "",
    });
    Object.assign(ta.style, {
      font: fontCSS(o, size), lineHeight: `${size * 1.25}px`,
      width: `${o.tw * k}px`, textAlign: f.align,
      textDecoration: f.underline ? "underline" : "none",
      textTransform: f.tcase === "upper" ? "uppercase" : f.tcase === "lower" ? "lowercase" : "none",
      color: o.tstyle === "box" ? contrast(o.color) : o.tstyle === "outline" ? "#fff" : o.color,
      webkitTextStroke: o.tstyle === "outline" ? `${Math.max(1, size / 18)}px ${o.color}` : "",
    });
    ta.style.height = "0px";
    ta.style.height = `${ta.scrollHeight}px`;
  }
  function editText(o: Obj) {
    editing = o;
    selected = o.id;
    const ta = h("textarea.textedit", { value: o.text ?? "", placeholder: "Texto", rows: 1 });
    ta.spellcheck = false;
    const box = h("div.textwrap", {}, ta, h("span.tdot.tl"), h("span.tdot.tr"), h("span.tdot.br"), h("span.tdot.bl"));
    ta.addEventListener("input", () => { styleEditor(); refreshLayers(); });
    ta.addEventListener("keydown", (e) => {
      e.stopPropagation();
      const k = e.key.toLowerCase();
      if (e.ctrlKey && (k === "b" || k === "i" || k === "u")) { e.preventDefault(); toggleFmt(k); return; }
      if ((e.key === "Enter" && !e.shiftKey) || e.key === "Escape") { e.preventDefault(); commitText(); }
    });
    ta.addEventListener("blur", () => commitText());
    o.text = "";
    document.body.append(box);
    editor = ta;
    styleEditor();
    requestAnimationFrame(() => { styleEditor(); ta.focus(); });
    refreshProps(); refreshLayers(); render();
  }
  function commitText() {
    if (!editor || !editing) return;
    const text = editor.value;
    const o = editing;
    (editor.parentElement ?? editor).remove(); editor = null; editing = null;
    if (!text.trim()) { objs = objs.filter((q) => q !== o); selected = null; refreshProps(); }
    else { o.text = text; autoColor(o); dirty = true; }
    // Não recria ferramentas nem opções aqui: o clique que tirou o foco ainda vai chegar no botão.
    refreshLayers(); render();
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
  let lastShape: Tool = "arrow";
  function selectTool(t: Tool) {
    commitText();
    if (t === "background") bg.on = tool === "background" ? !bg.on : true;
    tool = t;
    if (SHAPES.includes(t)) lastShape = t;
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
    if (s) { snapshot(); fn(s); if (s === editing) styleEditor(); render(); }
  }

  /** Formatação do texto: vale para o selecionado e vira o padrão dos próximos. */
  function setFmt(patch: Partial<TextFmt>) {
    Object.assign(tfmt, patch);
    localStorage.setItem("cs.tfmt", JSON.stringify(tfmt));
    applyToSel((o) => { if (o.kind === "text") { Object.assign(o, patch); autoColor(o); } });
    refreshProps();
  }
  function toggleFmt(k: "b" | "i" | "u") {
    const s = sel(), f = s?.kind === "text" ? fmt(s) : tfmt;
    setFmt(k === "b" ? { bold: !f.bold } : k === "i" ? { italic: !f.italic } : { underline: !f.underline });
  }
  function textControls(): Node[] {
    const s = sel(), f = s?.kind === "text" ? fmt(s) : tfmt;
    const fam = h("select.fam", { title: "Fonte", onchange: (e: Event) => setFmt({ family: (e.target as HTMLSelectElement).value as Family }) },
      ...(Object.entries(FAMILIES) as [Family, [string, string]][]).map(([v, [label, css]]) =>
        h("option", { value: v, selected: v === f.family, style: { fontFamily: css } }, label)));
    const tog = (name: string, title: string, on: boolean, k: "b" | "i" | "u") =>
      h("button", { className: `icon-btn tb ${on ? "on" : ""}`, title, onclick: () => toggleFmt(k) }, icon(name, 15));
    const iseg = (opts: [string, string, string][], value: string, put: (v: string) => void) => {
      const el = h("div.seg.iseg");
      for (const [v, ic, title] of opts) el.append(h("button", { className: v === value ? "on" : "", title, onclick: () => put(v) }, icon(ic, 15)));
      return el;
    };
    return [
      fam,
      h("div.tgroup", {},
        tog("bold", "Negrito (Ctrl+B)", f.bold, "b"),
        tog("italic", "Itálico (Ctrl+I)", f.italic, "i"),
        tog("underline", "Sublinhado (Ctrl+U)", f.underline, "u")),
      iseg([["none", "casenone", "Como digitado"], ["upper", "caseupper", "MAIÚSCULAS"], ["lower", "caselower", "minúsculas"]], f.tcase, (v) => setFmt({ tcase: v as TCase })),
      iseg([["left", "alignleft", "Alinhar à esquerda"], ["center", "aligncenter", "Centralizar"], ["right", "alignright", "Alinhar à direita"], ["justify", "alignjustify", "Justificar"]], f.align, (v) => setFmt({ align: v as Align })),
    ];
  }

  function refreshProps() {
    const k = effKind();
    const parts: (Node | null)[] = [];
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
      if (k === "text") parts.push(...textControls());
      if (k === "text") parts.push(seg([["plain", "Simples"], ["outline", "Contorno"], ["box", "Caixa"]], tstyle, (v) => { tstyle = v as TextStyle; applyToSel((o) => { o.tstyle = tstyle; autoColor(o); }); }));
      if (k === "redact") parts.push(seg([["pixel", "Pixelizar"], ["blur", "Desfocar"], ["black", "Tarja preta"]], redact, (v) => { redact = v as Redact; applyToSel((o) => (o.redact = redact)); }));
      if (k === "arrow") parts.push(h("button", { className: `pill ${inverse ? "on" : ""}`, onclick: () => { inverse = !inverse; applyToSel((o) => (o.inverse = inverse)); refreshProps(); } }, icon("swap", 14), "Inverter"));
      if (!["redact", "spotlight", "highlighter"].includes(k)) parts.push(h("button", {
        className: `pill ${shadow ? "on" : ""}`,
        onclick: () => { shadow = !shadow; localStorage.setItem("cs.shadow", shadow ? "1" : "0"); applyToSel((o) => (o.shadow = shadow)); refreshProps(); },
      }, icon("shadow", 14), k === "text" ? null : "Sombra"));
      if (k === "spotlight") parts.push(h("span.muted", {}, "Arraste para destacar uma área; o resto escurece"));
    }
    if (selected !== null) parts.push(h("span.sep"),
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
  function setColor(c: string) { color = c; localStorage.setItem("cs.color", c); applyToSel((o) => { o.color = c; o.auto = false; }); refreshProps(); }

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
    const s = sel();
    const cur = s && (s.kind === "text" || s.kind === "counter") ? Math.round(s.size ?? fontSize) : fontSize;
    const step = (d: number) => { fontSize = Math.min(200, Math.max(6, cur + d)); applyToSel((o) => { o.size = fontSize; autoColor(o); }); refreshProps(); };
    return h("div.stepper", { title: "Tamanho" }, h("button", { onclick: () => step(-2) }, icon("minus", 12)), h("span", {}, String(cur)), h("button", { onclick: () => step(2) }, icon("plus", 12)));
  }

  function refreshBars() { refreshTools(); refreshProps(); refreshLayers(); }

  // ---------------- camadas ----------------
  function setLayers(v: boolean) {
    layersOpen = v;
    localStorage.setItem("cs.layers", v ? "1" : "0");
    layersPanel.classList.toggle("open", v);
    layersBtn.classList.toggle("active", v);
  }
  layersPanel.addEventListener("transitionend", (e) => { if (e.propertyName === "width") fitIfOverflow(); });
  const layerName = (o: Obj) => {
    if (o.kind === "text") {
      const t = (o === editing ? editor?.value : o.text)?.trim().replace(/\s+/g, " ");
      return t || "Texto";
    }
    if (o.kind === "counter") return `Número ${o.n}`;
    return TOOLS.find((t) => t.id === o.kind)?.title ?? o.kind;
  };
  function selectFromLayer(o: Obj) {
    commitText();
    selected = o.id;
    if (tool !== "select") tool = "select";
    // só troca a marcação: recriar a lista aqui quebraria o duplo clique
    layersList.querySelectorAll<HTMLElement>(".lrow[data-id]").forEach((el) => el.classList.toggle("on", el.dataset.id === String(o.id)));
    refreshTools(); refreshProps(); render();
  }
  // arrastar para reordenar (mouse; o arrastar do HTML não funciona bem dentro do WebView)
  let ldrag: { id: number; y0: number; on: boolean; target: { id: number; above: boolean } | null } | null = null;
  let ldragged = false;
  const clearMarks = () => layersList.querySelectorAll(".above,.below,.dragging").forEach((el) => el.classList.remove("above", "below", "dragging"));
  addEventListener("mousemove", (e) => {
    if (!ldrag) return;
    if (!ldrag.on) {
      if (Math.abs(e.clientY - ldrag.y0) < 4) return;
      ldrag.on = true;
      layersList.querySelector(`.lrow[data-id="${ldrag.id}"]`)?.classList.add("dragging");
    }
    clearMarks();
    layersList.querySelector(`.lrow[data-id="${ldrag.id}"]`)?.classList.add("dragging");
    const row = (document.elementFromPoint(e.clientX, e.clientY) as HTMLElement | null)?.closest<HTMLElement>(".lrow[data-id]");
    if (!row || row.dataset.id === String(ldrag.id)) { ldrag.target = null; return; }
    const r = row.getBoundingClientRect(), above = e.clientY < r.top + r.height / 2;
    row.classList.add(above ? "above" : "below");
    ldrag.target = { id: Number(row.dataset.id), above };
  });
  addEventListener("mouseup", () => {
    if (!ldrag) return;
    const d = ldrag;
    ldrag = null;
    clearMarks();
    if (!d.on || !d.target) return;
    ldragged = true;
    const src = objs.find((q) => q.id === d.id), dst = objs.find((q) => q.id === d.target!.id);
    if (!src || !dst) return;
    snapshot();
    // a lista mostra de cima (frente) para baixo (fundo): reordena nessa ordem e inverte de volta
    const disp = [...objs].reverse().filter((q) => q !== src);
    disp.splice(disp.indexOf(dst) + (d.target.above ? 0 : 1), 0, src);
    objs = disp.reverse();
    refreshBars(); render();
  });
  function refreshLayers() {
    const rows: Node[] = [...objs].reverse().map((o) => {
      const t = TOOLS.find((x) => x.id === o.kind);
      const row = h("div", { className: `lrow ${o.id === selected ? "on" : ""} ${o.hidden ? "hid" : ""}` },
        h("span.lgrip", { title: "Arraste para mudar a ordem" }, icon("grip", 13)),
        h("span.lic", {}, icon(t?.icon ?? "rect", 14)),
        h("span.lname", { title: layerName(o) }, layerName(o)),
        h("button", {
          className: "lbtn ldel", title: "Apagar",
          onclick: (e: MouseEvent) => { e.stopPropagation(); snapshot(); objs = objs.filter((q) => q !== o); if (selected === o.id) selected = null; refreshBars(); render(); },
        }, icon("trash", 14)),
        h("button", {
          className: "lbtn leye", title: o.hidden ? "Mostrar" : "Ocultar",
          onclick: (e: MouseEvent) => { e.stopPropagation(); snapshot(); o.hidden = !o.hidden; if (o.hidden && selected === o.id) selected = null; refreshBars(); render(); },
        }, icon(o.hidden ? "eyeoff" : "eye", 15)),
      );
      row.dataset.id = String(o.id);
      row.addEventListener("mousedown", (e) => {
        if (e.button !== 0 || (e.target as HTMLElement).closest("button")) return;
        e.preventDefault();
        ldrag = { id: o.id, y0: e.clientY, on: false, target: null };
      });
      row.addEventListener("click", (e) => {
        if ((e.target as HTMLElement).closest("button")) return;
        if (ldragged) { ldragged = false; return; }
        selectFromLayer(o);
      });
      row.addEventListener("dblclick", () => { if (o.kind === "text" && !o.hidden) editText(o); });
      return row;
    });
    if (!objs.length) rows.push(h("div.lempty", {}, "O que você adicionar na imagem aparece aqui."));
    rows.push(h("div.lrow.base", {}, h("span.lgrip"), h("span.lic", {}, icon("background", 14)), h("span.lname", {}, "Imagem"), h("span.lbtn", { title: "Bloqueada" }, icon("lock", 13))));
    layersList.replaceChildren(...rows);
  }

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
  let exporting = false;
  async function exportAndClose(mode: "copy" | "save") {
    if (exporting) return;
    exporting = true;
    try {
      const data = dataURL();
      const close = (await invoke<Settings>("get_settings")).editor_close_after_export;
      // Fecha na hora para o usuário; a cópia/gravação termina com a janela já oculta.
      if (close) await win.hide();
      try {
        // "copy" com replace: atualiza o histórico com a versão editada (Acesso Rápido/Histórico batem)
        await invoke("editor_save", mode === "copy" ? { id, data, mode, replace: dirty } : { id, data, mode });
      } catch (err) {
        if (close) await invoke("show_focused");
        toast(`Falha: ${err}`);
        return;
      }
      dirty = false;
      if (close) await win.destroy();
      else toast(mode === "copy" ? "Imagem copiada" : "Imagem salva");
    } finally {
      exporting = false;
    }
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
      else if ((k === "b" || k === "i" || k === "u") && sel()?.kind === "text") { e.preventDefault(); toggleFmt(k); }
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
      applyToSel((o) => translate(o, dx, dy));
      return;
    }
    if (e.altKey) return;
    if (k === "m") { selectTool(SHAPES.includes(tool) ? SHAPES[(SHAPES.indexOf(tool) + 1) % SHAPES.length] : lastShape); return; }
    const t = TOOLS.find((x) => x.key.toLowerCase() === k);
    if (t) selectTool(t.id);
  });

  // O fechamento do Tauri passa por aqui e termina em destroy() (precisa de core:window:allow-destroy).
  win.onCloseRequested(async (ev) => {
    if (dirty && !(await ask("Fechar sem salvar as alterações?", { title: "CodeShot", kind: "warning", okLabel: "Fechar", cancelLabel: "Cancelar" }))) ev.preventDefault();
  });

  props.addEventListener("mousedown", (e) => { if (editor && (e.target as HTMLElement).closest("button")) e.preventDefault(); });

  refreshBars();
  render();
  fit();
  // Janela pré-carregada: só aparece com a imagem já desenhada e ajustada.
  await invoke("show_focused");
}

const CSS = `
.ed { display: flex; flex-direction: column; height: 100%; }
.top { display: flex; align-items: center; gap: 8px; height: 50px; padding: 0 10px; background: var(--bar); border-bottom: 1px solid var(--line); }
.top .spacer { flex: 1; }
.sep.tall { height: 26px; margin: 0 2px; }
.top { display: grid; grid-template-columns: 1fr auto 1fr; }
.tright { display: flex; align-items: center; justify-content: flex-end; gap: 2px; }
.sub { display: flex; align-items: center; justify-content: center; height: 42px; flex: none; padding: 0 12px; background: var(--bar); border-bottom: 1px solid var(--line); }
.sub .props { flex: 0 1 auto; max-width: 100%; }
.tools { display: flex; align-items: center; gap: 1px; flex: none; }
.tools .icon-btn { width: 34px; height: 32px; }
.props { display: flex; align-items: center; gap: 10px; min-width: 0; overflow-x: auto; overflow-y: hidden; white-space: nowrap; scrollbar-width: none; }
.props::-webkit-scrollbar { display: none; }
.fam { height: 26px; border: 0; border-radius: 8px; background: var(--hover); color: var(--text); font: 600 12px var(--font); padding: 0 6px; cursor: pointer; outline: none; }
.tgroup { display: inline-flex; gap: 1px; background: var(--hover); border-radius: 8px; padding: 2px; }
.icon-btn.tb { width: 28px; height: 24px; border-radius: 6px; }
.icon-btn.tb.on { background: var(--panel); box-shadow: 0 1px 2px rgba(0,0,0,.18); color: var(--accent); }
.seg.iseg button { width: 30px; padding: 0; display: grid; place-items: center; }
.layers { flex: none; width: 0; overflow: hidden; background: var(--bar); border-left: 1px solid transparent;
  transition: width .26s cubic-bezier(.2,.8,.2,1), border-color .26s; }
.layers.open { width: 252px; border-left-color: var(--line); }
.lin { width: 252px; height: 100%; display: flex; flex-direction: column; }
.lhead { display: flex; align-items: center; justify-content: space-between; height: 44px; flex: none; padding: 0 8px 0 14px; font-weight: 600; font-size: 12.5px; border-bottom: 1px solid var(--line); }
.lhead .icon-btn { width: 28px; height: 28px; }
.llist { flex: 1; overflow-y: auto; padding: 6px; display: flex; flex-direction: column; gap: 2px; }
.lrow { position: relative; display: flex; align-items: center; gap: 6px; height: 34px; flex: none; padding: 0 4px; border-radius: 7px; font-size: 12.5px; user-select: none; }
.lrow:hover { background: var(--hover); }
.lrow.on { background: var(--accent-soft); color: var(--accent); }
.lrow.hid .lic, .lrow.hid .lname { opacity: .4; }
.lrow.dragging { opacity: .45; }
.lrow.above::before, .lrow.below::after { content: ""; position: absolute; left: 6px; right: 6px; height: 2px; border-radius: 2px; background: var(--accent); }
.lrow.above::before { top: -2px; } .lrow.below::after { bottom: -2px; }
.lgrip { width: 14px; display: grid; place-items: center; color: var(--muted); opacity: 0; cursor: grab; flex: none; }
.lrow:hover .lgrip { opacity: 1; }
.lic { width: 24px; height: 24px; display: grid; place-items: center; border-radius: 6px; background: var(--hover); flex: none; }
.lname { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.lbtn { width: 26px; height: 26px; display: grid; place-items: center; flex: none; border: 0; border-radius: 6px; background: transparent; color: var(--muted); cursor: pointer; }
.lbtn:hover { background: var(--hover); color: var(--text); }
.ldel { opacity: 0; } .lrow:hover .ldel { opacity: 1; }
.lrow.hid .leye { color: var(--text); }
.lrow.base { color: var(--muted); } .lrow.base:hover { background: transparent; } .lrow.base .lbtn { cursor: default; }
.lempty { padding: 12px 10px; font-size: 12px; line-height: 1.45; color: var(--muted); }
.mid { flex: 1; display: flex; min-height: 0; }
.stage { flex: 1; min-width: 0; overflow: auto; background: var(--canvas); display: grid; place-items: center; padding: 40px; }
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
.textwrap { position: fixed; z-index: 20; display: block; padding: 5px; border: 1.5px solid var(--accent); line-height: 0; }
.tdot { position: absolute; width: 9px; height: 9px; border-radius: 50%; background: #fff; border: 1.5px solid var(--accent); box-sizing: border-box; pointer-events: none; }
.tdot.tl { left: -5.25px; top: -5.25px; } .tdot.tr { right: -5.25px; top: -5.25px; } .tdot.br { right: -5.25px; bottom: -5.25px; } .tdot.bl { left: -5.25px; bottom: -5.25px; }
.textedit { display: block; box-sizing: content-box; margin: 0; padding: 0; border: 0; background: transparent; resize: none; overflow: hidden; outline: none;
  white-space: pre-wrap; overflow-wrap: anywhere; caret-color: var(--accent); }
.textedit::placeholder { color: rgba(128,128,128,.6); }
.etoast { position: fixed; left: 50%; bottom: 66px; transform: translateX(-50%); padding: 8px 16px; border-radius: 99px; background: rgba(20,20,24,.9); color: #fff; font-weight: 600; z-index: 60; }
`;
