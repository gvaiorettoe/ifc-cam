import { api } from "../api.js";
import { el, go } from "../main.js";
import { t, LANGS } from "../i18n.js";
import { applyTheme, applyGlass } from "../theme.js";
import { locationEnabled, setCaptureLocationEnabled } from "../capture-location.js";

// 主题三模式：跟随系统（默认）/ 奶油胶片（设计稿色）/ 午夜暗房（纯黑）
const THEMES = [
  ["system", "followSystem", "#f8f4e9", "#000000"],
  ["cream", "themeCream", "#f8f4e9", "#b3844a"],
  ["darkroom", "themeDarkroom", "#000000", "#e8b34b"],
];

// 设置标题保持居中，关闭按钮独立放在左侧。
const header = (title) => el(`
  <div style="position:relative;display:flex;justify-content:center;align-items:center;
    padding:18px 18px 10px">
    <h1 style="font-size:20px;font-weight:600">${title}</h1>
    <button aria-label="${t("close")}" data-back style="position:absolute;left:16px;top:12px;
      width:40px;height:40px;border-radius:50%;border:none;cursor:pointer;
      background:color-mix(in srgb, var(--ink) 9%, transparent);color:var(--ink);
      font-size:18px;line-height:1">✕</button>
  </div>`);

const section = (label) => el(`
  <div style="padding:20px 20px 6px"><span class="tag" style="opacity:.55">${label}</span></div>`);

const card = () => el(`
  <div style="margin:0 16px;background:var(--card);border-radius:14px;overflow:visible;position:relative"></div>`);

const row = (inner, withSep = true) => el(`
  <div style="display:flex;align-items:center;justify-content:space-between;gap:10px;min-height:48px;
    padding:11px 16px;${withSep ? "border-top:1px solid var(--hairline);" : ""}">${inner}</div>`);

const chevron = `<span aria-hidden="true" style="color:color-mix(in srgb, var(--ink) 45%, transparent);font-size:18px;line-height:1">⌄</span>`;
const icon = (g) => `<span style="margin-right:12px;font-size:17px;width:24px;text-align:center">${g}</span>`;

// The current row toggles its menu; only one menu may be open at a time.
let openPopup = null;
function popupMenu(anchor, options, current, onPick) {
  if (openPopup?.anchor === anchor) { openPopup.close(); return; }
  openPopup?.close();
  const rect = anchor.getBoundingClientRect();
  const menu = el(`<div class="glass" style="position:fixed;z-index:60;min-width:200px;border-radius:13px;overflow:hidden;
    box-shadow:0 10px 34px rgba(0,0,0,.38)"></div>`);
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
  const onDoc = (e) => {
    if (!menu.contains(e.target) && !anchor.contains(e.target)) close();
  };
  document.addEventListener("pointerdown", onDoc);
  function close() {
    menu.remove();
    document.removeEventListener("pointerdown", onDoc);
    anchor.setAttribute("aria-expanded", "false");
    if (openPopup?.menu === menu) openPopup = null;
  }
  anchor.setAttribute("aria-expanded", "true");
  openPopup = { anchor, menu, close };
}

