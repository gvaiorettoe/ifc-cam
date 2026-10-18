import { el, go } from "../main.js";
import { t, applyLanguage, LANGS } from "../i18n.js";
import { applyTheme } from "../theme.js";

export function renderSettings(root) {
  const page = el(`<div class="page">
    <div class="glass" style="margin:12px;padding:12px;display:flex;justify-content:space-between">
      <strong style="letter-spacing:.3em" data-i18n="settings">设置</strong>
      <button class="btn" id="back" data-i18n="back">返回</button>
    </div>
    <div style="flex:1;overflow-y:auto;padding:0 14px;display:flex;flex-direction:column;gap:14px">
      <div class="glass" style="padding:14px">
        <p class="tag" data-i18n="appearance">外观</p>
        <select id="theme" class="btn" style="width:100%;margin-top:8px">
          <option value="system" data-i18n="followSystem">跟随系统</option>
          <option value="cream" data-i18n="themeCream">奶油胶片</option>
          <option value="darkroom" data-i18n="themeDarkroom">暗房</option>
        </select>
        <label class="tag" style="display:flex;align-items:center;gap:10px;margin-top:12px">
          <span data-i18n="accentColor">强调色</span>
          <input type="color" id="accent" style="width:44px;height:30px;border:none;background:none">
          <button class="btn" id="accentReset" style="padding:4px 12px" data-i18n="reset">重置</button>
        </label>
      </div>
      <div class="glass" style="padding:14px">
        <p class="tag" data-i18n="language">语言</p>
        <select id="lang" class="btn" style="width:100%;margin-top:8px"></select>
      </div>
      <div class="glass" style="padding:14px">
        <p class="tag" data-i18n="storage">存储</p>
        <label class="tag" style="display:flex;gap:8px;align-items:center;margin-top:8px">
          <input type="checkbox" id="saveSys">
          <span data-i18n="saveToSystem">拍摄后同时写入系统相册（iOS 阶段生效）</span>
        </label>
        <p class="tag" style="margin-top:10px" data-i18n="cloudNote">云同步：登录后可选自建云（iCloud 后补，计划 E）</p>
      </div>
    </div>
  </div>`);
  root.append(page);

  const themeSel = page.querySelector("#theme");
  themeSel.value = localStorage.getItem("theme") || "system";
  themeSel.onchange = () => { localStorage.setItem("theme", themeSel.value); applyTheme(); };

  const accent = page.querySelector("#accent");
  accent.value = localStorage.getItem("accent") || "#b3844a";
  accent.oninput = () => { localStorage.setItem("accent", accent.value); applyTheme(); };
  page.querySelector("#accentReset").onclick = () => {
    localStorage.removeItem("accent"); applyTheme();
    accent.value = getComputedStyle(document.documentElement).getPropertyValue("--accent");
  };

  const langSel = page.querySelector("#lang");
  for (const [code, name] of Object.entries(LANGS)) {
    langSel.append(el(`<option value="${code}">${name}</option>`));
  }
  langSel.value = localStorage.getItem("lang") || "system";
  langSel.onchange = () => { localStorage.setItem("lang", langSel.value); applyLanguage(); };

  page.querySelector("#saveSys").checked = localStorage.getItem("saveToSystem") === "1";
  page.querySelector("#saveSys").onchange = (e) =>
    localStorage.setItem("saveToSystem", e.target.checked ? "1" : "0");
  page.querySelector("#back").onclick = () => go("/");
  applyLanguage(page);
}
