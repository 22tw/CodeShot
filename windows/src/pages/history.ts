import { convertFileSrc } from "@tauri-apps/api/core";
import { h, icon, iconButton, invoke, type Item } from "../lib";

export async function mount(root: HTMLElement) {
  type Filter = "all" | "image" | "video" | "gif";
  let filter = "all" as Filter;
  const grid = h("div.grid");
  const count = h("span.muted");
  const seg = h("div.seg");
  const tabs: [Filter, string][] = [["all", "Tudo"], ["image", "Capturas"], ["video", "Vídeos"], ["gif", "GIFs"]];
  for (const [k, label] of tabs) {
    seg.append(h("button", { className: k === filter ? "on" : "", onclick: () => { filter = k; render(); } }, label));
  }

  root.append(
    h("style", {}, `
      .wrap { display: flex; flex-direction: column; height: 100%; }
      .top { display: flex; align-items: center; gap: 12px; padding: 14px 20px; border-bottom: 1px solid var(--line); background: var(--bar); }
      .top h1 { font-size: 18px; margin: 0; display: flex; align-items: center; gap: 10px; }
      .grid { flex: 1; overflow: auto; padding: 20px; display: grid; gap: 16px; grid-template-columns: repeat(auto-fill, minmax(210px, 1fr)); align-content: start; }
      .cell { background: var(--panel); border: 1px solid var(--line); border-radius: 12px; overflow: hidden; cursor: pointer; transition: transform .12s, box-shadow .12s; }
      .cell:hover { transform: translateY(-2px); box-shadow: var(--shadow); }
      .thumb { position: relative; aspect-ratio: 16/10; background: var(--canvas); display: grid; place-items: center; }
      .thumb img, .thumb video { width: 100%; height: 100%; object-fit: cover; display: block; }
      .kind { position: absolute; left: 8px; top: 8px; padding: 2px 7px; border-radius: 99px; font-size: 10.5px; font-weight: 700; background: rgba(0,0,0,.6); color: #fff; }
      .meta { display: flex; align-items: center; gap: 4px; padding: 6px 6px 6px 12px; }
      .meta .t { flex: 1; font-size: 12px; }
      .meta .t small { display: block; color: var(--muted); font-size: 11px; }
      .meta .icon-btn { width: 28px; height: 28px; }
      .empty { grid-column: 1/-1; text-align: center; padding: 80px 0; color: var(--muted); }
      .empty svg { width: 42px; height: 42px; opacity: .5; }`),
    h("div.wrap", {},
      h("div.top", {},
        h("h1", {}, h("span.sicon", { style: { background: "linear-gradient(#8a8af7,#5b5bf7)" } }, icon("history")), "Histórico"),
        count, h("div.spacer"), seg,
        h("button.btn.small", {
          onclick: async () => {
            if (confirm("Apagar todo o histórico? Arquivos exportados não são afetados.")) { await invoke("history_clear"); load(); }
          },
        }, icon("trash"), "Limpar"),
      ),
      grid,
    ),
  );

  let items: Item[] = [];
  async function load() {
    items = await invoke<Item[]>("history_list");
    render();
  }

  function render() {
    seg.querySelectorAll("button").forEach((b, i) => b.classList.toggle("on", tabs[i][0] === filter));
    const list = items.filter((i) => filter === "all" || i.kind === filter);
    count.textContent = `${list.length} ${list.length === 1 ? "item" : "itens"}`;
    grid.replaceChildren();
    if (!list.length) {
      grid.append(h("div.empty", {}, icon("camera"), h("p", {}, "Nada por aqui ainda. Suas capturas aparecem neste histórico.")));
      return;
    }
    for (const it of list) {
      const act = (action: string) => invoke("item_action", { id: it.id, action });
      const media = it.kind === "video"
        ? h("video", { src: convertFileSrc(it.path), muted: true, preload: "metadata" })
        : h("img", { src: convertFileSrc(it.path), loading: "lazy", draggable: false });
      const d = new Date(it.created * 1000);
      grid.append(
        h("div.cell", { ondblclick: () => act(it.kind === "image" ? "editor" : "open") },
          h("div.thumb", {}, media, h("span.kind", {}, it.kind === "image" ? "PNG" : it.kind === "gif" ? "GIF" : "MP4")),
          h("div.meta", {},
            h("div.t", {}, `${it.width} × ${it.height}`, h("small", {}, d.toLocaleString("pt-BR", { dateStyle: "short", timeStyle: "short" }))),
            iconButton("copy", "Copiar", () => act("copy")),
            it.kind === "image" ? iconButton("pencil", "Anotar", () => act("editor")) : iconButton("open", "Abrir", () => act("open")),
            iconButton("folder", "Mostrar no Explorer", () => act("reveal")),
            iconButton("trash", "Apagar", async () => { await invoke("history_delete", { id: it.id }); load(); }),
          ),
        ),
      );
    }
  }

  addEventListener("focus", load);
  load();
}
