import { api } from "../api.js";
import { el, go } from "../main.js";
import { t, applyLanguage } from "../i18n.js";
import { CAN, assetFor, swapCan, swapLeader } from "../assets.js";

const PAGE_ROLLS = 6;   // 架子视图每页两排（2 单元 × 3 罐），摆满翻页

function canister(roll, withLeader, developing = false) {
  const [a, b] = CAN[roll.film_id] || (roll.kind === "imported" ? ["#8a7a5c", "#f2ead8"] : ["#9a8f78", "#241f16"]);
  const label = roll.kind === "imported" ? t("import") : (roll.film_name || t("filmFallback"));
  // 冲洗中整罐置灰（决策 D6），成色不变、只降饱和与明度
  const canFilter = developing
    ? "grayscale(.85) opacity(.72) drop-shadow(3px 6px 10px rgba(0,0,0,.30))"
    : "drop-shadow(3px 6px 10px rgba(0,0,0,.30))";
  const box = el(`<div style="display:flex;flex-direction:column;align-items:center;position:relative">
    <div class="can cn" style="width:72px;height:104px;filter:${canFilter}">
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

// 列表视图迷你罐（紧凑列表用，同色系气质）
function miniCan(roll) {
  const [a, b] = CAN[roll.film_id] || (roll.kind === "imported" ? ["#8a7a5c", "#f2ead8"] : ["#9a8f78", "#241f16"]);
  return el(`<div style="width:22px;height:38px;border-radius:4px;position:relative;flex:none;
    background:linear-gradient(105deg,${a} 0%,${a} 55%,${b} 55%,${b} 72%,${a} 72%)">
    <div style="position:absolute;top:-3px;left:5px;right:5px;height:4px;border-radius:2px;background:#2a2a2a"></div></div>`);
}

export async function renderShelf(root, params = new URLSearchParams()) {
  const origin = params.get("from") === "shoot/film" ? "shoot/film" : "home";
  let rolls;
  try {
    const response = await api.rolls();
    if (!Array.isArray(response.rolls)) throw new Error("invalid rolls response");
    rolls = response.rolls;
  } catch (error) {
    console.warn("Could not load rolls", error);
    const failed = el(`<div class="page shelf-wall">
      <div class="page-topbar">
        <button class="page-back" aria-label="${t("back")}">‹</button>
        <strong class="page-topbar-title">${t("shelf")}</strong>
      </div>
      <div style="flex:1;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:18px;padding:24px">
        <p class="tag">${t("rollsLoadFailed")}</p>
        <button class="btn primary" id="retry-rolls">${t("retry")}</button>
      </div>
    </div>`);
    root.append(failed);
    failed.querySelector(".page-back").onclick = () => go(origin === "shoot/film" ? "/shoot/film" : "/");
    failed.querySelector("#retry-rolls").onclick = () => {
      root.replaceChildren();
      renderShelf(root, params);
    };
    return;
  }

  // 三标签（决策 D6）：拍摄中 / 已成片（含冲洗中）/ 导入卷——分类只读后端 status 与 kind
  const TABS = [
    ["shooting", (r) => r.status === "shooting"],
    ["developed", (r) => r.status !== "shooting" && r.kind !== "imported"],
    ["imported", (r) => r.kind === "imported"],
  ];
  let tab = localStorage.getItem("shelf.tab")
    || (rolls.some((r) => r.status === "shooting") ? "shooting" : "developed");
  let view = localStorage.getItem("shelf.view") || "shelf";   // shelf 拟物架 ↔ list 紧凑列表
  let query = "";
  let page = 0;
  let pollTimer = null;

  const latestDev = rolls.find((r) => r.status === "developed");   // 最新冲扫卷拉片头
  const totalShots = rolls.reduce((s, r) => s + (r.shot_count || 0), 0);
  const statText = t("rollsStat").replace("{r}", rolls.length).replace("{n}", totalShots);
  const last = rolls[0];
  const lastText = last ? `${last.name} · ${last.status === "shooting"
    ? `${t("shootingAt")} ${last.display}`
    : (last.kind === "imported" ? t("imported") : t("developed"))}` : "";

  const page$ = el(`<div class="page shelf-wall">
    <div class="page-topbar">
      <button class="page-back" id="back" aria-label="${t("back")}">‹</button>
      <strong class="page-topbar-title" data-i18n="shelf">胶卷册</strong>
      <span style="flex:1"></span>
      <button class="btn" id="viewToggle" style="padding:8px 14px;font-size:14px" aria-label="${t("listView")}">☰</button>
    </div>
    <div style="display:flex;gap:8px;align-items:center;padding:2px 16px 8px" id="tabs">
      <button class="btn" data-tab="shooting" style="padding:6px 14px;font-size:13px">${t("tabShooting")}</button>
      <button class="btn" data-tab="developed" style="padding:6px 14px;font-size:13px">${t("tabDeveloped")}</button>
      <button class="btn" data-tab="imported" style="padding:6px 14px;font-size:13px">${t("tabImported")}</button>
    </div>
    <div style="padding:0 16px 8px">
      <input id="q" placeholder="${t("searchRollsPh")}" style="width:100%;border:1px solid var(--hairline);
        background:var(--card);color:var(--ink);border-radius:999px;padding:8px 14px;
        font-family:inherit;font-size:13px;outline:none">
    </div>
    <div style="flex:1;overflow-y:auto;padding:0 18px 18px" id="shelf"></div>
    <div id="pager" style="display:flex;justify-content:center;align-items:center;gap:14px;min-height:24px"></div>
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
  root.append(page$);
  const shelf = page$.querySelector("#shelf");
  const pager = page$.querySelector("#pager");

  const match = (r) => {
    const q = query.trim().toLowerCase();
    return !q || `${r.name} ${r.film_name || ""}`.toLowerCase().includes(q);
  };
  const filtered = () => rolls.filter(TABS.find(([id]) => id === tab)[1]).filter(match);

  const paintTabs = () => page$.querySelectorAll("#tabs [data-tab]").forEach((b) => {
    const on = b.dataset.tab === tab;
    b.style.background = on ? "var(--ink)" : "";
    b.style.color = on ? "var(--bg)" : "";
    b.style.borderColor = on ? "var(--ink)" : "";
  });
  page$.querySelectorAll("#tabs [data-tab]").forEach((b) => (b.onclick = () => {
    tab = b.dataset.tab;
    localStorage.setItem("shelf.tab", tab);
    page = 0;
    paintTabs();
    renderContent();
  }));

  const viewBtn = page$.querySelector("#viewToggle");
  const paintView = () => {
    viewBtn.textContent = view === "shelf" ? "☰" : "▦";
    viewBtn.setAttribute("aria-label", t(view === "shelf" ? "listView" : "shelfView"));
  };
  viewBtn.onclick = () => {
    view = view === "shelf" ? "list" : "shelf";
    localStorage.setItem("shelf.view", view);
    paintView();
    renderContent();
  };

  let qTimer;
  page$.querySelector("#q").oninput = (e) => {
    clearTimeout(qTimer);
    qTimer = setTimeout(() => { query = e.target.value; page = 0; renderContent(); }, 160);
  };

  // 冲洗中进度：进度条原位更新，状态翻篇（完成/失败）才整体重排
  function stopPolling() { clearInterval(pollTimer); pollTimer = null; }
  function startPollingIfNeeded() {
    if (pollTimer || !rolls.some((r) => r.status === "developing")) return;
    pollTimer = setInterval(async () => {
      let fresh;
      try { fresh = (await api.rolls()).rolls; } catch { return; }
      const developingNow = fresh.filter((r) => r.status === "developing");
      const flipped = rolls.some((r) => r.status === "developing"
        && !developingNow.some((f) => f.id === r.id));
      rolls = fresh;
      if (flipped || !developingNow.length) {   // 有卷冲完（或全部完成）：转正常成色，整体重排
        stopPolling();
        renderContent();
        return;
      }
      for (const r of developingNow) {
        const prog = r.develop_progress || { done: 0, total: 1 };
        const bar = page$.querySelector(`[data-prog="${r.id}"]`);
        const text = page$.querySelector(`[data-progtext="${r.id}"]`);
        if (bar) bar.style.width = `${Math.min(100, (prog.done / Math.max(1, prog.total)) * 100)}%`;
        if (text) text.textContent = `${t("developing")} ${prog.done}/${prog.total}`;
      }
    }, 1500);
    window.addEventListener("hashchange", stopPolling, { once: true });
  }

  function jumpOf(r) {
    // 决策 #30：拍摄中的卷点按 = 继续拍摄，绝不进拉卷页看原片
    return () => go(r.status === "shooting" ? `/shoot/film?roll=${r.id}` : `/strip?roll=${r.id}&from=${origin}`);
  }

  function progressCap(r, prog) {
    return el(`<div style="margin:5px auto 2px;width:56px;height:4px;border-radius:2px;
      background:var(--hairline);overflow:hidden">
      <div data-prog="${r.id}" style="height:100%;background:var(--accent);transition:width .4s;
        width:${Math.min(100, (prog.done / Math.max(1, prog.total)) * 100)}%"></div></div>`);
  }

  function renderGrid(list) {
    const pages = Math.ceil(list.length / PAGE_ROLLS);
    page = Math.min(page, pages - 1);
    const slice = list.slice(page * PAGE_ROLLS, (page + 1) * PAGE_ROLLS);
    for (let row = 0; row * 3 < slice.length; row++) {
      const line = slice.slice(row * 3, row * 3 + 3);
      // 一单元 = 罐子行（站上沿）→ 木层板 → 板下铭牌行，同宽格保证垂直对齐
      const unit = el(`<div style="max-width:520px;width:100%;margin:0 auto 8px"></div>`);
      const rowEl = el(`<div style="display:flex;justify-content:space-around;align-items:flex-end;padding-top:22px"></div>`);
      const capRow = el(`<div style="display:flex;justify-content:space-around;align-items:flex-start;
        padding-top:9px;padding-bottom:22px"></div>`);
      for (const r of line) {
        const developing = r.status === "developing";
        const cell = el(`<div style="width:110px;display:flex;justify-content:center;cursor:pointer"></div>`);
        cell.append(canister(r, latestDev && r.id === latestDev.id, developing));
        cell.onclick = jumpOf(r);
        const prog = r.develop_progress || { done: 0, total: r.shot_count || 1 };
        const statusText = r.status === "shooting"
          ? `${t("shootingAt")} ${r.display}`
          : (r.kind === "imported" ? t("imported") : t("developed"));
        const cap = el(`<div style="width:110px;text-align:center;cursor:pointer">
          <div class="tag" style="white-space:nowrap;overflow:hidden;text-overflow:ellipsis;opacity:.85">${r.name}</div>
          ${developing ? "" : `<div class="tag" style="margin-top:3px">${statusText}</div>`}
        </div>`);   // 卷名为 API 数据，不翻译；单行省略，绝不在日期中间换行
        if (developing) {
          cap.append(progressCap(r, prog));
          cap.append(el(`<div class="tag" data-progtext="${r.id}" style="margin-top:3px">
            ${t("developing")} ${prog.done}/${prog.total}</div>`));
        }
        cap.onclick = jumpOf(r);
        rowEl.append(cell);
        capRow.append(cap);
      }
      // 木层板：主题化木色（浅色橡木/深色黑胡桃）+ 板下投影，撑起「架子」的空间层次
      const board = el(`<div style="height:14px;border-radius:3px;
        background:var(--wood);
        box-shadow:0 5px 9px var(--wood-shadow), inset 0 1px 0 rgba(255,255,255,.25)"></div>`);
      unit.append(rowEl, board, capRow);
      shelf.append(unit);
    }
    if (pages > 1) {
      // 页码指示克制：‹ N / M ›
      const mk = (label, delta, disabled) => {
        const b = el(`<button class="bkbtn" style="font-size:22px;opacity:${disabled ? ".25" : "1"}"
          aria-label="${label}">${label}</button>`);
        if (!disabled) b.onclick = () => { page += delta; shelf.innerHTML = ""; pager.innerHTML = ""; renderGrid(list); };
        return b;
      };
      pager.append(
        mk("‹", -1, page === 0),
        el(`<span class="tag">${page + 1} / ${pages}</span>`),
        mk("›", 1, page >= pages - 1));
    }
  }

  function renderList(list) {
    const box = el(`<div style="display:flex;flex-direction:column;gap:8px;padding-top:6px"></div>`);
    for (const r of list) {
      const developing = r.status === "developing";
      const prog = r.develop_progress || { done: 0, total: r.shot_count || 1 };
      const statusText = r.status === "shooting"
        ? `${t("shootingAt")} ${r.display}`
        : developing ? `${t("developing")} ${prog.done}/${prog.total}`
        : (r.kind === "imported" ? t("imported") : t("developed"));
      const row = el(`<div class="glass" style="display:flex;align-items:center;gap:12px;
        padding:10px 12px;cursor:pointer;${developing ? "filter:grayscale(.7) opacity(.75)" : ""}">
        <div style="flex:1;min-width:0">
          <div style="font-size:14px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${r.name}</div>
          <div class="tag" style="margin-top:3px">${r.film_name || (r.kind === "imported" ? t("importedRoll") : "")}
            · ${statusText} · ${t("photosCount").replace("{n}", r.shot_count)}</div>
        </div>
        <span style="color:color-mix(in srgb, var(--ink) 35%, transparent)">›</span>
      </div>`);
      row.prepend(miniCan(r));
      row.onclick = jumpOf(r);
      box.append(row);
    }
    shelf.append(box);
  }

  function renderContent() {
    shelf.innerHTML = "";
    pager.innerHTML = "";
    const list = filtered();
    if (!list.length) {
      const key = query.trim() ? "noSearchResult"
        : tab === "shooting" ? "noShootingRolls"
        : tab === "imported" ? "noImportedRolls" : "noDevelopedRolls";
      shelf.append(el(`<p class="tag" style="text-align:center;margin-top:40px">${t(key)}</p>`));
    } else if (view === "list") renderList(list);
    else renderGrid(list);
    startPollingIfNeeded();
  }

  page$.querySelector("#import").onclick = () => go("/import");
  page$.querySelector("#back").onclick = () => {
    const active = rolls.find((r) => r.status === "shooting");
    go(origin === "shoot/film" && active ? `/shoot/film?roll=${active.id}` : "/");
  };
  paintTabs();
  paintView();
  renderContent();
  applyLanguage(page$);
}
