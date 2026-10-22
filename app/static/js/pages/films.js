import { openDialog, showAlert as alert } from "../dialogs.js";
import { api } from "../api.js";
import { el, go } from "../main.js";
import { t, applyLanguage } from "../i18n.js";
import { createCan } from "../assets.js";

// 首版 3 款原创胶卷的配色气质（不复制商标图形，spec §2 版权边界；决策 #27 原创命名）
// 完整 12 款陆续开发后在此补充（订阅解锁内容，spec §3.2）；CAN 表见 assets.js

export async function renderFilms(root) {
  if (window.innerWidth > window.innerHeight) {
    const notice = el(`<div class="page" style="align-items:center;justify-content:center;gap:16px">
      <p>${t("portraitOnly")}</p><button class="btn" id="back">${t("back")}</button></div>`);
    notice.querySelector("#back").onclick = () => go("/");
    root.append(notice);
    return;   // 选卷界面锁竖屏（spec §5.1）
  }
  let films;
  let rewoundRolls = [];
  try {
    films = await api.films();   // GET /api/films 返回裸列表
    if (!Array.isArray(films)) throw new Error("Invalid films response");
    rewoundRolls = (await api.rolls().catch(() => ({ rolls: [] }))).rolls
      .filter((roll) => roll.status === "rewound" && roll.shot_count === 0);
  } catch (error) {
    console.warn("Could not load films", error);
    const failed = el(`<div class="page film-picker-page">
      <div class="film-picker-header"><button class="bkbtn" id="back" aria-label="${t("back")}">‹</button>
        <h2>${t("chooseFilm")}</h2></div>
      <div style="flex:1;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:18px;padding:24px">
        <p class="tag">${t("rollsLoadFailed")}</p><button class="btn primary" id="retry">${t("retry")}</button>
      </div></div>`);
    root.append(failed);
    failed.querySelector("#back").onclick = () => go("/");
    failed.querySelector("#retry").onclick = () => {
      root.replaceChildren();
      renderFilms(root);
    };
    return;
  }
  const groups = [[t("builtin"), films.filter((f) => f.kind !== "custom")],
                  [t("mine"), [
                    ...films.filter((f) => f.kind === "custom"),
                    ...rewoundRolls.map((roll) => ({ ...roll, isRewound: true,
                      rollId: roll.id, name: roll.name })),
                  ]]];
  let picked = null, halfMode = "full";

  const page = el(`<div class="page film-picker-page">
    <div class="film-picker-header">
      <button class="bkbtn" id="back" aria-label="${t("back")}">‹</button>
      <h2 data-i18n="chooseFilm">选择胶卷</h2>
    </div>
    <div class="film-picker-content">
      <div id="groups"></div>
      <div id="card" class="film-picker-card">
        <p class="tag" data-i18n="pickFilmHint">点选一只胶卷</p>
      </div>
    </div>
    <div class="film-picker-footer">
      <div id="modes">
        <button class="mode" data-m="full"><span data-i18n="modeFull">135画幅</span><small data-i18n="modeFullDesc">一格一张照片</small></button>
        <button class="mode" data-m="twin"><span data-i18n="modeTwin">半格相机</span><small data-i18n="modeTwinDesc">一格两张照片</small></button>
      </div>
      <label class="film-picker-trial">
        <input id="trial-roll" type="checkbox"><span class="film-picker-trial-circle" aria-hidden="true"></span>
        <span class="film-picker-trial-copy"><span>${t("trialRoll")}</span><small>${t("virtualRoll")}</small></span>
      </label>
      <button class="btn primary" id="load" disabled data-i18n="loadFilm">装入相机</button>
      <button class="film-picker-import" id="custom" data-i18n="importCube">＋ 导入我的 LUT</button>
    </div>
  </div>`);
  root.append(page);
  page.querySelector("#back").onclick = () => go("/");

  const gbox = page.querySelector("#groups");
  for (const [label, list] of groups) {
    if (!list.length) continue;
    const sec = el(`<div><p class="tag" style="margin:8px 0">${label}</p>
      <div style="display:flex;gap:14px;overflow-x:auto;padding:6px 2px"></div></div>`);
    for (const f of list) {
      const can = el(`<div class="film-picker-can"></div>`);
      can.append(createCan({ filmId: f.isRewound ? f.film_id : f.id,
        name: f.isRewound ? f.film_name || f.name : f.name,
        iso: f.iso, capacity: f.capacity || 36, size: "picker" }));
      const caption = el(`<div class="tag" style="margin-top:8px;max-width:108px"></div>`);
      caption.textContent = f.name;
      can.append(caption);
      can.setAttribute("role", "button");
      can.setAttribute("tabindex", "0");
      can.setAttribute("aria-label", f.name);
      can.onclick = () => {
        picked = f;
        halfMode = f.isRewound ? f.half_mode : "full";
        paintModes();
        modeBtns.forEach((button) => { button.disabled = !!f.isRewound; });
        const trial = page.querySelector("#trial-roll");
        trial.checked = f.isRewound && f.capacity === 12;
        trial.disabled = !!f.isRewound;
        gbox.querySelectorAll(".film-picker-can").forEach((n) => n.classList.remove("selected"));
        can.classList.add("selected");
        page.querySelector("#card").innerHTML =
          `<strong>${f.name}</strong> <span class="tag">ISO ${f.iso}</span>
           <p style="margin-top:6px;font-size:14px;line-height:1.7">${f.isRewound ? t("rewoundRollHint") : f.description || ""}</p>`;
        page.querySelector("#load").disabled = false;
        page.querySelector("#load").textContent = t(f.isRewound ? "resumeShooting" : "loadFilm");
      };
      can.onkeydown = (event) => {
        if (event.key === "Enter" || event.key === " ") { event.preventDefault(); can.click(); }
      };
      sec.querySelector("div").append(can);
    }
    gbox.append(sec);
  }

  const modeBtns = [...page.querySelectorAll(".mode")];
  const paintModes = () => modeBtns.forEach((b) => {
    const selected = b.dataset.m === halfMode;
    b.classList.toggle("selected", selected);
    b.setAttribute("aria-pressed", String(selected));
  });
  modeBtns.forEach((b) => (b.onclick = () => { halfMode = b.dataset.m; paintModes(); }));
  paintModes();
  page.querySelector("#load").onclick = async () => {
    const roll = picked.isRewound
      ? await api.reloadRoll(picked.rollId)
      : await api.createRoll(picked.id, halfMode, undefined,
        page.querySelector("#trial-roll").checked);
    go(`/shoot/film?roll=${roll.id}`);
  };

  page.querySelector("#custom").onclick = () => {
    const dialog = openDialog({ title: t("importCustomTitle") });
    const sheet = dialog.body;
    sheet.innerHTML = `<label class="ifc-field-label" for="cname">${t("namePh")}</label>
      <input id="cname" class="ifc-text-input" maxlength="80" autocomplete="off">
      <div class="ifc-option-group" role="radiogroup" aria-label="${t("filmSim")}">
        <label class="ifc-option"><span>${t("direct")}</span><input type="radio" name="cmode" value="direct" checked></label>
        <label class="ifc-option"><span>${t("optimized")}</span><input type="radio" name="cmode" value="optimized"></label>
      </div>
      <div class="ifc-option-group">
        <label class="ifc-option"><span>${t("grain")}</span><input type="checkbox" id="cgrain" role="switch"></label>
        <label class="ifc-option"><span>${t("halation")}</span><input type="checkbox" id="chalation" role="switch"></label>
      </div>
      <label class="ifc-file-picker"><span>${t("chooseLut")}</span><span id="filename">.cube / .3dl / .spi3d / PNG</span><input type="file" id="cfile" accept=".cube,.3dl,.spi3d,.png" aria-label="${t("chooseLut")}"></label>
      <p class="ifc-form-error" role="alert" hidden></p>`;
    const clearError = () => { sheet.querySelector(".ifc-form-error").hidden = true; };
    sheet.querySelector("#cname").oninput = clearError;
    sheet.querySelector("#cfile").onchange = e => { sheet.querySelector("#filename").textContent = e.target.files[0]?.name || ".cube / .3dl / .spi3d / PNG"; clearError(); };
    dialog.action(t("import"), async () => {
      const file = sheet.querySelector("#cfile").files[0];
      const name = sheet.querySelector("#cname").value.trim();
      const error = sheet.querySelector(".ifc-form-error");
      error.hidden = true;
      if (!file || !name || !/\.(cube|3dl|spi3d|png)$/i.test(file.name)) { error.textContent = t("lutRequired"); error.hidden = false; return; }
      const form = new FormData();
      form.append("file", file); form.append("name", name);
      form.append("mode", sheet.querySelector("input[name=cmode]:checked").value);
      form.append("grain", sheet.querySelector("#cgrain").checked);
      form.append("halation", sheet.querySelector("#chalation").checked);
      try {
        await api.customFilm(form);
        dialog.close(true); root.replaceChildren(); await renderFilms(root);
      } catch (e) { error.textContent = e.message; error.hidden = false; }
    });
  };

  applyLanguage(page);
}
