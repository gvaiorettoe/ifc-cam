import { el, go } from "../main.js";
import { t, LANGS } from "../i18n.js";
import { applyTheme } from "../theme.js";

// 主题三模式：跟随系统（默认）/ 奶油胶片（设计稿色）/ 午夜暗房（纯黑）
const THEMES = [
  ["system", "followSystem", "#f8f4e9", "#000000"],
  ["cream", "themeCream", "#f8f4e9", "#b3844a"],
  ["darkroom", "themeDarkroom", "#000000", "#e8b34b"],
];

// filmer/iOS 设置版式：居中标题 + 右上圆形 X
const header = (title) => el(`
  <div style="position:relative;display:flex;justify-content:center;align-items:center;
    padding:18px 18px 10px">
    <h1 style="font-size:20px;font-weight:600">${title}</h1>
    <button aria-label="close" data-back style="position:absolute;right:16px;top:14px;
      width:32px;height:32px;border-radius:50%;border:none;cursor:pointer;
      background:color-mix(in srgb, var(--ink) 9%, transparent);color:var(--ink);
      font-size:15px;line-height:1">✕</button>
  </div>`);

const section = (label) => el(`
  <div style="padding:20px 20px 6px"><span class="tag" style="opacity:.55">${label}</span></div>`);

const card = () => el(`
  <div style="margin:0 16px;background:var(--card);border-radius:14px;overflow:visible;position:relative"></div>`);

const row = (inner, withSep = true) => el(`
  <div style="display:flex;align-items:center;justify-content:space-between;gap:10px;min-height:48px;
    padding:11px 16px;${withSep ? "border-top:1px solid var(--hairline);" : ""}">${inner}</div>`);

const chevron = `<span style="color:color-mix(in srgb, var(--ink) 35%, transparent);font-size:15px">⇅</span>`;
const icon = (g) => `<span style="margin-right:12px;font-size:17px;width:24px;text-align:center">${g}</span>`;

// 行内浮出菜单（UIMenu 式）：锚定在行下方，✓ 标当前项，点外关闭
function popupMenu(anchor, options, current, onPick) {
  const rect = anchor.getBoundingClientRect();
  const menu = el(`<div style="position:fixed;z-index:60;min-width:200px;border-radius:13px;overflow:hidden;
    background:color-mix(in srgb, var(--card) 88%, transparent);backdrop-filter:blur(24px) saturate(1.5);
    -webkit-backdrop-filter:blur(24px) saturate(1.5);
    box-shadow:0 10px 34px rgba(0,0,0,.38), inset 0 0 0 1px color-mix(in srgb, var(--hairline) 65%, transparent)"></div>`);
  options.forEach(([value, label], i) => {
    const it = el(`<div style="display:flex;align-items:center;gap:8px;padding:11px 16px;font-size:15px;
      cursor:pointer;${i ? "border-top:1px solid color-mix(in srgb, var(--hairline) 55%, transparent);" : ""}">
      <span style="width:18px;color:var(--accent);flex:none">${value === current ? "✓" : ""}</span>
      <span>${label}</span></div>`);
    it.onclick = (e) => { e.stopPropagation(); close(); onPick(value); };
    menu.append(it);
  });
  document.body.append(menu);
  const mw = menu.offsetWidth;
  menu.style.top = `${rect.bottom + 6}px`;
  menu.style.left = `${Math.max(12, Math.min(rect.right - mw, window.innerWidth - mw - 12))}px`;
  const onDoc = (e) => { if (!menu.contains(e.target)) close(); };
  setTimeout(() => document.addEventListener("click", onDoc), 0);
  function close() { menu.remove(); document.removeEventListener("click", onDoc); }
}

export function renderSettings(root) {
  const page = el(`<div class="page" style="overflow-y:auto" id="settings"></div>`);
  root.append(page);
  page.append(header(t("settings")));
  page.querySelector("[data-back]").onclick = () => go("/");

  // —— 外观 ——
  page.append(section(t("appearance")));
  const themeRow = row(`<span style="font-size:15px;display:flex;align-items:center">${icon("◐")}${t("theme")}</span>
    <span style="display:flex;align-items:center;gap:6px">
      <span class="tag" style="opacity:.75" id="themeVal"></span>${chevron}</span>`, false);
  const accentRow = row(`<span style="font-size:15px;display:flex;align-items:center">${icon("🎨")}${t("accentColor")}</span>
    <input type="color" id="accent" style="width:44px;height:30px;border:none;background:none;cursor:pointer">`);
  const cardA = card();
  cardA.append(themeRow, accentRow);
  page.append(cardA);

  const paintTheme = () => {
    const key = THEMES.find(([v]) => v === (localStorage.getItem("theme") || "system"))[1];
    themeRow.querySelector("#themeVal").textContent = t(key);
  };
  paintTheme();
  themeRow.style.cursor = "pointer";
  themeRow.onclick = () =>
    popupMenu(themeRow, THEMES.map(([v, k]) => [v, t(k)]),
      localStorage.getItem("theme") || "system",
      (v) => { localStorage.setItem("theme", v); applyTheme(); paintTheme(); });

  const accent = accentRow.querySelector("#accent");
  accent.value = localStorage.getItem("accent")
    || getComputedStyle(document.documentElement).getPropertyValue("--accent").trim();
  accent.oninput = () => { localStorage.setItem("accent", accent.value); applyTheme(); };

  // —— 语言 ——
  page.append(section(t("language")));
  const langRow = row(`<span style="font-size:15px;display:flex;align-items:center">${icon("🌐")}${t("language")}</span>
    <span style="display:flex;align-items:center;gap:6px">
      <span class="tag" style="opacity:.75" id="langVal"></span>${chevron}</span>`, false);
  const cardL = card();
  cardL.append(langRow);
  page.append(cardL);

  const paintLang = () => {
    const pref = localStorage.getItem("lang") || "system";
    langRow.querySelector("#langVal").textContent = pref === "system" ? t("followSystem") : LANGS[pref];
  };
  paintLang();
  const langOpts = [["system", t("followSystem")],
    ...Object.entries(LANGS).filter(([k]) => k !== "system").map(([k, n]) => [k, n])];
  langRow.style.cursor = "pointer";
  langRow.onclick = () =>
    popupMenu(langRow, langOpts, localStorage.getItem("lang") || "system",
      (v) => { localStorage.setItem("lang", v); paintLang(); applyLanguageAll(); });

  // —— 存储 ——
  page.append(section(t("storage")));
  const cardS = card();
  cardS.append(
    row(`<span style="font-size:15px;flex:1;display:flex;align-items:center">${icon("🖼")}${t("saveToSystem")}</span>
         <input type="checkbox" class="switch" id="saveSys">`, false),
    row(`<span style="display:flex;align-items:flex-start">${icon("☁️")}
      <span class="tag" style="opacity:.6;line-height:1.7">${t("cloudNote")}</span></span>`),
  );
  const sw = cardS.querySelector("#saveSys");
  sw.checked = localStorage.getItem("saveToSystem") === "1";
  sw.onchange = () => localStorage.setItem("saveToSystem", sw.checked ? "1" : "0");
  page.append(cardS);

  page.append(el(`<p class="tag" style="text-align:center;opacity:.45;padding:26px 0 20px">
    ${t("appName")} · Web 原型</p>`));

  // 语言切换后整页文案即时跟随
  function applyLanguageAll() {
    root.innerHTML = "";
    renderSettings(root);
  }
}
