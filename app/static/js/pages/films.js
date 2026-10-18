import { api } from "../api.js";
import { el, go } from "../main.js";
import { t, applyLanguage } from "../i18n.js";
import { CAN, swapCan } from "../assets.js";

// 首版 3 款原创胶卷的配色气质（不复制商标图形，spec §2 版权边界；决策 #27 原创命名）
// 完整 12 款陆续开发后在此补充（订阅解锁内容，spec §3.2）；CAN 表见 assets.js

export async function renderFilms(root) {
  if (window.innerWidth > window.innerHeight) {
    root.append(el(`<div class="page" style="align-items:center;justify-content:center">
      <p>${t("portraitOnly")}</p></div>`));
    return;   // 选卷界面锁竖屏（spec §5.1）
  }
  const films = await api.films();   // GET /api/films 返回裸列表
  const groups = [[t("builtin"), films.filter((f) => f.kind !== "custom")],
                  [t("mine"), films.filter((f) => f.kind === "custom")]];
  let picked = null, halfMode = "full";   // 决策 #29：三模式选一

  const page = el(`<div class="page" style="padding:16px;gap:14px;overflow-y:auto">
    <h2 style="letter-spacing:.08em;font-weight:500" data-i18n="chooseFilm">选择胶卷</h2>
    <div id="groups"></div>
    <div id="card" class="glass" style="padding:14px;min-height:86px">
      <p class="tag" style="text-align:center;padding:22px 0" data-i18n="pickFilmHint">点选一只胶卷</p>
    </div>
    <div style="display:flex;gap:8px" id="modes">
      <button class="btn mode" data-m="full" data-i18n="modeFull">整格</button>
      <button class="btn mode" data-m="twin"><span data-i18n="modeTwin">双影</span><span class="tag" data-i18n="modeTwinDesc">（一张底片两张照片）</span></button>
      <button class="btn mode" data-m="note"><span data-i18n="modeNote">随手记</span><span class="tag" data-i18n="modeNoteDesc">（照片+文字，可稍后再写）</span></button>
    </div>
    <button class="btn primary" id="load" disabled data-i18n="loadFilm">装入相机</button>
    <button class="btn" id="custom" data-i18n="importCube">＋ 导入我的 .cube</button>
  </div>`);
  root.append(page);

  const gbox = page.querySelector("#groups");
  for (const [label, list] of groups) {
    if (!list.length) continue;
    const sec = el(`<div><p class="tag" style="margin:8px 0">${label}</p>
      <div style="display:flex;gap:14px;overflow-x:auto;padding:6px 2px"></div></div>`);
    for (const f of list) {
      const [a, b] = CAN[f.id] || ["#9a8f78", "#241f16"];   // 自定义卷：中性色（与 assets.js/渲染管线同色）
      const can = el(`<div style="min-width:64px;text-align:center;transition:transform .18s;transform-origin:bottom center">
        <div class="can cn" style="width:56px;height:88px;margin:0 auto;filter:drop-shadow(2px 4px 8px rgba(0,0,0,.28))">
          <div class="spool"></div>
          <div class="capm t"></div>
          <div class="cbody" style="background:${a}">
            <div class="band" style="background:${b}"></div>
            <div class="dx"></div>
            <div class="cshade"></div>
          </div>
          <div class="capm b"></div>
        </div>
        <div class="tag" style="margin-top:8px;max-width:76px">${f.name}</div>
      </div>`);   // 胶卷名为 API 数据，不翻译
      swapCan(can.querySelector(".can"), `/assets/cans/${f.kind === "custom" ? "custom" : f.id}.webp`,
        "width:100%;height:100%;object-fit:contain;filter:drop-shadow(2px 4px 8px rgba(0,0,0,.3))");
      can.onclick = () => {
        picked = f;
        gbox.querySelectorAll(":scope > div > div > div").forEach((n) => (n.style.transform = ""));
        can.style.transform = "scale(1.18)";   // 概念稿 06：选中放大，原点贴底
        page.querySelector("#card").innerHTML =
          `<strong>${f.name}</strong> <span class="tag">ISO ${f.iso}</span>
           <p style="margin-top:6px;font-size:14px;line-height:1.7">${f.description || ""}</p>`;
        page.querySelector("#load").disabled = false;
      };
      sec.querySelector("div").append(can);
    }
    gbox.append(sec);
  }

  const modeBtns = [...page.querySelectorAll(".mode")];
  const paintModes = () => modeBtns.forEach((b) =>
    (b.style.outline = b.dataset.m === halfMode ? "2px solid var(--accent)" : ""));
  modeBtns.forEach((b) => (b.onclick = () => { halfMode = b.dataset.m; paintModes(); }));
  paintModes();
  page.querySelector("#load").onclick = async () => {
    const roll = await api.createRoll(picked.id, halfMode);
    go(`/shoot/film?roll=${roll.id}`);
  };

  page.querySelector("#custom").onclick = () => {
    const sheet = el(`<div class="glass" style="position:fixed;inset:auto 12px 12px 12px;z-index:30;
      padding:16px;display:flex;flex-direction:column;gap:10px">
      <strong>${t("importCustomTitle")}</strong>
      <input id="cname" placeholder="${t("namePh")}" class="btn" style="border-radius:8px">
      <label class="tag"><input type="radio" name="cmode" value="direct" checked> ${t("direct")}</label>
      <label class="tag"><input type="radio" name="cmode" value="optimized"> ${t("optimized")}</label>
      <label class="tag"><input type="checkbox" id="cgrain"> ${t("grain")}</label>
      <label class="tag"><input type="checkbox" id="chalation"> ${t("halation")}</label>
      <input type="file" id="cfile" accept=".cube">
      <div style="display:flex;gap:8px;justify-content:flex-end">
        <button class="btn" id="cancel">${t("cancel")}</button>
        <button class="btn primary" id="ok">${t("import")}</button>
      </div></div>`);
    document.body.append(sheet);
    sheet.querySelector("#cancel").onclick = () => sheet.remove();
    sheet.querySelector("#ok").onclick = async () => {
      const file = sheet.querySelector("#cfile").files[0];
      const name = sheet.querySelector("#cname").value.trim();
      if (!file || !name) return;
      const form = new FormData();
      form.append("file", file);
      form.append("name", name);
      form.append("mode", sheet.querySelector("input[name=cmode]:checked").value);
      form.append("grain", sheet.querySelector("#cgrain").checked);
      form.append("halation", sheet.querySelector("#chalation").checked);
      try {
        await api.customFilm(form);
        sheet.remove();
        root.innerHTML = "";
        renderFilms(root);   // 刷新分组，新卷出现在「我的」
      } catch (e) { alert(e.message); }
    };
  };
  applyLanguage(page);
}
