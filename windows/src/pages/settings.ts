import { open } from "@tauri-apps/plugin-dialog";
import { getVersion } from "@tauri-apps/api/app";
import { h, icon, invoke, type Settings } from "../lib";

interface Page { id: string; title: string; subtitle: string; icon: string; tint: [string, string] }

const PAGES: Page[][] = [
  [
    { id: "general", title: "Geral", subtitle: "Inicialização, destino dos arquivos e o que acontece após cada captura.", icon: "settings", tint: ["#9b9ba5", "#6e6e78"] },
    { id: "screenshots", title: "Capturas", subtitle: "Formato do arquivo, nome e timer.", icon: "camera", tint: ["#4aa3ff", "#1d74f5"] },
    { id: "quick", title: "Acesso Rápido", subtitle: "Miniatura flutuante que aparece depois de cada captura.", icon: "grid", tint: ["#8a8af7", "#5b5bf7"] },
  ],
  [
    { id: "recording", title: "Gravação", subtitle: "Vídeo, cursor e exportação de GIF.", icon: "video", tint: ["#ff6b6b", "#e5383b"] },
  ],
  [
    { id: "shortcuts", title: "Atalhos", subtitle: "Atalhos globais para cada modo de captura.", icon: "keyboard", tint: ["#c77dff", "#9b4dde"] },
    { id: "advanced", title: "Avançado", subtitle: "Histórico e reconhecimento de texto.", icon: "sparkles", tint: ["#6b7280", "#3f4652"] },
  ],
  [{ id: "about", title: "Sobre", subtitle: "", icon: "info", tint: ["#38c5d8", "#0e9fb3"] }],
];

const ACTIONS: [string, string, string][] = [
  ["all_in_one", "All-In-One", "grid"],
  ["capture_area", "Capturar área", "area"],
  ["capture_previous", "Capturar área anterior", "crosshair"],
  ["capture_fullscreen", "Capturar tela cheia", "monitor"],
  ["capture_window", "Capturar janela", "window"],
  ["self_timer", "Captura com timer", "timer"],
  ["capture_text", "Capturar texto (OCR)", "ocr"],
  ["capture_scrolling", "Captura com rolagem", "scroll"],
  ["copy_area", "Copiar área (sem abrir nada)", "clipcopy"],
  ["copy_window", "Copiar janela", "clipcopy"],
  ["copy_fullscreen", "Copiar tela cheia", "clipcopy"],
  ["record_video", "Gravar tela", "video"],
  ["record_gif", "Gravar GIF", "film"],
  ["open_editor", "Abrir no editor", "pencil"],
  ["open_history", "Histórico", "history"],
];

const AFTER: [string, string, string, boolean][] = [
  ["quick", "Mostrar Acesso Rápido", "grid", true],
  ["copy", "Copiar para a área de transferência", "copy", false],
  ["save", "Salvar na pasta de exportação", "download", true],
  ["editor", "Abrir no editor", "pencil", false],
  ["pin", "Fixar na tela", "pin", false],
];

