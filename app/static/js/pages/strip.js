import { api, fileURL } from "../api.js";
import { el, go } from "../main.js";
import { t, applyLanguage } from "../i18n.js";

function frameEl(f, editable = false) {
  const label = f.half_slot ? `${f.seq}${f.half_slot}` : `${f.seq}`;
  const src = fileURL(f.rendered_url || f.photo_url);
  // 概念稿 07B：画格暗框（#141210 + 内描边）装照片，序号在格下衬线居中，固定不可乱序
  const box = el(`<div style="height:100%;flex:0 0 auto;display:flex;flex-direction:column;margin:0 5px">
    <div class="cell" style="flex:1;min-height:0;background:#141210;border-radius:3px;padding:3px;
      box-shadow:inset 0 0 0 1px #000;display:flex;align-items:stretch"></div>
    <div style="text-align:center;font-size:10px;color:#c8bfa8;margin-top:3px;
      font-family:Georgia,serif;letter-spacing:1px">${label}</div>
  </div>`);
  const cell = box.querySelector(".cell");
  if (f.half_type === "note") {
    // 随手记帧：照片+文字 1:1，照片比例不可破坏（决策 #10）
    const noteBox = el(`<div style="width:150px;background:#f3ead6;color:#3a3126;padding:10px;font-size:13px;
      line-height:1.8;overflow:auto;border-radius:2px">${f.note || (editable ? `<i style='opacity:.55'>${t("fillNoteHint")}</i>` : "")}</div>`);
    // 决策 #29：封卷前空白文字可随时补写（偷看版里 editable=true）
    if (editable) noteBox.onclick = async (e) => {
      e.stopPropagation();
      const text = prompt(t("notePlaceholder"), f.note || "");
      if (text !== null) {
        const updated = await api.frameNote(f.id, { note: text.trim() });
        noteBox.textContent = updated.note || "";
      }
    };
    cell.append(el(`<img src="${src}" alt="" style="height:100%;object-fit:contain">`), noteBox);
  } else {
    cell.append(el(`<img src="${src}" alt="" style="height:100%;object-fit:contain">`));
  }
  box.onclick = () => {
    const big = el(`<div style="position:fixed;inset:0;background:rgba(0,0,0,.92);z-index:40;
      display:flex;flex-direction:column;align-items:center;justify-content:center;gap:14px;padding:18px">
      <img src="${src}" style="max-width:100%;max-height:76%;object-fit:contain">
      <a class="btn primary" href="${src}" download>${t("saveLocal")}</a>
      <button class="btn">${t("close")}</button></div>`);
    big.querySelector("button").onclick = () => big.remove();
    document.body.append(big);
  };
  return box;
}

export async function renderStrip(root, params) {
  const roll = await api.roll(params.get("roll"));

  // 决策 #30：拍摄中的卷不展示任何原片——只给「继续拍摄」与「提前看底片」（带确认）
  if (roll.status === "shooting") {
    const page = el(`<div class="page" style="align-items:center;justify-content:center;gap:16px;padding:32px">
      <h2 style="font-weight:500;letter-spacing:.06em">${roll.name}</h2>
      <p class="tag">${t("stillShooting")} · ${roll.display} · ${t("shotCount").replace("{n}", roll.shot_count)}</p>
      <p class="tag" style="text-align:center;line-height:1.9">${t("darkbagHint")}</p>
      <button class="btn primary" id="cont">${t("continueShooting")}</button>
      <button class="btn" id="peek">${t("peekEntry")}</button>
      <button class="btn" id="back">${t("shelf")}</button>
    </div>`);
    root.append(page);
    page.querySelector("#cont").onclick = () => go(`/shoot/film?roll=${roll.id}`);
    page.querySelector("#back").onclick = () => go("/shelf");
    page.querySelector("#peek").onclick = () => {
      const modal = el(`<div style="position:fixed;inset:0;background:rgba(0,0,0,.5);z-index:40;
        display:flex;align-items:center;justify-content:center">
        <div class="glass" style="padding:22px;max-width:320px;display:flex;flex-direction:column;gap:14px">
          <strong>${t("peekTitle")}</strong>
          <p style="font-size:14px;line-height:1.8">${t("peekWarn")}</p>
          <div style="display:flex;gap:10px;justify-content:flex-end">
            <button class="btn" id="c">${t("peekClose")}</button>
            <button class="btn primary" id="ok">${t("peekOpen")}</button>
          </div></div></div>`);
      document.body.append(modal);
      modal.querySelector("#c").onclick = () => modal.remove();
      modal.querySelector("#ok").onclick = async () => {
        modal.remove();
        const preview = await api.rollPreview(roll.id);   // 拍摄中唯一可见入口（仅呈现潜影）
        const page2 = el(`<div class="page">
          <div class="glass" style="margin:12px;padding:12px;display:flex;justify-content:space-between">
            <strong>${roll.name} · ${t("peekStamp")}</strong>
            <button class="btn" id="back2">${t("back")}</button></div>
          <div style="flex:1;display:flex;flex-direction:column;justify-content:center;min-height:0">
            <div class="filmstrip" style="margin:0 12px;border-radius:14px">
              <div class="sprocket-x"></div>
              <div id="strip" style="display:flex;align-items:stretch;overflow-x:auto;
                padding:8px 10px;height:220px"></div>
              <div class="sprocket-x"></div>
            </div>
          </div></div>`);
        root.innerHTML = "";
        root.append(page2);
        const strip = page2.querySelector("#strip");
        for (const f of preview.frames) strip.append(frameEl(f, true));
        page2.querySelector("#back2").onclick = () => go("/shelf");
      };
    };
    return;
  }

  const page = el(`<div class="page">
    <div class="glass" style="margin:12px;padding:12px;display:flex;justify-content:space-between;align-items:center">
      <div><strong>${roll.name}</strong>
        <span class="tag" style="margin-left:10px">${roll.film_name || t("importedRoll")} · ${t("photosCount").replace("{n}", roll.shot_count)}</span></div>
      <button class="btn" id="back" data-i18n="shelf">胶卷册</button>
    </div>
    <div style="flex:1;display:flex;flex-direction:column;justify-content:center;min-height:0">
      <div class="filmstrip" style="margin:0 12px;border-radius:14px">
        <div class="sprocket-x"></div>
        <div id="strip" style="display:flex;align-items:stretch;overflow-x:auto;padding:8px 10px;height:220px"></div>
        <div class="sprocket-x"></div>
      </div>
    </div>
    <p class="tag" style="text-align:center;padding:8px 0 10px;letter-spacing:.2em">${t("pullHint")}</p>
  </div>`);
  root.append(page);
  const strip = page.querySelector("#strip");
  for (const f of roll.frames) strip.append(frameEl(f));   // 顺序 = 后端返回，永不重排
  page.querySelector("#back").onclick = () => go("/shelf");
  applyLanguage(page);
}