export function renderSettings(root) {
  openPopup?.close();
  const page = el(`<div class="page" style="overflow-y:auto" id="settings"></div>`);
  root.append(page);
  page.append(header(t("settings")));
  page.querySelector("[data-back]").onclick = () => { openPopup?.close(); go("/"); };

  // —— 外观 ——
  page.append(section(t("appearance")));
  const themeRow = row(`<span style="font-size:15px;display:flex;align-items:center">${icon("◐")}${t("theme")}</span>
    <span style="display:flex;align-items:center;gap:6px">
      <span class="tag" style="opacity:.75" id="themeVal"></span>${chevron}</span>`, false);
  const accentRow = row(`<span style="display:flex;align-items:center">${icon("🎨")}
    <span style="display:flex;flex-direction:column;gap:2px"><span style="font-size:15px">${t("accentColor")}</span>
    <small class="tag" style="opacity:.55;font-size:11px">${t("accentHint")}</small></span></span>
    <input type="color" id="accent" style="width:44px;height:30px;border:none;background:none;cursor:pointer">`);
  const glassRow = row(`<span style="font-size:15px;display:flex;align-items:center">${icon("◌")}${t("glassEffect")}</span>
    <span style="display:flex;align-items:center;gap:6px">
      <span class="tag" style="opacity:.75" id="glassVal"></span>${chevron}</span>`);
  const glassManual = el(`<div class="settings-glass-manual" hidden>
    <div><span>${t("glassClear")}</span><span>${t("glassFrosted")}</span></div>
    <input type="range" min="0" max="100" step="1" aria-label="${t("glassStrength")}"></div>`);
  const glassHint = el(`<p class="settings-glass-hint">${t("glassSystemHint")}</p>`);
  const cardA = card();
  cardA.append(themeRow, glassRow, glassManual, glassHint, accentRow);
  page.append(cardA);

  const paintTheme = () => {
    const key = THEMES.find(([v]) => v === (localStorage.getItem("theme") || "system"))[1];
    themeRow.querySelector("#themeVal").textContent = t(key);
  };
  paintTheme();
  themeRow.style.cursor = "pointer";
  themeRow.setAttribute("role", "button");
  themeRow.setAttribute("tabindex", "0");
  themeRow.setAttribute("aria-expanded", "false");
  themeRow.onclick = () =>
    popupMenu(themeRow, THEMES.map(([v, k]) => [v, t(k)]),
      localStorage.getItem("theme") || "system",
      (v) => { localStorage.setItem("theme", v); applyTheme(); paintTheme(); paintAccent(); });
  themeRow.onkeydown = (event) => {
    if (event.key === "Enter" || event.key === " ") { event.preventDefault(); themeRow.click(); }
  };

  const paintGlass = () => {
    const mode = localStorage.getItem("glassMode") || "system";
    glassRow.querySelector("#glassVal").textContent =
      t(mode === "manual" ? "glassManual" : mode === "off" ? "glassOff" : "followSystem");
    glassManual.hidden = mode !== "manual";
    glassHint.hidden = mode !== "system";
  };
  glassManual.querySelector("input").value = localStorage.getItem("glassStrength") || "48";
  glassManual.querySelector("input").oninput = (event) => {
    localStorage.setItem("glassStrength", event.target.value);
    applyGlass();
  };
  glassRow.style.cursor = "pointer";
  glassRow.setAttribute("role", "button");
  glassRow.setAttribute("tabindex", "0");
  glassRow.setAttribute("aria-expanded", "false");
  glassRow.onclick = () => popupMenu(glassRow, [
    ["system", t("followSystem")], ["manual", t("glassManual")], ["off", t("glassOff")],
  ], localStorage.getItem("glassMode") || "system", (mode) => {
    localStorage.setItem("glassMode", mode);
    applyGlass(); paintGlass();
  });
  glassRow.onkeydown = (event) => {
    if (event.key === "Enter" || event.key === " ") { event.preventDefault(); glassRow.click(); }
  };
  paintGlass();

  const accent = accentRow.querySelector("#accent");
  const paintAccent = () => {
    accent.value = localStorage.getItem("accent")
      || getComputedStyle(document.documentElement).getPropertyValue("--accent").trim();
  };
  paintAccent();
  accent.oninput = () => { localStorage.setItem("accent", accent.value); applyTheme(); };

  // —— 拍摄 ——
  page.append(section(t("cameraSettings")));
  const locationRow = row(`<span style="font-size:15px;display:flex;align-items:center">${icon("◎")}${t("recordLocation")}</span>
    <span style="display:flex;align-items:center;gap:6px">
      <span class="tag" style="opacity:.75" id="locationVal"></span>${chevron}</span>`, false);
  const cardC = card();
  cardC.append(locationRow);
  const lightAdvanceRow = row(`<span style="font-size:15px;flex:1">${t("lightAdvance")}</span>
    <input type="checkbox" class="switch" id="lightAdvance">`);
  cardC.append(lightAdvanceRow);
  // 免过片模式（行为规则后端执行）：开关持久化在服务端 /api/settings
  const freeAdvanceRow = row(`<span style="font-size:15px;flex:1">${t("freeAdvance")}
    <small style="display:block;opacity:.55;font-size:11px;margin-top:2px">${t("freeAdvanceDesc")}</small></span>
    <input type="checkbox" class="switch" id="freeAdvance">`);
  cardC.append(freeAdvanceRow);
  page.append(cardC);
  page.append(el(`<p class="settings-glass-hint">${t("locationSettingsHint")}</p>`));
  const paintLocation = () => {
    locationRow.querySelector("#locationVal").textContent =
      t(locationEnabled() ? "locationOn" : "locationOff");
  };
  locationRow.style.cursor = "pointer";
  locationRow.setAttribute("role", "button");
  locationRow.setAttribute("tabindex", "0");
  locationRow.setAttribute("aria-expanded", "false");
  locationRow.onclick = () => popupMenu(locationRow,
    [["on", t("locationOn")], ["off", t("locationOff")]],
    locationEnabled() ? "on" : "off",
    (value) => { setCaptureLocationEnabled(value === "on"); paintLocation(); });
  locationRow.onkeydown = (event) => {
    if (event.key === "Enter" || event.key === " ") { event.preventDefault(); locationRow.click(); }
  };
  paintLocation();
  const lightAdvance = cardC.querySelector("#lightAdvance");
  lightAdvance.checked = localStorage.getItem("lightAdvance") === "1";
  lightAdvance.onchange = () => localStorage.setItem("lightAdvance", lightAdvance.checked ? "1" : "0");
  const freeAdvance = cardC.querySelector("#freeAdvance");
  api.settings().then((s) => { freeAdvance.checked = !!s.free_advance; });
  freeAdvance.onchange = async () => {
    const s = await api.updateSettings({ free_advance: freeAdvance.checked });
    freeAdvance.checked = !!s.free_advance;
  };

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
  langRow.setAttribute("role", "button");
  langRow.setAttribute("tabindex", "0");
  langRow.setAttribute("aria-expanded", "false");
  langRow.onclick = () =>
    popupMenu(langRow, langOpts, localStorage.getItem("lang") || "system",
      (v) => { localStorage.setItem("lang", v); paintLang(); applyLanguageAll(); });
  langRow.onkeydown = (event) => {
    if (event.key === "Enter" || event.key === " ") { event.preventDefault(); langRow.click(); }
  };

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
    ${t("appName")} · ${t("webPrototype")}</p>`));

  // 语言切换后整页文案即时跟随
  function applyLanguageAll() {
    root.innerHTML = "";
    renderSettings(root);
  }
}
