import "./styles.css";
import { getCurrentWebviewWindow } from "@tauri-apps/api/webviewWindow";
import { invoke, params } from "./lib";

type Page = { mount: (root: HTMLElement) => void | Promise<void> };

const routes: Record<string, () => Promise<Page>> = {
  select: () => import("./pages/select"),
  quick: () => import("./pages/quick"),
  editor: () => import("./pages/editor"),
  history: () => import("./pages/history"),
  settings: () => import("./pages/settings"),
  pin: () => import("./pages/pin"),
  recbar: () => import("./pages/recbar"),
  toast: () => import("./pages/toast"),
  menu: () => import("./pages/menu"),
  scrollframe: () => import("./pages/scrollframe"),
  scrollbar: () => import("./pages/scrollbar"),
};

const page = params.get("page") ?? "settings";
document.body.dataset.page = page;
// Menu de contexto do WebView desligado (exceto em campos de texto).
document.addEventListener("contextmenu", (e) => {
  const t = e.target as HTMLElement;
  if (!(t instanceof HTMLInputElement || t instanceof HTMLTextAreaElement)) e.preventDefault();
});

const root = document.getElementById("app")!;
const load = routes[page] ?? routes.settings;

if (params.has("pool")) {
  // Janela criada de antemão e oculta: a página fica carregada esperando o conteúdo
  // (ex.: o id da captura). Assim ela abre na hora em que é usada.
  load().then(async (m) => {
    await getCurrentWebviewWindow().once<string>("warm:load", (e) => {
      invoke("warm_ack").catch(() => undefined);
      for (const [k, v] of new URLSearchParams(e.payload)) params.set(k, v);
      params.delete("pool");
      m.mount(root);
    });
    await invoke("warm_ready");
  });
} else {
  load().then((m) => m.mount(root));
}
