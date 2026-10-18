import { api } from "../api.js";
import { el, go } from "../main.js";
import { applyLanguage } from "../i18n.js";

export function renderHome(root) {
  const page = el(`<div class="page" style="justify-content:center;gap:18px;padding:32px">
    <h1 style="text-align:center;font-weight:500;letter-spacing:.12em" data-i18n="appName">胶片相机</h1>
    <p class="tag" style="text-align:center" data-i18n="slogan">把每一卷，都当成最后一卷</p>
    <button class="btn primary" id="normal" data-i18n="normalMode">普通模式</button>
    <button class="btn" id="film" data-i18n="filmMode">胶片模式</button>
    <button class="btn" id="album" data-i18n="album">相册</button>
    <button class="btn" id="shelf" data-i18n="shelf">胶卷册</button>
    <button class="btn" id="settings" data-i18n="settings">设置</button>
  </div>`);
  page.querySelector("#normal").onclick = () => go("/shoot/normal");
  page.querySelector("#film").onclick = async () => {
    // 有在拍卷直接回拍摄页（技术修正 #9），没有才进选卷页
    const shooting = (await api.rolls()).rolls.find((r) => r.status === "shooting");
    go(shooting ? `/shoot/film?roll=${shooting.id}` : "/films");
  };
  page.querySelector("#album").onclick = () => go("/album");
  page.querySelector("#shelf").onclick = () => go("/shelf");
  page.querySelector("#settings").onclick = () => go("/settings");
  applyLanguage(page);
  root.append(page);
}
