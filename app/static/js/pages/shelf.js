import { api } from "../api.js";
import { el, go } from "../main.js";
import { t, applyLanguage } from "../i18n.js";

const CAN = {   // 与 films.js 同一套配色气质（执行时可抽公共模块）；决策 #27 原创命名
  nuanyang400: ["#e8d9b8", "#c96f4a"], qingri100: ["#dce8dd", "#6f9a7a"],
  moji400: ["#161616", "#8a8a8a"],
};

// 素材双轨（C7 Step 0 定稿）：app/static/assets/cans/ 下的预渲染 3D/插画 WebP 存在时
// 优先用 <img>，缺失时回退 CSS 渐变罐——两套并存，素材逐款替换不阻塞开发
function assetFor(roll) {
  if (roll.kind === "imported") return "imported";
  if (CAN[roll.film_id]) return roll.film_id;
  return "custom";
}

function swapIfAsset(node, url, style) {
  const probe = new Image();
  probe.onload = () => {
    const img = el(`<img src="${url}" alt="" style="${style}">`);
    node.replaceChildren(img);
  };
  probe.src = url;
}

function canister(roll, withLeader) {
  const [a, b] = CAN[roll.film_id] || (roll.kind === "imported" ? ["#6b5f4c", "#3a332a"] : ["#8a7f6a", "#4a4238"]);
  const label = roll.kind === "imported" ? t("import") : (roll.film_name || t("filmFallback"));
  const statusText = roll.status === "shooting"
    ? `${t("shootingAt")} ${roll.display}`
    : (roll.kind === "imported" ? t("imported") : t("developed"));
  const box = el(`<div style="display:flex;flex-direction:column;align-items:center;min-width:92px;cursor:pointer">
    ${withLeader ? `<div class="leader" style="width:34px;height:52px;margin-bottom:-6px;z-index:1;position:relative;
      background:#171310;border-radius:0 0 6px 6px;transform:rotate(4deg)">
      <div style="position:absolute;top:6px;bottom:6px;left:4px;right:4px;
        background:repeating-linear-gradient(0deg,transparent 0 5px,rgba(255,255,255,.16) 5px 8px,transparent 8px 13px)"></div>
    </div>` : ""}
    <div class="can" style="width:72px;height:104px;border-radius:12px 12px 9px 9px;position:relative;
      background:linear-gradient(105deg,${a} 0%,${a} 52%,${b} 52%,${b} 70%,${a} 70%);
      box-shadow:3px 6px 14px rgba(0,0,0,.32), inset -10px 0 14px rgba(0,0,0,.28), inset 4px 0 8px rgba(255,255,255,.18)">
      <div style="position:absolute;top:-6px;left:10px;right:10px;height:12px;border-radius:6px;
        background:linear-gradient(#3a3a3a,#191919)"></div>
      <div style="position:absolute;bottom:12px;left:8px;right:8px;text-align:center;
        font-size:11px;letter-spacing:.08em;color:rgba(255,255,255,.92);text-shadow:0 1px 2px rgba(0,0,0,.5)">${label}</div>
    </div>
    <div class="tag" style="margin-top:8px;max-width:100px;text-align:center">${roll.name}</div>
    <div class="tag">${statusText}</div>
  </div>`);   // 卷名/胶卷名为 API 数据，不翻译
  swapIfAsset(box.querySelector(".can"), `/assets/cans/${assetFor(roll)}.webp`,
    "width:88px;height:128px;object-fit:contain;filter:drop-shadow(3px 6px 10px rgba(0,0,0,.35))");
  if (withLeader) swapIfAsset(box.querySelector(".leader"), "/assets/cans/leader.webp",
    "width:40px;height:64px;object-fit:contain;margin-bottom:-8px;z-index:1;position:relative");
  return box;
}

export async function renderShelf(root) {
  const { rolls } = await api.rolls();
  const latestDev = rolls.find((r) => r.status === "developed");   // 最新冲扫卷拉片头
  const page = el(`<div class="page">
    <div class="glass" style="margin:12px;padding:12px;display:flex;justify-content:space-between;align-items:center">
      <strong style="letter-spacing:.3em" data-i18n="shelf">胶卷册</strong>
      <button class="btn" id="back" data-i18n="back">返回</button>
    </div>
    <div style="flex:1;overflow-y:auto;padding:0 18px" id="shelf"></div>
    <div style="padding:14px;display:flex;justify-content:center">
      <button class="btn primary glass" id="import" data-i18n="importRoll">＋ 导入真实胶卷</button>
    </div>
  </div>`);
  root.append(page);
  const shelf = page.querySelector("#shelf");
  for (let row = 0; row * 3 < rolls.length; row++) {
    const line = rolls.slice(row * 3, row * 3 + 3);
    const rowEl = el(`<div style="display:flex;justify-content:space-around;align-items:flex-end;
      padding:18px 4px 0"></div>`);
    for (const r of line) {
      const c = canister(r, latestDev && r.id === latestDev.id);
      // 决策 #30：拍摄中的卷点按 = 继续拍摄，绝不进拉卷页看原片
      c.onclick = () => go(r.status === "shooting" ? `/shoot/film?roll=${r.id}` : `/strip?roll=${r.id}`);
      rowEl.append(c);
    }
    // 木层板
    shelf.append(rowEl, el(`<div style="height:14px;border-radius:3px;margin-top:2px;
      background:linear-gradient(#b08a5e,#8a6742 60%,#6d4f31);
      box-shadow:0 4px 8px rgba(0,0,0,.28)"></div>`));
  }
  if (!rolls.length) shelf.append(el(`<p class="tag" style="text-align:center;margin-top:40px">${t("noRolls")}</p>`));
  page.querySelector("#import").onclick = () => go("/import");
  page.querySelector("#back").onclick = () => go("/");
  applyLanguage(page);
}
