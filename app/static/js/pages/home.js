import { el, go } from "../main.js";

export function renderHome(root) {
  const page = el(`<div class="page" style="justify-content:center;gap:18px;padding:32px">
    <h1 style="text-align:center;font-weight:500;letter-spacing:.3em">胶片相机</h1>
    <p class="tag" style="text-align:center">把每一卷，都当成最后一卷</p>
    <button class="btn primary" id="normal">普通模式</button>
    <button class="btn" id="film">胶片模式</button>
    <button class="btn" id="album">相册</button>
    <button class="btn" id="shelf">胶卷册</button>
    <button class="btn" id="settings">设置</button>
  </div>`);
  page.querySelector("#normal").onclick = () => go("/shoot/normal");
  page.querySelector("#film").onclick = () => go("/films");
  page.querySelector("#album").onclick = () => go("/album");
  page.querySelector("#shelf").onclick = () => go("/shelf");
  page.querySelector("#settings").onclick = () => go("/settings");
  root.append(page);
}
