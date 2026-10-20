// 胶卷盒使用可随语言与容量变化的 DOM/CSS；旧 WebP 素材留在 assets/cans/ 作设计参考。
import { el } from "./main.js";

export const CAN = {   // 决策 #27 原创命名；与渲染管线 scripts/cans-render/harness.html 同色（底色 + 底边油墨条色）
  nuanyang400: ["#efb845", "#2b2118"], qingri100: ["#edf0e7", "#2e6b3f"],
  moji400: ["#181818", "#f0ece2"],
};

// G2：文字独立于罐体材质层，便于五语言与用户自定义名称使用同一素材。
export function createCan({ filmId, name = "", iso, capacity = 36, imported = false, blank = false, size = "shelf" }) {
  const [base, ink] = CAN[filmId] || (imported ? ["#8a7a5c", "#f2ead8"] : ["#9a8f78", "#241f16"]);
  const can = el(`<div class="film-can film-can-${size}${blank ? " film-can-blank" : ""}" aria-hidden="true" style="--can-base:${base};--can-ink:${ink}">
    <span class="film-can-spindle"></span><span class="film-can-cap film-can-cap-top"></span>
    <span class="film-can-body"><span class="film-can-paper">
      <span class="film-can-edition"></span><span class="film-can-name"></span>
      <span class="film-can-rule"></span><span class="film-can-iso"></span>
      <span class="film-can-format">135 · 35mm</span>
    </span></span><span class="film-can-cap film-can-cap-bottom"></span></div>`);
  if (blank) return can;
  can.querySelector(".film-can-name").textContent = iso == null ? name
    : name.replace(new RegExp(`\\s+${iso}$`), "");
  can.querySelector(".film-can-edition").textContent = `FRAME / ${capacity}`;
  can.querySelector(".film-can-iso").textContent = iso == null ? "135" : `ISO ${iso}`;
  return can;
}
