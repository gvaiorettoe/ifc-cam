import { el } from "../main.js";

// 占位：由计划 C 后续 Task 实现（保证骨架路由随时可用）
export function renderProgress(root) {
  root.append(el(`<div class="page" style="align-items:center;justify-content:center">
    <p class="tag">建设中…</p></div>`));
}
