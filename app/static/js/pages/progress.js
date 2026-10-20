import { showAlert as alert } from "../dialogs.js";
import { api } from "../api.js";
import { el, go } from "../main.js";
import { t, applyLanguage } from "../i18n.js";
import { success } from "../sound.js";

export function renderProgress(root, params) {
  const rollId = params.get("roll"), taskId = params.get("task");
  const page = el(`<div class="page" style="align-items:center;justify-content:center;gap:18px;padding:32px">
    <h2 style="font-weight:500;letter-spacing:.08em" data-i18n="developing">冲扫中</h2>
    <p class="tag" id="pct">0 / 0</p>
    <div style="width:70%;height:6px;background:var(--hairline);border-radius:3px">
      <div id="bar" style="height:100%;width:0;background:var(--accent);border-radius:3px;transition:width .3s"></div>
    </div>
    <p class="tag" data-i18n="developNote">真实处理进度，不做人为延时</p>
  </div>`);
  root.append(page);
  let polling = false;
  const timer = setInterval(async () => {
    if (!page.isConnected) { clearInterval(timer); return; }
    if (polling) return;
    polling = true;
    try {
      const t2 = await api.task(taskId);
      if (!page.isConnected) return;
      page.querySelector("#pct").textContent = `${t2.done_count} / ${t2.total}`;
      page.querySelector("#bar").style.width = t2.total ? `${(t2.done_count / t2.total) * 100}%` : "0";
      if (t2.status === "done") {
        clearInterval(timer);
        navigator.vibrate?.([50, 60, 90]);       // 成功震动（§5.4）
        success();                               // 双音上扬
        go(`/strip?roll=${rollId}`);
      } else if (t2.status === "failed") {
        clearInterval(timer);
        await alert(t("developFailed").replace("{err}", t2.error));
      }
    } catch { /* 网络抖动，下一轮再试 */ }
    finally { polling = false; }
  }, 600);
  window.addEventListener("hashchange", () => clearInterval(timer), { once: true });
  applyLanguage(page);
}
