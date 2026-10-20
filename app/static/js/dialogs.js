import { t } from "./i18n.js";

// Shared, non-blocking glass sheet. Text from APIs is always rendered as text.
export function openDialog({ title, message = "", cancel = t("cancel"), onClose = () => {} } = {}) {
  const previous = document.activeElement;
  const backdrop = document.createElement("div");
  backdrop.className = "ifc-dialog-backdrop";
  backdrop.innerHTML = `<section class="ifc-dialog" role="dialog" aria-modal="true" tabindex="-1">
    <div class="ifc-dialog-main ifc-glass-surface"><header><h2></h2><p></p></header>
    <div class="ifc-dialog-body"></div><div class="ifc-dialog-actions"></div></div>
    <button class="ifc-dialog-cancel ifc-glass-surface" type="button"></button></section>`;
  const panel = backdrop.querySelector("section");
  panel.setAttribute("aria-label", title || t("noticeTitle"));
  panel.querySelector("h2").textContent = title || t("noticeTitle");
  panel.querySelector("header p").textContent = message;
  panel.querySelector("header p").hidden = !message;
  const cancelButton = panel.querySelector(".ifc-dialog-cancel");
  cancelButton.textContent = cancel;
  cancelButton.hidden = !cancel;
  let busy = false, closed = false;
  function close(force = false) {
    if (closed || (busy && !force)) return;
    closed = true;
    window.removeEventListener("hashchange", leave);
    document.removeEventListener("keydown", keydown, true);
    backdrop.remove();
    if (previous?.isConnected) previous.focus({ preventScroll: true });
    onClose();
  }
  const leave = () => close(true);
  function keydown(e) {
    if ([...document.querySelectorAll(".ifc-dialog-backdrop")].at(-1) !== backdrop) return;
    if (e.key === "Escape") { e.preventDefault(); e.stopImmediatePropagation(); close(); }
    if (e.key === "Tab") {
      const items = [...panel.querySelectorAll("button,input,textarea,select,a[href]")].filter(n => !n.disabled && !n.hidden && n.getClientRects().length);
      const first = items[0], last = items.at(-1);
      if (!first) { e.preventDefault(); panel.focus(); }
      else if (e.shiftKey && (document.activeElement === first || document.activeElement === panel)) { e.preventDefault(); last.focus(); }
      else if (!e.shiftKey && (document.activeElement === last || document.activeElement === panel)) { e.preventDefault(); first.focus(); }
    }
  }
  cancelButton.onclick = () => close();
  backdrop.onclick = e => { if (e.target === backdrop) close(); };
  document.addEventListener("keydown", keydown, true);
  // Use capture consistently for removal too.
  window.addEventListener("hashchange", leave);
  document.body.append(backdrop);
  queueMicrotask(() => panel.focus({ preventScroll: true }));
  const body = panel.querySelector(".ifc-dialog-body");
  function setBusy(value) {
    busy = value;
    panel.setAttribute("aria-busy", String(value));
    panel.querySelectorAll("button,input,textarea,select").forEach(n => { n.disabled = value; });
  }
  function action(label, run, { destructive = false } = {}) {
    const button = document.createElement("button");
    button.type = "button"; button.className = "ifc-dialog-action";
    button.classList.toggle("destructive", destructive); button.textContent = label;
    button.onclick = async () => {
      if (busy) return;
      setBusy(true);
      try { await run(); } catch (error) { await showAlert(error.message); }
      finally { if (!closed) setBusy(false); }
    };
    panel.querySelector(".ifc-dialog-actions").append(button);
    return button;
  }
  return { backdrop, panel, body, close, setBusy, action };
}
export function showAlert(message) {
  return new Promise(resolve => openDialog({ title: t("noticeTitle"), message: String(message), cancel: t("done"), onClose: resolve }));
}
export function showPrompt(title, value = "") {
  return new Promise(resolve => {
    let result = null;
    const dialog = openDialog({ title, onClose: () => resolve(result) });
    const input = document.createElement("textarea");
    input.className = "ifc-text-input"; input.value = value; input.setAttribute("aria-label", title);
    dialog.body.append(input);
    dialog.action(t("done"), () => { result = input.value; dialog.close(true); });
    queueMicrotask(() => input.focus());
  });
}
