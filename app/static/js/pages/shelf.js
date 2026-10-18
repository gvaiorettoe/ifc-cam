import { api } from "../api.js";
import { el, go } from "../main.js";
import { t, applyLanguage } from "../i18n.js";
import { CAN, assetFor, swapCan, swapLeader } from "../assets.js";

function canister(roll, withLeader) {
  const [a, b] = CAN[roll.film_id] || (roll.kind === "imported" ? ["#6b5f4c", "#3a332a"] : ["#8a7f6a", "#4a4238"]);
  const label = roll.kind === "imported" ? t("import") : (roll.film_name || t("filmFallback"));
  const box = el(`<div style="display:flex;flex-direction:column;align-items:center;position:relative">
    <div class="can cn" style="width:72px;height:104px;filter:drop-shadow(3px 6px 10px rgba(0,0,0,.30))">
      <div class="spool"></div>
      <div class="capm t"></div>
      <div class="cbody" style="background:${a}">
        <div class="band" style="background:${b}"></div>
        <div class="dx"></div>
        <div class="cshade"></div>
        <div class="clabel">${label}</div>
      </div>
      <div class="capm b"></div>
      ${withLeader ? `
      <div style="position:absolute;right:9px;top:12px;bottom:12px;width:5px;border-radius:2px;z-index:2;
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
    </div>
    <div style="position:absolute;bottom:-6px;left:50%;transform:translateX(-50%);width:64px;height:9px;
      border-radius:50%;background:radial-gradient(ellipse at center,rgba(0,0,0,.32),transparent 68%)"></div>
  </div>`);   // 胶卷名为 API 数据，不翻译；罐底椭圆接地阴影绝对定位压板面，不抬高罐身
  swapCan(box.querySelector(".can"), `/assets/cans/${assetFor(roll)}.webp`,
    "width:100%;height:100%;object-fit:contain;filter:drop-shadow(3px 6px 10px rgba(0,0,0,.35))");
  if (withLeader) swapLeader(box.querySelector(".leader"), "/assets/cans/leader.webp",
    "position:absolute;left:calc(100% - 16px);top:15%;width:54px;z-index:2",
    "width:100%;height:auto;display:block;filter:drop-shadow(2px 3px 5px rgba(0,0,0,.4))");
  return box;
}

export async function renderShelf(root) {
  const { rolls } = await api.rolls();
  const latestDev = rolls.find((r) => r.status === "developed");   // 最新冲扫卷拉片头
  const totalShots = rolls.reduce((s, r) => s + (r.shot_count || 0), 0);
  const statText = t("rollsStat").replace("{r}", rolls.length).replace("{n}", totalShots);
  const last = rolls[0];   // 列表首条为最新卷
  const lastText = last ? `${last.name} · ${last.status === "shooting"
    ? `${t("shootingAt")} ${last.display}`
    : (last.kind === "imported" ? t("imported") : t("developed"))}` : "";
  // 参考UI定稿：顶栏只留标题与返回；统计与最新卷并入底部毛玻璃卡 + 深色导入按钮
  const page = el(`<div class="page shelf-wall">
    <div class="glass" style="margin:12px;padding:12px;display:flex;justify-content:space-between;align-items:center">
      <strong style="letter-spacing:.08em" data-i18n="shelf">胶卷册</strong>
      <button class="btn" id="back" data-i18n="back">返回</button>
    </div>
    <div style="flex:1;overflow-y:auto;padding:0 18px 26px" id="shelf"></div>
    <div style="padding:10px 12px 14px">
      <div class="glass" style="border-radius:18px;padding:13px 10px 13px 16px;display:flex;
        align-items:center;justify-content:space-between;gap:10px">
        <div style="min-width:0">
          <div style="font-size:14px;letter-spacing:.05em">${statText}</div>
          ${lastText ? `<div class="tag" style="margin-top:4px;white-space:nowrap;
            overflow:hidden;text-overflow:ellipsis">${lastText}</div>` : ""}
        </div>
        <button class="btn" id="import" style="background:var(--ink);color:var(--bg);
          border-color:var(--ink);white-space:nowrap;padding:10px 18px" data-i18n="importRoll">＋ 导入真实胶卷</button>
      </div>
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
