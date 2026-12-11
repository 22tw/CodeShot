import { getCurrentWebviewWindow } from "@tauri-apps/api/webviewWindow";
import { h, icon, invoke, params } from "../lib";

const SHOW_MS = 2600;

export async function mount(root: HTMLElement) {
  document.documentElement.style.background = "transparent";
  document.body.style.background = "transparent";
  const text = h("span", {}, params.get("msg") ?? "");
  root.append(
    h("style", {}, `
      .toast { margin: 8px; height: calc(100% - 16px); display: flex; align-items: center; gap: 10px;
        padding: 0 16px; border-radius: 14px; background: rgba(28,28,34,.92); color: #fff;
        box-shadow: 0 6px 22px rgba(0,0,0,.35); font-weight: 500; }
      .toast span { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }`),
    h("div.toast", {}, icon("sparkles"), text),
  );
  const win = getCurrentWebviewWindow();

  if (!params.has("persist")) {
    // Aviso avulso (o permanente ainda carregava): fecha sozinho.
    setTimeout(() => win.close(), SHOW_MS);
    root.addEventListener("click", () => win.close());
    return;
  }

  // Aviso permanente: fica oculto e é reaproveitado a cada mensagem.
  let timer = 0;
  const hide = () => { clearTimeout(timer); invoke("hide_inactive"); };
  root.addEventListener("click", hide);
  await win.listen<string>("toast:show", (e) => {
    text.textContent = e.payload;
    clearTimeout(timer);
    timer = window.setTimeout(hide, SHOW_MS);
    invoke("show_inactive");
  });
  await invoke("warm_ready");
}
