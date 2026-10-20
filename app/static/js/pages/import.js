import { showAlert as alert } from "../dialogs.js";
import { api } from "../api.js";
import { el, go } from "../main.js";
import { t, applyLanguage } from "../i18n.js";

const GROUPS = [
  ["rollInfo", [["name", "rollName"], ["film_stock", "filmStock"], ["film_info", "filmInfo"], ["format", "format"]]],
  ["shootInfo", [["camera", "camera"], ["shoot_started_at", "shootStart"]]],
  ["devInfo", [["dev_process", "devProcess"], ["dev_machine", "devMachine"], ["dev_lab", "devLab"], ["developed_at", "devTime"]]],
];

export function renderImport(root) {
  let files = [];
  const page = el(`<div class="page">
    <div class="glass" style="margin:12px;padding:8px 12px;display:flex;align-items:center;gap:8px">
      <button class="bkbtn" id="backTop" aria-label="${t("back")}">‹</button>
      <div><strong style="letter-spacing:.08em" data-i18n="importTitle">导入真实胶卷</strong>
        <p class="tag" style="margin-top:4px" data-i18n="allOptional">全部字段可留空 · 导入即封卷 · 不做调色</p></div>
    </div>
    <div style="flex:1;overflow-y:auto;padding:0 14px" id="form"></div>
    <div style="padding:14px;display:flex;gap:10px;justify-content:center">
      <button class="btn" id="back" data-i18n="cancel">取消</button>
      <button class="btn" id="submit" disabled data-i18n="importSeal"
        style="background:var(--ink);color:var(--bg);border-color:var(--ink);letter-spacing:.15em">导入封卷</button>
    </div>
  </div>`);
  root.append(page);
  const form = page.querySelector("#form");

  for (const [labelKey, fields] of GROUPS) {
    // 概念稿 10：档案字段按组连成卡片，行内左键右值，发丝分割线
    const sec = el(`<div style="margin:12px 0"><p class="tag" style="padding:0 4px 5px">${t(labelKey)}</p></div>`);
    const card = el(`<div style="background:var(--card);border-radius:10px;overflow:hidden"></div>`);
    fields.forEach(([key, phKey], idx) => {
      card.append(el(`<label style="display:flex;justify-content:space-between;align-items:center;gap:10px;
        padding:9px 12px;${idx ? "border-top:1px solid var(--hairline);" : ""}">
        <span class="tag" style="white-space:nowrap">${t(phKey)}</span>
        <input name="${key}" style="flex:1;min-width:0;border:none;background:transparent;outline:none;
          text-align:right;font-family:inherit;font-size:14px;color:var(--ink)">
      </label>`));
    });
    sec.append(card);
    form.append(sec);
  }

  form.append(el(`<div style="margin:12px 0;border:1.5px dashed var(--hairline);border-radius:12px;
    padding:12px;text-align:center"><p class="tag">${t("pickPhotos")}</p>
    <input type="file" id="files" accept="image/*" multiple style="margin-top:8px">
    <div id="list" style="margin-top:10px;display:flex;flex-direction:column;gap:6px;text-align:left"></div></div>`));

  const listEl = form.querySelector("#list");
  const submitBtn = page.querySelector("#submit");
  function renderList() {
    listEl.innerHTML = "";
    files.forEach((f, i) => {
      const row = el(`<div class="glass" style="display:flex;align-items:center;gap:10px;padding:6px 10px">
        <span class="tag">${i + 1}</span>
        <img src="${URL.createObjectURL(f)}" style="width:44px;height:34px;object-fit:cover;border-radius:4px">
        <span style="flex:1;font-size:13px;overflow:hidden;text-overflow:ellipsis">${f.name}</span>
        <button class="btn" data-mv="-1" style="padding:2px 10px">↑</button>
        <button class="btn" data-mv="1" style="padding:2px 10px">↓</button>
      </div>`);
      row.querySelectorAll("[data-mv]").forEach((b) => (b.onclick = () => {
        const j = i + parseInt(b.dataset.mv);
        if (j < 0 || j >= files.length) return;
        [files[i], files[j]] = [files[j], files[i]];
        renderList();
      }));
      listEl.append(row);
    });
    submitBtn.disabled = !files.length || files.length > 36;
  }
  form.querySelector("#files").onchange = (e) => { files = [...e.target.files]; renderList(); };

  page.querySelector("#back").onclick = () => go("/shelf");
  page.querySelector("#backTop").onclick = () => go("/shelf");
  submitBtn.onclick = async () => {
    const fd = new FormData();
    for (const f of files) fd.append("files", f);
    fd.append("order", JSON.stringify(files.map((f) => f.name)));
    for (const input of form.querySelectorAll("input[name]")) {
      if (input.value.trim()) fd.append(input.name, input.value.trim());
    }
    try {
      const roll = await api.importRoll(fd);
      go(`/strip?roll=${roll.id}`);
    } catch (e) { alert(e.message); }
  };
  applyLanguage(page);
}
