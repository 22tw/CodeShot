import { getCurrentWindow, LogicalSize } from "@tauri-apps/api/window";
import { h, icon, invoke, params } from "../lib";

export async function mount(root: HTMLElement) {
  const id = params.get("id")!;
  const win = getCurrentWindow();
  const img = h("img", { src: await invoke<string>("read_image_b64", { id }), draggable: false });
  await img.decode().catch(() => undefined);
  root.append(
    h("style", {}, `
      body { background: #000; }
      .pin { position: relative; height: 100%; overflow: hidden; border-radius: 8px; }
      .pin img { width: 100%; height: 100%; object-fit: contain; display: block; pointer-events: none; }
      .close { position: absolute; top: 6px; right: 6px; width: 26px; height: 26px; border-radius: 50%; border: 0;
        background: rgba(0,0,0,.6); color: #fff; display: grid; place-items: center; opacity: 0; transition: opacity .15s; cursor: pointer; }
      .pin:hover .close { opacity: 1; }`),
    h("div.pin", { "data-tauri-drag-region": "", ondblclick: () => invoke("item_action", { id, action: "editor" }) },
      img,
      h("button.close", { onclick: () => win.close(), title: "Fechar" }, icon("x", 14)),
    ),
  );
  addEventListener("keydown", (e) => {
    if (e.key === "Escape") win.close();
    if (e.key === "c" && e.ctrlKey) invoke("item_action", { id, action: "copy" });
  });
  addEventListener("wheel", async (e) => {
    const f = e.deltaY < 0 ? 1.08 : 1 / 1.08;
    const w = Math.max(80, Math.round(innerWidth * f));
    const hgt = Math.max(60, Math.round(innerHeight * f));
    await win.setSize(new LogicalSize(w, hgt));
  }, { passive: true });
  await invoke("show_focused");
}
