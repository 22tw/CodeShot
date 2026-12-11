import { invoke as tauriInvoke } from "@tauri-apps/api/core";
import {
  createElement,
  type IconNode,
  MousePointer2, Crop, ArrowUpRight, Slash, Square, RectangleHorizontal, Circle, Pencil, Highlighter,
  Type, EyeOff, Flashlight, Image, Undo2, Redo2, Trash, Copy, Pin, Share2, Save, Download, X,
  FolderOpen, Settings, Clock, Camera, Minus, Plus, Hand, Layers, Keyboard, Video, Film, ScanText,
  AppWindow, Monitor, Timer, Info, LayoutGrid, ArrowLeftRight, CopyPlus, Ellipsis, CircleStop, Sparkles,
  ExternalLink, Crosshair, SquareDashed, Pause, Mic, Play, RotateCcw, ClipboardCopy, Maximize,
  Power, RefreshCw, Repeat2, ImagePlus, ChevronRight,
  Eye, Lock, Bold, Italic, Underline, CaseSensitive, CaseUpper, CaseLower,
  TextAlignStart, TextAlignCenter, TextAlignEnd, TextAlignJustify, PanelRight, PanelRightClose, GripVertical, ScrollText, Check,
} from "lucide";

const ICONS: Record<string, IconNode> = {
  scroll: ScrollText, check: Check,
  select: MousePointer2, crop: Crop, arrow: ArrowUpRight, line: Slash, rect: Square,
  filled: RectangleHorizontal, ellipse: Circle, pencil: Pencil, highlighter: Highlighter, text: Type,
  counter: [
    ["circle", { cx: "12", cy: "12", r: "10" }],
    ["path", { d: "M10 9.5 12.5 8v8" }],
    ["path", { d: "M10 16h5" }],
  ] as IconNode, redact: EyeOff, spotlight: Flashlight, background: Image, undo: Undo2, redo: Redo2,
  trash: Trash, copy: Copy, pin: Pin, share: Share2, save: Save, download: Download, x: X,
  folder: FolderOpen, settings: Settings, history: Clock, camera: Camera, minus: Minus, plus: Plus,
  hand: Hand, shadow: Layers, keyboard: Keyboard, video: Video, film: Film, ocr: ScanText,
  window: AppWindow, monitor: Monitor, timer: Timer, info: Info, grid: LayoutGrid, swap: ArrowLeftRight,
  duplicate: CopyPlus, more: Ellipsis, stop: CircleStop, sparkles: Sparkles, open: ExternalLink,
  crosshair: Crosshair, area: SquareDashed, pause: Pause, mic: Mic, play: Play, restart: RotateCcw,
  clipcopy: ClipboardCopy, fullscreen: Maximize,
  power: Power, refresh: RefreshCw, repeat: Repeat2, imageplus: ImagePlus, chevron: ChevronRight,
  eye: Eye, eyeoff: EyeOff, lock: Lock, bold: Bold, italic: Italic, underline: Underline,
  casenone: CaseSensitive, caseupper: CaseUpper, caselower: CaseLower,
  alignleft: TextAlignStart, aligncenter: TextAlignCenter, alignright: TextAlignEnd, alignjustify: TextAlignJustify,
  layers: PanelRight, panelclose: PanelRightClose, grip: GripVertical,
};

export function icon(name: string, size?: number): SVGElement {
  const el = createElement(ICONS[name] ?? Square);
  el.classList.add("lucide");
  if (size) {
    el.style.width = `${size}px`;
    el.style.height = `${size}px`;
  }
  return el;
}

export function invoke<T = unknown>(cmd: string, args?: Record<string, unknown>): Promise<T> {
  return tauriInvoke<T>(cmd, args);
}

export const params = new URLSearchParams(location.search);

type Child = Node | string | null | undefined | false;

/** Mini-helper de DOM: h("div.cls#id", {attrs}, ...filhos). */
export function h<K extends keyof HTMLElementTagNameMap>(
  spec: K | `${K}.${string}` | `${K}#${string}`,
  attrs: Record<string, unknown> = {},
  ...children: Child[]
): HTMLElementTagNameMap[K] {
  const [tagAndId, ...classes] = spec.split(".");
  const [tag, id] = tagAndId.split("#");
  const el = document.createElement(tag as K);
  if (id) el.id = id;
  if (classes.length) el.className = classes.join(" ");
  for (const [k, v] of Object.entries(attrs)) {
    if (v === undefined || v === null || v === false) continue;
    if (k.startsWith("on") && typeof v === "function") {
      el.addEventListener(k.slice(2).toLowerCase(), v as EventListener);
    } else if (k === "style" && typeof v === "object") {
      Object.assign(el.style, v);
    } else if (k in el && k !== "list") {
      (el as unknown as Record<string, unknown>)[k] = v;
    } else {
      el.setAttribute(k, String(v));
    }
  }
  for (const c of children) {
    if (c === null || c === undefined || c === false) continue;
    el.append(c);
  }
  return el;
}

export function iconButton(name: string, title: string, onClick: () => void, extra = ""): HTMLButtonElement {
  const b = h("button", { className: `icon-btn ${extra}`.trim(), title, onclick: onClick }, icon(name));
  return b;
}

export interface Item {
  id: string;
  path: string;
  kind: "image" | "video" | "gif";
  created: number;
  width: number;
  height: number;
  exported?: string | null;
}

export interface Settings {
  autostart: boolean;
  export_dir: string;
  after_capture: string[];
  after_recording: string[];
  format: string;
  jpeg_quality: number;
  file_pattern: string;
  self_timer: number;
  qa_side: string;
  qa_auto_close: boolean;
  qa_interval: number;
  video_fps: number;
  show_cursor: boolean;
  gif_fps: number;
  gif_width: number;
  history_days: number;
  ocr_keep_breaks: boolean;
  shortcuts: Record<string, string>;
  overlay_dim: number;
  crosshair: string;
  magnifier: boolean;
  editor_close_after_export: boolean;
  record_mic: boolean;
  mic_device: string;
  show_countdown: boolean;
  auto_update: boolean;
  skipped_version: string;
}

/** Fecha popovers abertos ao clicar fora. */
export function popover(anchor: HTMLElement, content: HTMLElement): () => void {
  document.querySelectorAll(".popover").forEach((p) => p.remove());
  const pop = h("div.popover", {}, content);
  document.body.append(pop);
  const r = anchor.getBoundingClientRect();
  const pr = pop.getBoundingClientRect();
  let left = r.left + r.width / 2 - pr.width / 2;
  left = Math.max(8, Math.min(left, innerWidth - pr.width - 8));
  let top = r.bottom + 6;
  if (top + pr.height > innerHeight - 8) top = r.top - pr.height - 6;
  pop.style.left = `${left}px`;
  pop.style.top = `${top}px`;
  const close = () => {
    pop.remove();
    document.removeEventListener("mousedown", outside, true);
  };
  const outside = (e: MouseEvent) => {
    if (!pop.contains(e.target as Node) && !anchor.contains(e.target as Node)) close();
  };
  setTimeout(() => document.addEventListener("mousedown", outside, true));
  return close;
}
