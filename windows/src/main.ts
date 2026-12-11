import "./styles.css";
import { params } from "./lib";

const routes: Record<string, () => Promise<{ mount: (root: HTMLElement) => void | Promise<void> }>> = {
  select: () => import("./pages/select"),
  quick: () => import("./pages/quick"),
  editor: () => import("./pages/editor"),
  history: () => import("./pages/history"),
  settings: () => import("./pages/settings"),
  pin: () => import("./pages/pin"),
  recbar: () => import("./pages/recbar"),
  toast: () => import("./pages/toast"),
};

const page = params.get("page") ?? "settings";
document.body.dataset.page = page;
// Menu de contexto do WebView desligado (exceto em campos de texto).
document.addEventListener("contextmenu", (e) => {
  const t = e.target as HTMLElement;
  if (!(t instanceof HTMLInputElement || t instanceof HTMLTextAreaElement)) e.preventDefault();
});
(routes[page] ?? routes.settings)().then((m) => m.mount(document.getElementById("app")!));
