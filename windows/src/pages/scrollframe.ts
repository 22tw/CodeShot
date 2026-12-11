import { params } from "../lib";

/** Borda em volta da área da captura com rolagem (a janela ignora cliques). */
export function mount(root: HTMLElement) {
  const b = Math.max(2, Number(params.get("b") ?? 3) / (devicePixelRatio || 1));
  document.documentElement.style.background = "transparent";
  Object.assign(document.body.style, { background: "transparent", margin: "0", overflow: "hidden" });
  root.append(Object.assign(document.createElement("div"), {
    style: `position:fixed;inset:0;border:${b}px solid #4f7cff;border-radius:3px;box-shadow:0 0 0 1px rgba(0,0,0,.35);`,
  }));
}
