import { api } from "../api.js";
import { el, go } from "../main.js";

export function renderProgress(root, params) {
  const rollId = params.get("roll"), taskId = params.get("task");
  const page = el(`<div class="page" style="align-items:center;justify-content:center;gap:18px;padding:32px">
    <h2 style="font-weight:500;letter-spacing:.3em">冲扫中</h2>
    <p class="tag" id="pct">0 / 0</p>
    <div style="width:70%;height:6px;background:var(--hairline);border-radius:3px">
      <div id="bar" style="height:100%;width:0;background:var(--accent);border-radius:3px;transition:width .3s"></div>
    </div>
    <p class="tag">真实处理进度，不做人为延时</p>
  </div>`);
  root.append(page);
  const timer = setInterval(async () => {
    try {
      const t = await api.task(taskId);
      page.querySelector("#pct").textContent = `${t.done_count} / ${t.total}`;
      page.querySelector("#bar").style.width = t.total ? `${(t.done_count / t.total) * 100}%` : "0";
      if (t.status === "done") {
        clearInterval(timer);
        navigator.vibrate?.([50, 60, 90]);       // 成功震动（§5.4）
        go(`/strip?roll=${rollId}`);
      } else if (t.status === "failed") {
        clearInterval(timer);
        alert(`冲扫失败：${t.error}（原图都在，可重试）`);
      }
    } catch { /* 网络抖动，下一轮再试 */ }
  }, 600);
}
