import { getCurrentWindow } from "@tauri-apps/api/window";
import { h, icon, params } from "../lib";

export function mount(root: HTMLElement) {
  document.body.style.background = "transparent";
  root.append(
    h("style", {}, `
      .toast { margin: 8px; height: calc(100% - 16px); display: flex; align-items: center; gap: 10px;
        padding: 0 16px; border-radius: 14px; background: rgba(28,28,34,.92); color: #fff;
        box-shadow: 0 6px 22px rgba(0,0,0,.35); font-weight: 500; }
      .toast span { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }`),
    h("div.toast", {}, icon("sparkles"), h("span", {}, params.get("msg") ?? "")),
  );
  setTimeout(() => getCurrentWindow().close(), 2600);
  root.addEventListener("click", () => getCurrentWindow().close());
}
