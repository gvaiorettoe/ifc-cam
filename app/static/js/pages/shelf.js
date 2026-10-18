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
  const box = el(`<div style="display:flex;flex-direction:column;align-items:center">
    <div class="can" style="width:72px;height:104px;border-radius:12px 12px 9px 9px;position:relative;
      background:linear-gradient(105deg,${a} 0%,${a} 52%,${b} 52%,${b} 70%,${a} 70%);
      box-shadow:3px 6px 14px rgba(0,0,0,.32), inset -10px 0 14px rgba(0,0,0,.28), inset 4px 0 8px rgba(255,255,255,.18)">
      <div style="position:absolute;top:-6px;left:10px;right:10px;height:12px;border-radius:6px;
        background:linear-gradient(#3a3a3a,#191919)"></div>
      ${withLeader ? `
      <div style="position:absolute;right:9px;top:12px;bottom:12px;width:5px;border-radius:2px;
        background:linear-gradient(90deg,#0d0b09,#241f1a 55%,#0d0b09);box-shadow:inset 0 0 2px #000"></div>
      <div class="leader" style="position:absolute;left:calc(100% - 12px);top:18px;width:66px;height:64px;z-index:2;
        background:linear-gradient(180deg,#231e19,#171310 60%,#100d0a);border-radius:2px 3px 3px 2px;
        transform:rotate(6deg);transform-origin:left center;
        clip-path:polygon(0 0,78% 0,100% 26%,100% 74%,78% 100%,0 100%);
        box-shadow:2px 3px 6px rgba(0,0,0,.4)">
        <div style="position:absolute;top:6px;left:7px;right:16px;height:8px;
          background:repeating-linear-gradient(90deg,rgba(232,226,214,.85) 0 7px,transparent 7px 13px)"></div>
        <div style="position:absolute;bottom:6px;left:7px;right:16px;height:8px;
          background:repeating-linear-gradient(90deg,rgba(232,226,214,.85) 0 7px,transparent 7px 13px)"></div>
      </div>` : ""}
      <div style="position:absolute;bottom:12px;left:8px;right:8px;text-align:center;
        font-size:11px;letter-spacing:.08em;color:rgba(255,255,255,.92);text-shadow:0 1px 2px rgba(0,0,0,.5)">${label}</div>
    </div>
  </div>`);   // 胶卷名为 API 数据，不翻译
  swapIfAsset(box.querySelector(".can"), `/assets/cans/${assetFor(roll)}.webp`,
    "width:88px;height:128px;object-fit:contain;filter:drop-shadow(3px 6px 10px rgba(0,0,0,.35))");
  if (withLeader) swapIfAsset(box.querySelector(".leader"), "/assets/cans/leader.webp",
    "position:absolute;left:calc(100% - 10px);top:14%;width:78px;height:auto;object-fit:contain;z-index:2");
  return box;
}

export async function renderShelf(root) {
  const { rolls } = await api.rolls();
  const latestDev = rolls.find((r) => r.status === "developed");   // 最新冲扫卷拉片头
  const page = el(`<div class="page shelf-wall">
    <div class="glass" style="margin:12px;padding:12px;display:flex;justify-content:space-between;align-items:center">
      <strong style="letter-spacing:.3em" data-i18n="shelf">胶卷册</strong>
      <button class="btn" id="back" data-i18n="back">返回</button>
    </div>
    <div style="flex:1;overflow-y:auto;padding:0 18px 26px" id="shelf"></div>
    <div style="padding:14px;display:flex;justify-content:center">
      <button class="btn primary glass" id="import" data-i18n="importRoll">＋ 导入真实胶卷</button>
    </div>
  </div>`);
  root.append(page);
  const shelf = page.querySelector("#shelf");
  for (let row = 0; row * 3 < rolls.length; row++) {
    const line = rolls.slice(row * 3, row * 3 + 3);
    // 一单元 = 罐子行（站上沿）→ 木层板 → 板下铭牌行，同宽格保证垂直对齐
    const unit = el(`<div style="max-width:520px;width:100%;margin:0 auto 8px"></div>`);
    const rowEl = el(`<div style="display:flex;justify-content:space-around;align-items:flex-end;padding-top:22px"></div>`);
    const capRow = el(`<div style="display:flex;justify-content:space-around;align-items:flex-start;
      padding-top:9px;padding-bottom:22px"></div>`);
    for (const r of line) {
      // 决策 #30：拍摄中的卷点按 = 继续拍摄，绝不进拉卷页看原片
      const jump = () => go(r.status === "shooting" ? `/shoot/film?roll=${r.id}` : `/strip?roll=${r.id}`);
      const cell = el(`<div style="width:110px;display:flex;justify-content:center;cursor:pointer"></div>`);
      cell.append(canister(r, latestDev && r.id === latestDev.id));
      cell.onclick = jump;
      const statusText = r.status === "shooting"
        ? `${t("shootingAt")} ${r.display}`
        : (r.kind === "imported" ? t("imported") : t("developed"));
      const cap = el(`<div style="width:110px;text-align:center;cursor:pointer">
        <div class="tag" style="white-space:nowrap;overflow:hidden;text-overflow:ellipsis;opacity:.85">${r.name}</div>
        <div class="tag" style="margin-top:3px">${statusText}</div>
      </div>`);   // 卷名为 API 数据，不翻译；单行省略，绝不在日期中间换行
      cap.onclick = jump;
      rowEl.append(cell);
      capRow.append(cap);
    }
    // 木层板：上沿高光 + 板下投影，撑起「架子」的空间层次
    const board = el(`<div style="height:14px;border-radius:3px;
      background:linear-gradient(#b08a5e,#8a6742 60%,#6d4f31);
      box-shadow:0 5px 9px rgba(0,0,0,.30), inset 0 1px 0 rgba(255,255,255,.25)"></div>`);
    unit.append(rowEl, board, capRow);
    shelf.append(unit);
  }
  if (!rolls.length) shelf.append(el(`<p class="tag" style="text-align:center;margin-top:40px">${t("noRolls")}</p>`));
  page.querySelector("#import").onclick = () => go("/import");
  page.querySelector("#back").onclick = () => go("/");
  applyLanguage(page);
}
