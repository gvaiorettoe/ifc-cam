import { api, fileURL } from "../api.js";
import { el, go } from "../main.js";
import { t, applyLanguage, formatFramePosition, formatCount } from "../i18n.js";

function openPhoto(src) {
  const big = el(`<div style="position:fixed;inset:0;background:rgba(0,0,0,.92);z-index:40;
    display:flex;flex-direction:column;align-items:center;justify-content:center;gap:14px;padding:18px">
    <img src="${src}" style="max-width:100%;max-height:76%;object-fit:contain">
    <a class="btn primary" href="${src}" download>${t("saveLocal")}</a>
    <button class="btn">${t("close")}</button></div>`);
  big.querySelector("button").onclick = () => big.remove();
  document.body.append(big);
}

function frameEl(f, editable = false, onOpen = openPhoto) {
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
  box.onclick = () => onOpen(src);
  return box;
}

function twinPairEl(first, second, editable = false, onOpen = openPhoto) {
  const pair = el(`<div class="twin-pair">
    <div class="twin-pair-images"></div>
    <div class="twin-pair-note" hidden></div>
    <div class="twin-pair-label">${first.seq}A / ${first.seq}B</div>
  </div>`);
  const images = pair.querySelector(".twin-pair-images");
  for (const frame of [first, second]) {
    if (!frame) {
      images.append(el(`<div class="twin-pair-empty">—</div>`));
      continue;
    }
    const src = fileURL(frame.rendered_url || frame.photo_url);
    const button = el(`<button class="twin-pair-photo" aria-label="${frame.seq}${frame.half_slot}">
      <img src="${src}" alt=""></button>`);
    button.onclick = () => onOpen(src);
    images.append(button);
  }
  const note = pair.querySelector(".twin-pair-note");
  const paintNote = (text) => {
    note.hidden = !text && !editable;
    note.textContent = text || t("frameNoteAction");
    note.classList.toggle("empty", !text);
  };
  paintNote(first.note);
  if (editable) note.onclick = async () => {
    const text = prompt(t("frameNoteShared"), first.note || "");
    if (text === null) return;
    try {
      const updated = await api.frameNote(first.id, { note: text.trim() });
      first.note = updated.note;
      paintNote(first.note);
    } catch (error) { alert(error.message); }
  };
  return pair;
}

function appendFrames(strip, frames, editable = false) {
  for (let index = 0; index < frames.length; index++) {
    const frame = frames[index];
    if (frame.half_type === "twin" && frame.half_slot === "A") {
      const next = frames[index + 1];
      const second = next?.seq === frame.seq && next.half_slot === "B" ? next : null;
      strip.append(twinPairEl(frame, second, editable));
      if (second) index++;
    } else {
      strip.append(frameEl(frame, editable));
    }
  }
}

// —— W4 拉卷导航：线性画格项（twin A+B 并为一项），缩略带/跳号/全屏共用同一顺序 ——
function buildItems(frames) {
  const items = [];
  for (let i = 0; i < frames.length; i++) {
    const f = frames[i];
    if (f.half_type === "twin" && f.half_slot === "A") {
      const next = frames[i + 1];
      const second = next?.seq === f.seq && next.half_slot === "B" ? next : null;
      items.push({ kind: "twin", first: f, second, seq: f.seq,
        label: `${f.seq}A / ${f.seq}B` });
      if (second) i++;
    } else {
      items.push({ kind: "frame", frame: f, seq: f.seq, slot: f.half_slot || "",
        label: f.half_slot ? `${f.seq}${f.half_slot}` : `${f.seq}` });
    }
  }
  return items;
}

const itemThumb = (item) =>
  fileURL((item.kind === "twin" ? item.first : item.frame).thumb_url
    || (item.kind === "twin" ? item.first : item.frame).rendered_url
    || (item.kind === "twin" ? item.first : item.frame).photo_url);