export async function mount(root: HTMLElement) {
  let s = await invoke<Settings>("get_settings");
  const ffmpeg = await invoke<string | null>("ffmpeg_status");
  const version = await getVersion().catch(() => "1.0.0");
  let current = "general";
  let saveTimer = 0;
  const status = h("div.status");

  const save = () => {
    clearTimeout(saveTimer);
    saveTimer = window.setTimeout(async () => {
      const failed = await invoke<string[]>("set_settings", { settings: s });
      status.textContent = failed.length ? `Atalho em uso por outro app: ${failed.join(", ")}` : "Salvo";
      status.className = failed.length ? "status warn" : "status ok";
      setTimeout(() => (status.className = "status"), 1800);
    }, 250);
  };
  const set = <K extends keyof Settings>(k: K, v: Settings[K]) => { s = { ...s, [k]: v }; save(); };

  // ---------- controles ----------
  const toggle = (get: () => boolean, put: (v: boolean) => void) => {
    const input = h("input", { type: "checkbox", checked: get(), onchange: (e: Event) => put((e.target as HTMLInputElement).checked) });
    return h("label.switch", {}, input, h("span"));
  };
  const row = (label: string, control: Node, sub?: string) =>
    h("div.row", {}, h("div.label", {}, label, sub ? h("small", {}, sub) : null), control);
  const group = (title: string | null, ...rows: Node[]) =>
    h("section", {}, title ? h("div.group-title", {}, title) : null, h("div.group", {}, ...rows));
  const foot = (t: string) => h("div.footnote", {}, t);
  const select = (value: string | number, options: [string | number, string][], put: (v: string) => void) => {
    const el = h("select", { onchange: (e: Event) => put((e.target as HTMLSelectElement).value) });
    for (const [v, l] of options) el.append(h("option", { value: String(v), selected: String(v) === String(value) }, l));
    return el;
  };
  const segmented = (value: string, options: [string, string][], put: (v: string) => void) => {
    const el = h("div.seg");
    for (const [v, l] of options) {
      el.append(h("button", {
        className: v === value ? "on" : "",
        onclick: () => { el.querySelectorAll("button").forEach((b) => b.classList.remove("on")); el.querySelector(`[data-v="${v}"]`)?.classList.add("on"); put(v); },
        "data-v": v,
      }, l));
    }
    return el;
  };

  // ---------- páginas ----------
  const pages: Record<string, () => Node[]> = {
    general: () => [
      group("Comportamento",
        row("Iniciar com o Windows", toggle(() => s.autostart, (v) => set("autostart", v)), "O CodeShot fica na bandeja do sistema."),
      ),
      group("Atualizações",
        row("Procurar atualizações automaticamente", toggle(() => s.auto_update, (v) => set("auto_update", v))),
        row(`Versão ${version}`, h("button.btn.small", { onclick: () => invoke("perform_action", { action: "check_updates" }) }, "Procurar agora")),
      ),
      group("Pasta de exportação",
        row(s.export_dir, h("button.btn.small", {
          onclick: async () => {
            const dir = await open({ directory: true, defaultPath: s.export_dir, title: "Escolher pasta de exportação" });
            if (typeof dir === "string") { set("export_dir", dir); render(); }
          },
        }, icon("folder"), "Escolher…")),
      ),
      afterMatrix(),
      foot("As ações rodam em ordem: salvar → copiar → abrir (Acesso Rápido, editor, fixar)."),
    ],
    screenshots: () => [
      group("Arquivo",
        row("Formato", segmented(s.format, [["png", "PNG"], ["jpg", "JPEG"]], (v) => { set("format", v); render(); })),
        s.format === "jpg" ? row(`Qualidade JPEG: ${s.jpeg_quality}%`, h("input", {
          type: "range", min: 40, max: 100, value: s.jpeg_quality,
          oninput: (e: Event) => { set("jpeg_quality", Number((e.target as HTMLInputElement).value)); },
          onchange: () => render(),
        })) : null as unknown as Node,
      ),
      group("Nome do arquivo",
        row("Padrão", h("input", {
          type: "text", value: s.file_pattern,
          oninput: (e: Event) => { set("file_pattern", (e.target as HTMLInputElement).value); preview.textContent = previewName(); },
        })),
      ),
      (() => { preview.textContent = previewName(); return h("div.footnote", {}, "Variáveis: {YYYY} {YY} {MM} {DD} {hh} {mm} {ss}. Prévia: ", preview); })(),
      group("Seleção",
        row("Guias (linhas em cruz)", select(s.crosshair, [["off", "Desativadas"], ["always", "Sempre"], ["ctrl", "Ao segurar Ctrl"]], (v) => set("crosshair", v))),
        row("Mostrar lupa de pixels", toggle(() => s.magnifier, (v) => set("magnifier", v))),
        row(`Escurecimento fora da seleção: ${Math.round(s.overlay_dim * 100)}%`, h("input", {
          type: "range", min: 0, max: 60, value: Math.round(s.overlay_dim * 100),
          oninput: (e: Event) => { set("overlay_dim", Number((e.target as HTMLInputElement).value) / 100); },
          onchange: () => render(),
        })),
      ),
      group("Editor",
        row("Fechar o editor após copiar (Ctrl+C) ou salvar (Ctrl+S)", toggle(() => s.editor_close_after_export, (v) => set("editor_close_after_export", v)), "Copia ou salva já com as edições."),
      ),
      group("Timer",
        row("Captura com timer", select(s.self_timer, [[2, "2 segundos"], [3, "3 segundos"], [5, "5 segundos"], [10, "10 segundos"]], (v) => set("self_timer", Number(v)))),
      ),
    ].filter(Boolean),
    quick: () => [
      group("Posição",
        row("Lado da tela", segmented(s.qa_side, [["left", "Esquerda"], ["right", "Direita"]], (v) => set("qa_side", v)), "Aparece no monitor onde está o cursor."),
      ),
      group("Fechamento automático",
        row("Fechar sozinho", toggle(() => s.qa_auto_close, (v) => { set("qa_auto_close", v); render(); })),
        row("Intervalo", select(s.qa_interval, [[5, "5 segundos"], [10, "10 segundos"], [15, "15 segundos"], [30, "30 segundos"], [60, "1 minuto"], [300, "5 minutos"]], (v) => set("qa_interval", Number(v)))),
      ),
      foot("O timer pausa enquanto o mouse está sobre a miniatura. Arraste a miniatura para soltar o arquivo em qualquer app."),
    ],
    recording: () => [
      ffmpeg
        ? group(null, row("ffmpeg encontrado", h("span.muted", {}, ffmpeg)))
        : group(null, row("ffmpeg não encontrado", h("code", {}, "winget install Gyan.FFmpeg"), "A gravação de vídeo e GIF usa o ffmpeg. Instale e reinicie o CodeShot.")),
      group("Vídeo",
        row("Quadros por segundo", select(s.video_fps, [[15, "15 fps"], [24, "24 fps"], [30, "30 fps"], [60, "60 fps"]], (v) => set("video_fps", Number(v)))),
        row("Mostrar cursor", toggle(() => s.show_cursor, (v) => set("show_cursor", v))),
        row("Gravar microfone", toggle(() => s.record_mic, (v) => set("record_mic", v)), "O microfone pode ser escolhido no painel antes de gravar."),
        row("Contagem regressiva (3 s)", toggle(() => s.show_countdown, (v) => set("show_countdown", v))),
      ),
      group("GIF",
        row("Quadros por segundo", select(s.gif_fps, [[10, "10 fps"], [15, "15 fps"], [20, "20 fps"], [25, "25 fps"]], (v) => set("gif_fps", Number(v)))),
        row("Largura máxima", select(s.gif_width, [[0, "Original"], [1200, "1200 px"], [960, "960 px"], [800, "800 px"], [640, "640 px"], [480, "480 px"]], (v) => set("gif_width", Number(v)))),
      ),
      group("Após gravar",
        ...AFTER.filter((a) => a[3]).map(([k, label, ic]) =>
          h("div.row", {}, h("span.muted", {}, icon(ic)), h("div.label", {}, label),
            toggle(() => s.after_recording.includes(k), (v) => set("after_recording", v ? [...s.after_recording, k] : s.after_recording.filter((x) => x !== k))))),
      ),
    ],
    shortcuts: () => [
      group(null, ...ACTIONS.map(([k, label, ic]) => h("div.row", {}, h("span.muted", {}, icon(ic)), h("div.label", {}, label), recorder(k)))),
      h("div", { style: { display: "flex", gap: "8px" } },
        h("button.btn.small", { onclick: () => { set("shortcuts", { ...DEFAULTS }); render(); } }, "Restaurar padrões"),
      ),
      h("div.footnote", { style: { marginTop: "10px" } }, "Clique num atalho e pressione a nova combinação. Backspace remove. Win+Shift+S e PrtSc são do sistema."),
    ],
    advanced: () => [
      group("Histórico",
        row("Manter capturas por", select(s.history_days, [[1, "1 dia"], [3, "3 dias"], [7, "1 semana"], [30, "1 mês"], [0, "Não guardar"]], (v) => set("history_days", Number(v)))),
      ),
      group("Reconhecimento de texto (OCR)",
        row("Manter quebras de linha", toggle(() => s.ocr_keep_breaks, (v) => set("ocr_keep_breaks", v))),
      ),
      foot("O OCR usa os idiomas instalados no Windows (Configurações › Hora e idioma › Idioma)."),
    ],
    about: () => [
      h("div.about", {},
        h("div.logo", {}, icon("camera", 56)),
        h("h1", {}, "CodeShot"),
        h("span.ver", {}, `Versão ${version}`),
        h("p.muted", {}, "Captura, anotação e gravação de tela para Windows."),
        h("div", { style: { display: "flex", gap: "8px", marginTop: "8px" } },
          h("button.btn", { onclick: () => invoke("perform_action", { action: "open_history" }) }, icon("history"), "Histórico"),
        ),
      ),
    ],
  };

  const DEFAULTS: Record<string, string> = {
    all_in_one: "Ctrl+Shift+1", copy_area: "Ctrl+Shift+Alt+2", copy_fullscreen: "Ctrl+Shift+Alt+3", copy_window: "Ctrl+Shift+Alt+4",
    capture_area: "Ctrl+Shift+2", capture_fullscreen: "Ctrl+Shift+3", capture_window: "Ctrl+Shift+4",
    capture_previous: "Ctrl+Shift+5", capture_text: "Ctrl+Shift+6", capture_scrolling: "Ctrl+Shift+9", record_video: "Ctrl+Shift+7",
    record_gif: "Ctrl+Shift+8", self_timer: "", open_history: "", open_editor: "",
  };

  const preview = h("code");
  function previewName() {
    const d = new Date();
    const p = (n: number) => String(n).padStart(2, "0");
    return s.file_pattern
      .replaceAll("{YYYY}", String(d.getFullYear())).replaceAll("{YY}", String(d.getFullYear()).slice(2))
      .replaceAll("{MM}", p(d.getMonth() + 1)).replaceAll("{DD}", p(d.getDate()))
      .replaceAll("{hh}", p(d.getHours())).replaceAll("{mm}", p(d.getMinutes())).replaceAll("{ss}", p(d.getSeconds())) + (s.format === "jpg" ? ".jpg" : ".png");
  }

  function afterMatrix() {
    const head = h("div.row", { style: { minHeight: "30px" } },
      h("div.label.muted", { style: { fontSize: "11.5px" } }, "Ação"),
      h("span.muted", { style: { width: "64px", textAlign: "center", fontSize: "11.5px" } }, "Captura"),
      h("span.muted", { style: { width: "64px", textAlign: "center", fontSize: "11.5px" } }, "Gravação"));
    const rows = AFTER.map(([k, label, ic, rec]) => {
      const cell = (list: "after_capture" | "after_recording") =>
        h("span", { style: { width: "64px", display: "grid", placeItems: "center" } },
          toggle(() => s[list].includes(k), (v) => set(list, v ? [...s[list], k] : s[list].filter((x) => x !== k))));
      return h("div.row", {}, h("span.muted", {}, icon(ic)), h("div.label", {}, label), cell("after_capture"),
        rec ? cell("after_recording") : h("span.muted", { style: { width: "64px", textAlign: "center" } }, "—"));
    });
    return group("Após a captura", head, ...rows);
  }

  function recorder(action: string) {
    const el = h("button.kbd", {}, s.shortcuts[action] || "Gravar atalho");
    el.addEventListener("click", () => {
      el.classList.add("rec");
      el.textContent = "Pressione…";
      const onKey = (e: KeyboardEvent) => {
        e.preventDefault();
        if (e.key === "Escape") return done(s.shortcuts[action] ?? "");
        if (e.key === "Backspace" || e.key === "Delete") return done("");
        if (["Control", "Shift", "Alt", "Meta"].includes(e.key)) return;
        const mods = [e.ctrlKey && "Ctrl", e.altKey && "Alt", e.shiftKey && "Shift", e.metaKey && "Super"].filter(Boolean);
        const key = keyName(e.code);
        if (!key) return;
        if (!mods.length && !/^F\d+$/.test(key)) { el.textContent = "Use Ctrl, Alt ou Shift"; return; }
        const accel = [...mods, key].join("+");
        const clash = Object.entries(s.shortcuts).find(([a, v]) => a !== action && v === accel);
        if (clash) { el.textContent = "Já usado"; return; }
        done(accel);
      };
      const done = (accel: string) => {
        removeEventListener("keydown", onKey, true);
        el.classList.remove("rec");
        el.textContent = accel || "Gravar atalho";
        set("shortcuts", { ...s.shortcuts, [action]: accel });
      };
      addEventListener("keydown", onKey, true);
    });
    return el;
  }

  function keyName(code: string): string | null {
    if (code.startsWith("Key")) return code.slice(3);
    if (code.startsWith("Digit")) return code.slice(5);
    if (/^F\d+$/.test(code)) return code;
    const map: Record<string, string> = {
      Space: "Space", PrintScreen: "PrintScreen", Insert: "Insert", Home: "Home", End: "End", PageUp: "PageUp", PageDown: "PageDown",
      Minus: "Minus", Equal: "Equal", BracketLeft: "BracketLeft", BracketRight: "BracketRight", Backquote: "Backquote",
      ArrowUp: "Up", ArrowDown: "Down", ArrowLeft: "Left", ArrowRight: "Right",
    };
    if (code.startsWith("Numpad")) return code.replace("Numpad", "Num");
    return map[code] ?? null;
  }

  // ---------- layout ----------
  const sidebar = h("nav.side");
  const content = h("main.content");

  function render() {
    sidebar.replaceChildren(
      h("div.brand", {}, h("div.logo-s", {}, icon("camera", 18)), h("div", {}, h("b", {}, "CodeShot"), h("small", {}, "Ajustes"))),
      ...PAGES.flatMap((group, gi) => [
        gi > 0 ? h("div.gap") : null,
        ...group.map((p) =>
          h("button", { className: `nav ${p.id === current ? "on" : ""}`, onclick: () => { current = p.id; render(); } },
            h("span.sicon", { style: { background: `linear-gradient(${p.tint[0]}, ${p.tint[1]})` } }, icon(p.icon)), p.title)),
      ]).filter(Boolean) as Node[],
    );
    const page = PAGES.flat().find((p) => p.id === current)!;
    content.replaceChildren(
      page.id === "about" ? h("span") : h("header", {},
        h("span.sicon.big", { style: { background: `linear-gradient(${page.tint[0]}, ${page.tint[1]})` } }, icon(page.icon)),
        h("div", {}, h("h1", {}, page.title), h("p", {}, page.subtitle))),
      h("div.body", {}, ...pages[current]().filter((n) => n)),
    );
  }

  root.append(
    h("style", {}, `
      .shell { display: flex; height: 100%; }
      .side { width: 230px; flex: none; padding: 16px 10px; background: var(--panel-2); border-right: 1px solid var(--line); overflow: auto; }
      .brand { display: flex; align-items: center; gap: 10px; padding: 4px 8px 16px; }
      .brand b { display: block; font-size: 14px; } .brand small { color: var(--muted); font-size: 11px; }
      .logo-s { width: 34px; height: 34px; border-radius: 9px; display: grid; place-items: center; color: #fff;
        background: linear-gradient(135deg, var(--accent), var(--accent-2)); }
      .nav { width: 100%; display: flex; align-items: center; gap: 10px; height: 34px; padding: 0 8px; border: 0; border-radius: 8px;
        background: transparent; cursor: pointer; text-align: left; margin-bottom: 2px; }
      .nav:hover { background: var(--hover); }
      .nav.on { background: var(--accent); color: #fff; font-weight: 600; }
      .gap { height: 12px; }
      .content { flex: 1; overflow: auto; padding: 26px 30px 30px; position: relative; }
      .content header { display: flex; align-items: center; gap: 14px; margin-bottom: 22px; }
      .content h1 { font-size: 21px; margin: 0; } .content header p { margin: 2px 0 0; color: var(--muted); font-size: 12px; }
      .body { max-width: 720px; }
      .status { position: fixed; right: 18px; bottom: 14px; font-size: 12px; padding: 5px 10px; border-radius: 99px; opacity: 0; transition: opacity .2s; }
      .status.ok { opacity: 1; background: var(--accent-soft); color: var(--accent); }
      .status.warn { opacity: 1; background: rgba(255,149,0,.18); color: #d27a00; }
      .about { display: flex; flex-direction: column; align-items: center; gap: 8px; padding-top: 60px; }
      .about .logo { width: 110px; height: 110px; border-radius: 28px; display: grid; place-items: center; color: #fff;
        background: linear-gradient(135deg, var(--accent), var(--accent-2)); box-shadow: var(--shadow); margin-bottom: 8px; }
      .about h1 { font-size: 30px; margin: 0; }
      .ver { font-size: 12px; padding: 3px 10px; border-radius: 99px; background: var(--hover); color: var(--muted); }
      code { font: 12px "Cascadia Mono", Consolas, monospace; background: var(--hover); padding: 2px 6px; border-radius: 5px; }`),
    h("div.shell", {}, sidebar, content),
    status,
  );
  render();
}
