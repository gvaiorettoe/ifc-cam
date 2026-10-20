import { api } from "../api.js";
import { el, go } from "../main.js";
import { t, LANGS, applyLanguage } from "../i18n.js";
import { applyTheme, applyGlass, ACCENTS, selectedAccent } from "../theme.js";
import { locationEnabled, locationPermissionState, prepareCaptureLocation, setCaptureLocationEnabled } from "../capture-location.js";

// 主题三模式：跟随系统（默认）/ 奶油胶片（设计稿色）/ 午夜暗房（纯黑）
const THEMES = [
  ["system", "followSystem"],
  ["cream", "themeCream"],
  ["darkroom", "themeDarkroom"],
];

// 设置标题保持居中，关闭按钮独立放在左侧。
const header = (title) => el(`
  <div style="position:relative;display:flex;justify-content:center;align-items:center;
    padding:18px 18px 10px">
    <h1 style="font-size:20px;font-weight:600">${title}</h1>
    <button aria-label="${t("close")}" data-back style="position:absolute;left:16px;top:10px;
      width:44px;height:44px;border-radius:50%;border:none;cursor:pointer;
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
const SETTINGS_ICONS = {
  theme: '<circle cx="12" cy="12" r="8"/><path d="M12 4a8 8 0 0 1 0 16z"/>',
  accent: '<circle cx="12" cy="12" r="8"/><circle cx="9" cy="8" r="1"/><circle cx="15" cy="9" r="1"/><circle cx="8" cy="14" r="1"/><path d="M15 16a2 2 0 1 0 0 4"/>',
  glass: '<rect x="4" y="4" width="16" height="16" rx="4"/><path d="M4 12h16"/>',
  location: '<circle cx="12" cy="10" r="2.5"/><path d="M19 10c0 5-7 11-7 11S5 15 5 10a7 7 0 1 1 14 0z"/>',
  language: '<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c3 3 3 15 0 18M12 3c-3 3-3 15 0 18"/>',
  photos: '<rect x="4" y="5" width="16" height="14" rx="2"/><circle cx="9" cy="10" r="1"/><path d="m5 17 5-5 3 3 2-2 4 4"/>',
  cloud: '<path d="M7 18h11a4 4 0 0 0 .2-8A6 6 0 0 0 6.8 9 4.5 4.5 0 0 0 7 18z"/>',
};
const icon = (name) => `<span aria-hidden="true" style="margin-right:12px;width:24px;flex:none;display:grid;place-items:center">
  <svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.65"
    stroke-linecap="round" stroke-linejoin="round">${SETTINGS_ICONS[name]}</svg></span>`;

// The current row toggles its menu; only one menu may be open at a time.
let openPopup = null;
function popupMenu(anchor, options, current, onPick) {
  if (openPopup?.anchor === anchor) { openPopup.close(); return; }
  openPopup?.close();
  const rect = anchor.getBoundingClientRect();
  const menu = el(`<div class="glass ifc-glass-surface" style="position:fixed;z-index:60;min-width:200px;border-radius:13px;overflow:hidden;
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
  // C1：按上下剩余空间择向弹出；空间不足时限制最大高度、菜单内部滚动
  const gap = 6, edge = 12;
  const spaceBelow = window.innerHeight - rect.bottom - gap - edge;
  const spaceAbove = rect.top - gap - edge;
  const openUp = spaceBelow < menu.offsetHeight && spaceAbove > spaceBelow;
  const avail = Math.max(120, openUp ? spaceAbove : spaceBelow);
  menu.style.maxHeight = `${avail}px`;
  menu.style.overflowY = "auto";
  const mh = Math.min(menu.offsetHeight, avail);
  menu.style.top = openUp ? `${rect.top - gap - mh}px` : `${rect.bottom + gap}px`;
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
  const themeRow = row(`<span style="font-size:15px;display:flex;align-items:center">${icon("theme")}${t("theme")}</span>
    <span style="display:flex;align-items:center;gap:6px">
      <span class="tag" style="opacity:.75" id="themeVal"></span>${chevron}</span>`, false);
  const accentRow = row(`<span style="display:flex;align-items:center">${icon("accent")}
    <span style="display:flex;flex-direction:column;gap:2px"><span style="font-size:15px">${t("accentColor")}</span>
    <small class="tag" style="opacity:.55;font-size:11px">${t("accentHint")}</small></span></span>
    <span id="accentVal" style="font-size:13px;color:color-mix(in srgb,var(--ink) 65%,transparent)"></span>`);
  const accentOptions = el(`<div class="settings-accent-options" role="group" aria-label="${t("accentColor")}"></div>`);
  ACCENTS.forEach(({ id, label, light, dark }) => {
    const button = el(`<button type="button" class="settings-accent-option" data-accent="${id}"
      aria-label="${t(label)}" aria-pressed="false"><span class="settings-accent-dot"></span></button>`);
    button.style.setProperty("--swatch", document.documentElement.dataset.theme === "darkroom" ? dark : light);
    accentOptions.append(button);
  });
  const glassRow = row(`<span style="font-size:15px;display:flex;align-items:center">${icon("glass")}${t("glassEffect")}</span>
    <span style="display:flex;align-items:center;gap:6px">
      <span class="tag" style="opacity:.75" id="glassVal"></span>${chevron}</span>`);
  const glassManual = el(`<div class="settings-glass-manual" hidden>
    <div><span>${t("glassClear")}</span><span>${t("glassFrosted")}</span></div>
    <input type="range" min="0" max="100" step="1" aria-label="${t("glassStrength")}"></div>`);
  const glassHint = el(`<p class="settings-glass-hint">${t("glassSystemHint")}</p>`);
  const cardA = card();
  cardA.append(themeRow, glassRow, glassManual, glassHint, accentRow, accentOptions);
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

  const paintAccent = () => {
    const current = selectedAccent();
    accentRow.querySelector("#accentVal").textContent = t(current.label);
    accentOptions.querySelectorAll("button").forEach((button) => {
      const option = ACCENTS.find(({ id }) => id === button.dataset.accent);
      button.setAttribute("aria-pressed", String(button.dataset.accent === current.id));
      button.style.setProperty("--swatch", document.documentElement.dataset.theme === "darkroom"
        ? option.dark : option.light);
    });
  };
  paintAccent();
  accentOptions.onclick = (event) => {
    const button = event.target.closest("button[data-accent]");
    if (!button) return;
    localStorage.setItem("accentPalette", button.dataset.accent);
    applyTheme();
    paintAccent();
  };

  // —— 拍摄 ——
  page.append(section(t("cameraSettings")));
  const locationRow = row(`<span style="font-size:15px;display:flex;align-items:center">${icon("location")}${t("recordLocation")}</span>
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
  const paintLocation = async () => {
    const enabled = locationEnabled();
    const permission = enabled ? await locationPermissionState() : "off";
    if (!locationRow.isConnected) return;
    locationRow.querySelector("#locationVal").textContent =
      t(!enabled ? "locationOff" : permission === "denied" || permission === "unavailable"
        ? "locationDenied" : "locationOn");
  };
  locationRow.style.cursor = "pointer";
  locationRow.setAttribute("role", "button");
  locationRow.setAttribute("tabindex", "0");
  locationRow.setAttribute("aria-expanded", "false");
  locationRow.onclick = () => popupMenu(locationRow,
    [["on", t("locationOn")], ["off", t("locationOff")]],
    locationEnabled() ? "on" : "off",
    (value) => {
      const enabled = value === "on";
      setCaptureLocationEnabled(enabled);
      if (enabled) prepareCaptureLocation().finally(paintLocation);
      else paintLocation();
    });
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
  const langRow = row(`<span style="font-size:15px;display:flex;align-items:center">${icon("language")}${t("language")}</span>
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
    row(`<span style="font-size:15px;flex:1;display:flex;align-items:center">${icon("photos")}${t("saveToSystem")}</span>
         <input type="checkbox" class="switch" id="saveSys">`, false),
    row(`<span style="display:flex;align-items:flex-start">${icon("cloud")}
      <span class="tag" style="opacity:.6;line-height:1.7">${t("cloudNote")}</span></span>`),
  );
  const sw = cardS.querySelector("#saveSys");
  sw.checked = localStorage.getItem("saveToSystem") === "1";
  sw.onchange = () => localStorage.setItem("saveToSystem", sw.checked ? "1" : "0");
  page.append(cardS);

  page.append(el(`<p class="tag" style="text-align:center;opacity:.45;padding:26px 0 20px">
    ${t("appName")} · ${t("webPrototype")}</p>`));

  applyLanguage(page);

  // 语言切换后整页文案即时跟随
  function applyLanguageAll() {
    root.innerHTML = "";
    renderSettings(root);
  }
}