// 单张全屏：照片原比例 contain，随手记带纸纹文字板，双影两张+共用旁注；‹ › / 方向键 / 横滑切换
function openViewer(items, start, onClose) {
  let cur = start;
  const stage = el(`<div style="flex:1;min-height:0;display:flex;align-items:center;justify-content:center;
    gap:14px;overflow:hidden;touch-action:none"></div>`);
  const counter = el(`<div style="color:#e8e2d4;font-size:13px;letter-spacing:.1em;
    font-variant-numeric:tabular-nums"></div>`);
  const ov = el(`<div style="position:fixed;inset:0;background:rgba(0,0,0,.94);z-index:50;
    display:flex;flex-direction:column;padding:14px 10px">
    <div style="display:flex;align-items:center;justify-content:space-between;padding:0 6px 10px">
      <button class="bkbtn" id="vback" style="color:#e8e2d4" aria-label="${t("back")}">‹</button>
      <strong style="color:#f5f4f0;letter-spacing:.1em" id="vtitle"></strong>
      <span style="width:39px"></span>
    </div>
  </div>`);
  ov.insertBefore(stage, ov.children[1]);
  ov.append(counter);
  counter.style.textAlign = "center";
  counter.style.padding = "12px 0 4px";
  const arrows = el(`<div style="position:absolute;inset:0;pointer-events:none;display:flex;
    align-items:center;justify-content:space-between;padding:0 6px">
    <button class="bkbtn" id="vprev" style="color:#e8e2d4;font-size:34px;pointer-events:auto">‹</button>
    <button class="bkbtn" id="vnext" style="color:#e8e2d4;font-size:34px;pointer-events:auto">›</button>
  </div>`);
  ov.append(arrows);

  function show() {
    const item = items[cur];
    stage.innerHTML = "";
    ov.querySelector("#vtitle").textContent = item.label;
    counter.textContent = `${cur + 1} / ${items.length}`;
    ov.querySelector("#vprev").style.opacity = cur === 0 ? 0.25 : 1;
    ov.querySelector("#vnext").style.opacity = cur === items.length - 1 ? 0.25 : 1;
    const imgOf = (f) => el(`<img src="${fileURL(f.rendered_url || f.photo_url)}" alt=""
      style="max-width:100%;max-height:100%;object-fit:contain;border-radius:4px">`);
    if (item.kind === "twin") {
      const wrap = el(`<div style="display:flex;gap:10px;max-width:100%;max-height:100%;
        align-items:center;justify-content:center"></div>`);
      for (const f of [item.first, item.second]) {
        wrap.append(f ? imgOf(f) : el(`<div style="color:#8a8378">—</div>`));
      }
      stage.append(wrap);
      if (item.first.note) {
        stage.parentElement.append(el(`<div class="v-note" style="margin:12px auto 0;max-width:82%;background:#f3ead6;
          color:#3a3126;border-radius:6px;padding:10px 14px;font-size:14px;line-height:1.8">${item.first.note}</div>`));
      }
    } else {
      stage.append(imgOf(item.frame));
      if (item.frame.half_type === "note" && item.frame.note) {
        const paper = el(`<div class="v-note" style="margin:12px auto 0;max-width:82%;background:#f3ead6;color:#3a3126;
          border-radius:6px;padding:10px 14px;font-size:14px;line-height:1.8">${item.frame.note}</div>`);
        stage.parentElement.append(paper);
      }
    }
  }

  const step = (d) => {
    const next = cur + d;
    if (next < 0 || next >= items.length) return;
    cur = next;
    ov.querySelectorAll(".v-note").forEach((n) => n.remove());
    show();
  };
  ov.querySelector("#vprev").onclick = () => step(-1);
  ov.querySelector("#vnext").onclick = () => step(1);
  const close = () => {
    document.removeEventListener("keydown", onKey);
    ov.remove();
    onClose(cur);
  };
  ov.querySelector("#vback").onclick = close;
  const onKey = (e) => {
    if (e.key === "Escape") close();
    else if (e.key === "ArrowLeft") step(-1);
    else if (e.key === "ArrowRight") step(1);
  };
  document.addEventListener("keydown", onKey);
  // 横滑切换（与 iPhone 照片一致的手感）
  let sx = 0, sy = 0;
  stage.addEventListener("pointerdown", (e) => { sx = e.clientX; sy = e.clientY; });
  stage.addEventListener("pointerup", (e) => {
    const dx = e.clientX - sx, dy = e.clientY - sy;
    if (Math.abs(dx) > 44 && Math.abs(dx) > Math.abs(dy) * 1.2) step(dx < 0 ? 1 : -1);
  });
  document.body.append(ov);
  show();
}

