// 暗盒素材双轨（C7 Step 0 定稿）：app/static/assets/cans/ 下的预渲染 WebP 存在时
// 优先用 <img>，缺失时回退 CSS 渐变罐——两套并存，素材逐款替换不阻塞开发。
// 素材由 scripts/cans-render（Three.js 程序化建模，真实 135 暗盒比例）离线渲染。
import { el } from "./main.js";

export const CAN = {   // 决策 #27 原创命名；与渲染管线 scripts/cans-render/harness.html 同色（底色 + 底边油墨条色）
  nuanyang400: ["#efb845", "#2b2118"], qingri100: ["#edf0e7", "#2e6b3f"],
  moji400: ["#181818", "#f0ece2"],
};

export function assetFor(roll) {
  if (roll.kind === "imported") return "imported";
  if (CAN[roll.film_id]) return roll.film_id;
  return "custom";
}

// 罐身素材替换：清掉 CSS 罐的视觉层（背景/顶盖/罐身文字/容器投影），保留 .leader 子节点
// （片头由 swapLeader 单独换；两处 probe 异步完成、顺序任意，互不冲掉对方）
export function swapCan(node, url, imgStyle) {
  const probe = new Image();
  probe.onload = () => {
    [...node.children].forEach((ch) => { if (!ch.classList.contains("leader")) ch.remove(); });
    node.style.background = "none";
    node.style.boxShadow = "none";
    node.style.borderRadius = "0";
    node.style.filter = "none";   // 容器投影作废——素材图自带 drop-shadow，叠用会发闷
    node.prepend(el(`<img src="${url}" alt="" style="${imgStyle}">`));
  };
  probe.src = url;
}

// 片头素材替换：容器样式整体覆盖（CSS 片头的渐变/clip-path/旋转一并作废），内容换图
export function swapLeader(node, url, containerStyle, imgStyle) {
  const probe = new Image();
  probe.onload = () => {
    node.style.cssText = containerStyle;
    node.replaceChildren(el(`<img src="${url}" alt="" style="${imgStyle}">`));
  };
  probe.src = url;
}