export async function renderStrip(root, params) {
  const roll = await api.roll(params.get("roll"));
  const shelfRoute = `/shelf?from=${params.get("from") === "shoot/film" ? "shoot/film" : "home"}`;

  // 决策 #30：拍摄中的卷不展示任何原片——只给「继续拍摄」与「提前看底片」（带确认）
  if (roll.status === "shooting") {
    const page = el(`<div class="page" style="align-items:center;justify-content:center;gap:16px;padding:32px">
      <h2 style="font-weight:500;letter-spacing:.06em">${roll.name}</h2>
      <p class="tag">${t("stillShooting")} · ${formatFramePosition(roll)} · ${formatCount("shotCount", roll.shot_count)}</p>
      <p class="tag" style="text-align:center;line-height:1.9">${t("darkbagHint")}</p>
      <button class="btn primary" id="cont">${t("continueShooting")}</button>
      <button class="btn" id="peek">${t("peekEntry")}</button>
      <button class="btn" id="back">${t("shelf")}</button>
    </div>`);
    root.append(page);
    page.querySelector("#cont").onclick = () => go(`/shoot/film?roll=${roll.id}`);
    page.querySelector("#back").onclick = () => go(shelfRoute);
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
          <div class="page-topbar">
            <button class="page-back" id="back2" aria-label="${t("back")}">‹</button>
            <strong class="page-topbar-title">${roll.name} · ${t("peekStamp")}</strong></div>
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
        appendFrames(strip, preview.frames, true);
        page2.querySelector("#back2").onclick = () => go(shelfRoute);
      };
    };
    return;
  }

  const page = el(`<div class="page">
    <div class="page-topbar">
      <button class="page-back" id="back" aria-label="${t("shelf")}">‹</button>
      <div class="page-topbar-copy"><strong class="page-topbar-title">${roll.name}</strong>
        <span class="tag">${roll.film_name || t("importedRoll")}${roll.virtual ? ` · ${t("trialRoll")}` : ""} · ${formatCount("photosCount", roll.shot_count)}</span></div>
    </div>
    <div style="flex:1;display:flex;flex-direction:column;justify-content:center;min-height:0">
      <div class="filmstrip" style="margin:0 12px;border-radius:14px">
        <div class="sprocket-x"></div>
        <div id="strip" style="display:flex;align-items:stretch;overflow-x:auto;padding:8px 10px;height:220px"></div>
        <div class="sprocket-x"></div>
      </div>
    </div>
    <div style="padding:0 12px">
      <div id="navrail" style="display:flex;gap:6px;overflow-x:auto;padding:6px 2px;
        scrollbar-width:none;align-items:flex-end"></div>
    </div>
    <div style="display:flex;align-items:center;justify-content:center;gap:10px;padding:6px 0 10px">
      <form id="jump" style="display:flex;align-items:center;gap:6px">
        <span class="tag">${t("jumpTo")}</span>
        <input id="jumpseq" inputmode="text" autocomplete="off" placeholder="12A"
          style="width:64px;border:1px solid var(--hairline);background:var(--card);color:var(--ink);
            border-radius:8px;padding:5px 9px;font-family:inherit;font-size:13px;outline:none;text-align:center">
        <button class="btn" style="padding:5px 14px;font-size:13px" type="submit">›</button>
      </form>
      <span class="tag" style="letter-spacing:.2em">${t("pullHint")}</span>
    </div>
  </div>`);
  root.append(page);
  const strip = page.querySelector("#strip");
  const rail = page.querySelector("#navrail");

  // 线性画格项 + 拉卷主体（顺序 = 后端返回，永不重排；横竖混排各自原始比例）
  const items = buildItems(roll.frames);
  const itemEls = items.map((item, idx) => {
    const node = item.kind === "twin"
      ? twinPairEl(item.first, item.second, false, () => openViewer(items, idx, scrollToItem))
      : frameEl(item.frame, false, () => openViewer(items, idx, scrollToItem));
    strip.append(node);
    return node;
  });

  // 缩略导航带：微缩图 + 序号；当前视口中心高亮；点击直达，拖动跟卷
  const thumbs = items.map((item, idx) => {
    const b = el(`<button style="flex:0 0 auto;border:2px solid transparent;border-radius:5px;
      background:#141210;padding:2px;cursor:pointer;line-height:0" aria-label="${item.label}">
      <img src="${itemThumb(item)}" loading="lazy" alt="" style="width:34px;height:34px;
        object-fit:cover;border-radius:3px;display:block">
      <span style="display:block;font-size:8.5px;color:#c8bfa8;text-align:center;line-height:1.7;
        font-family:Georgia,serif">${item.label}</span></button>`);
    b.onclick = () => scrollToItem(idx, true);
    rail.append(b);
    return b;
  });
  function paintActive(idx) {
    thumbs.forEach((b, i) => {
      b.style.borderColor = i === idx ? "var(--accent)" : "transparent";
      b.style.borderRadius = "5px";
    });
  }
  function activeIndex() {
    const center = strip.scrollLeft + strip.clientWidth / 2;
    let best = 0, bestDist = Infinity;
    itemEls.forEach((node, i) => {
      const mid = node.offsetLeft + node.offsetWidth / 2;
      const d = Math.abs(mid - center);
      if (d < bestDist) { best = i; bestDist = d; }
    });
    return best;
  }
  let scrollRaf = 0;
  strip.addEventListener("scroll", () => {
    cancelAnimationFrame(scrollRaf);
    scrollRaf = requestAnimationFrame(() => paintActive(activeIndex()));
  });
  function scrollToItem(idx, smooth = false) {
    const node = itemEls[idx];
    strip.scrollTo({
      left: node.offsetLeft + node.offsetWidth / 2 - strip.clientWidth / 2,
      behavior: smooth ? "smooth" : "auto",
    });
    paintActive(idx);
    const th = thumbs[idx];
    rail.scrollTo({ left: th.offsetLeft + th.offsetWidth / 2 - rail.clientWidth / 2,
      behavior: "smooth" });
  }
  // 缩略带拖动跟卷（位移按比例放大到主卷）；超过阈值才捕获指针，保住单击直达
  let railDrag = null;
  rail.addEventListener("pointerdown", (e) => {
    railDrag = { x: e.clientX, scroll: strip.scrollLeft, active: false };
  });
  rail.addEventListener("pointermove", (e) => {
    if (!railDrag) return;
    if (!railDrag.active && Math.abs(e.clientX - railDrag.x) > 8) {
      railDrag.active = true;
      try { rail.setPointerCapture(e.pointerId); } catch { /* 触摸设备同样工作 */ }
    }
    if (!railDrag.active) return;
    const ratio = strip.scrollWidth / Math.max(1, rail.scrollWidth);
    strip.scrollLeft = railDrag.scroll - (e.clientX - railDrag.x) * ratio;
  });
  rail.addEventListener("pointerup", () => (railDrag = null));
  rail.addEventListener("pointercancel", () => (railDrag = null));

  // 跳到编号：1–36，含半格 A/B 语义（12A / 12B）
  page.querySelector("#jump").onsubmit = (e) => {
    e.preventDefault();
    const m = page.querySelector("#jumpseq").value.trim().match(/^(\d{1,2})([aAbB])?$/);
    if (!m) return;
    const seq = Number(m[1]);
    const slot = m[2] ? m[2].toUpperCase() : "";
    const idx = items.findIndex((item) => item.seq === seq
      && (!slot || item.slot === slot || item.kind === "twin"));
    if (idx >= 0) scrollToItem(idx, true);
  };

  if (items.length) paintActive(0);
  page.querySelector("#back").onclick = () => go(shelfRoute);
  applyLanguage(page);
}
