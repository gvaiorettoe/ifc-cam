import { showAlert as alert } from "../dialogs.js";
import { api, fileURL } from "../api.js";
import { el, go } from "../main.js";
import { t, applyLanguage, localeTag, formatCount } from "../i18n.js";

const ICON = {
  check: `<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="9"/><path d="m8 12 2.5 2.5L16 9"/></svg>`,
  close: `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 5 19 19M19 5 5 19"/></svg>`,
  share: `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 15V2m0 0L8 6m4-4 4 4M5 11H3v10h18V11h-2"/></svg>`,
  heart: `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M20.8 8.1c0 4.5-8.8 11.1-8.8 11.1S3.2 12.6 3.2 8.1a4.5 4.5 0 0 1 8.8-1.2 4.5 4.5 0 0 1 8.8 1.2Z"/></svg>`,
  folder: `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M2 6h8l2 2h10v12H2z"/></svg>`,
  info: `<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="9"/><path d="M12 11v6M12 7h.01"/></svg>`,
  sliders: `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M3 6h9m4 0h5M3 12h3m4 0h11M3 18h11m4 0h3"/><circle cx="14" cy="6" r="2"/><circle cx="8" cy="12" r="2"/><circle cx="16" cy="18" r="2"/></svg>`,
  trash: `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 6h16M9 6V4h6v2m3 0-1 15H7L6 6m4 4v7m4-7v7"/></svg>`,
  more: `<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="5" cy="12" r="1.4"/><circle cx="12" cy="12" r="1.4"/><circle cx="19" cy="12" r="1.4"/></svg>`,
  pair: `<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="2" y="4" width="9" height="16" rx="1"/><rect x="13" y="4" width="9" height="16" rx="1"/></svg>`,
  trip: `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 21s7-6.2 7-12a7 7 0 1 0-14 0c0 5.8 7 12 7 12Z"/><circle cx="12" cy="9" r="2.4"/></svg>`,
  download: `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 3v12m0 0-4-4m4 4 4-4M4 17v4h16v-4"/></svg>`,
  gallery: `<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="3" y="3" width="18" height="18" rx="3"/><circle cx="9" cy="9" r="1.5"/><path d="m4 18 5-5 3 3 3-4 5 6"/></svg>`,
};

const valueOrDash = (value, suffix = "") => value == null ? "—" : `${value}${suffix}`;
const decimal = (value, digits = 1) => new Intl.NumberFormat(localeTag(), {
  minimumFractionDigits: digits, maximumFractionDigits: digits,
}).format(value);
const shutterLabel = (seconds) => {
  if (!seconds || seconds <= 0) return "—";
  return seconds < 1 ? `1/${Math.round(1 / seconds)} s` : `${decimal(seconds, 2)} s`;
};
const sizeLabel = (bytes) => bytes == null ? "—" :
  `${decimal(bytes / (bytes >= 1048576 ? 1048576 : 1024))} ${bytes >= 1048576 ? "MB" : "KB"}`;

export async function renderAlbum(root, params = new URLSearchParams()) {
  const origin = params.get("from") === "shoot/normal" ? "/shoot/normal" : "/";
  const page = el(`<div class="page album-page">
    <div class="page-topbar">
      <button class="page-back" id="back" aria-label="${t("back")}">‹</button>
      <button class="album-select-button" id="select" aria-label="${t("select")}" title="${t("select")}">${ICON.check}</button>
    </div>
    <nav class="page-tabs album-tabs" aria-label="${t("album")}">
        <button class="btn" data-tab="photos" data-i18n="photos">照片</button>
        <button class="btn" data-tab="trips" data-i18n="trips">旅行</button>
        <button class="btn" data-tab="albums" data-i18n="albums">图库</button>
        <button class="btn" data-tab="map" data-i18n="map">地图</button>
    </nav>
    <div id="body" style="flex:1;overflow-y:auto;padding:0 14px 14px"></div>
    <div class="album-selectionbar" id="selectionbar" hidden>
      <span id="selection-count"></span>
      <div class="album-selection-actions">
        <button id="share-selected" aria-label="${t("share")}" title="${t("share")}">${ICON.share}</button>
        <button id="favorite-selected" aria-label="${t("favorite")}" title="${t("favorite")}">${ICON.heart}</button>
        <button id="move-selected" aria-label="${t("moveToAlbum")}" title="${t("moveToAlbum")}">${ICON.folder}</button>
        <button id="pair-selected" aria-label="${t("pairHalfPhotos")}" title="${t("pairHalfPhotos")}">${ICON.pair}</button>
      </div>
    </div>
  </div>`);
  root.append(page);
  const body = page.querySelector("#body");
  const selectBtn = page.querySelector("#select");
  const selectionbar = page.querySelector("#selectionbar");
  let currentTab = "photos", currentAlbumId = null, selecting = false;
  let visiblePhotos = [], selected = new Set(), drag = null;
  let longPress = null, suppressClickUntil = 0;
  page.querySelector("#back").onclick = () => {
    if (currentAlbumId !== null) { currentAlbumId = null; openTab("albums"); }
    else go(origin);
  };
  // 概念稿 11：页签胶囊，选中深色实心
  const tabs = [...page.querySelectorAll("[data-tab]")];
  const paintTabs = (name) => tabs.forEach((b) => {
    const on = b.dataset.tab === name;
    b.setAttribute("aria-current", on ? "page" : "false");
    b.style.background = on ? "var(--ink)" : "";
    b.style.color = on ? "var(--bg)" : "";
    b.style.borderColor = on ? "var(--ink)" : "";
  });
  const selectedPhotos = () => [...new Map(visiblePhotos.filter((p) => selected.has(p.id))
    .flatMap((p) => p.pair || [p]).map((p) => [p.id, p])).values()];
  const paintSelection = () => {
    page.querySelector("#selection-count").textContent = t("selectedCount").replace("{n}", selected.size);
    page.querySelectorAll(".photo-tile").forEach((tile) => {
      const on = selected.has(Number(tile.dataset.id));
      tile.classList.toggle("selected", on);
      tile.setAttribute("aria-pressed", String(on));
    });
    for (const button of selectionbar.querySelectorAll("button")) button.disabled = !selected.size;
    const favoriteLabel = selected.size && selectedPhotos().every((p) => p.is_favorite)
      ? t("unfavorite") : t("favorite");
    const favoriteButton = page.querySelector("#favorite-selected");
    favoriteButton.setAttribute("aria-label", favoriteLabel);
    favoriteButton.title = favoriteLabel;
    const pairCandidates = selectedPhotos();
    page.querySelector("#pair-selected").disabled = pairCandidates.length !== 2 ||
      pairCandidates.some((p) => p.mode !== "normal" || p.halfframe_group_id);
  };
  const setSelecting = (value) => {
    selecting = value;
    selected = new Set();
    page.classList.toggle("album-selecting", selecting);
    selectionbar.hidden = !selecting;
    selectBtn.innerHTML = selecting ? ICON.close : ICON.check;
    selectBtn.setAttribute("aria-label", selecting ? t("cancel") : t("select"));
    selectBtn.title = selecting ? t("cancel") : t("select");
    paintSelection();
  };
  const refreshContent = () => {
    body.innerHTML = "";
    visiblePhotos = [];
    if (currentAlbumId !== null) showAlbum(currentAlbumId);
    else tab[currentTab]();
  };
  const openTab = (name) => {
    clearLongPress();
    currentTab = name;
    currentAlbumId = null;
    setSelecting(false);
    selectBtn.hidden = name !== "photos";
    paintTabs(name);
    refreshContent();
  };
  tabs.forEach((b) => (b.onclick = () => openTab(b.dataset.tab)));
  selectBtn.onclick = () => setSelecting(!selecting);

  // Long press enters selection; a subsequent drag (or the same mouse gesture) selects a range.
  const applyRange = (last) => {
    selected = new Set(drag.before);
    const left = Math.min(drag.anchor, last), right = Math.max(drag.anchor, last);
    for (let index = left; index <= right; index++) {
      const id = visiblePhotos[index]?.id;
      if (id === undefined) continue;
      if (drag.add) selected.add(id);
      else selected.delete(id);
    }
    paintSelection();
  };
  const clearLongPress = () => {
    if (longPress) {
      clearTimeout(longPress.timer);
      longPress.tile?.classList.remove("press-pending");
    }
    longPress = null;
  };
  const startDrag = (event, tile) => {
    const id = Number(tile.dataset.id);
    drag = { anchor: Number(tile.dataset.index), before: new Set(selected), add: !selected.has(id) };
    try { body.setPointerCapture(event.pointerId); } catch { /* pointer may have ended */ }
    applyRange(drag.anchor);
  };
  body.addEventListener("pointerdown", (event) => {
    if (event.button !== 0) return;
    const tile = event.target.closest(".photo-tile");
    if (!tile || !body.contains(tile)) return;
    if (selecting) {
      event.preventDefault();
      startDrag(event, tile);
      return;
    }
    clearLongPress();
    const startX = event.clientX, startY = event.clientY;
    tile.classList.add("press-pending");
    const timer = setTimeout(() => {
      tile.classList.remove("press-pending");
      longPress = null;
      setSelecting(true);
      suppressClickUntil = performance.now() + 800;
      startDrag(event, tile);
    }, 450);
    longPress = { timer, startX, startY, tile };
  });
  body.addEventListener("pointermove", (event) => {
    if (longPress && Math.hypot(event.clientX - longPress.startX,
      event.clientY - longPress.startY) > 10) clearLongPress();
    if (!drag) return;
    event.preventDefault();
    const bounds = body.getBoundingClientRect();
    if (event.clientY < bounds.top + 30) body.scrollTop -= 18;
    if (event.clientY > bounds.bottom - 30) body.scrollTop += 18;
    const tile = document.elementFromPoint(event.clientX, event.clientY)?.closest(".photo-tile");
    if (tile && body.contains(tile)) applyRange(Number(tile.dataset.index));
  });
  const endDrag = () => { clearLongPress(); drag = null; };
  body.addEventListener("pointerup", endDrag);
  body.addEventListener("pointercancel", endDrag);
  body.addEventListener("contextmenu", (event) => {
    const tile = event.target.closest(".photo-tile");
    if (!tile || !body.contains(tile)) return;
    event.preventDefault();
    clearLongPress();
    if (!selecting) setSelecting(true);
    const id = Number(tile.dataset.id);
    selected.add(id);
    suppressClickUntil = performance.now() + 800;
    paintSelection();
  });

  function photoGrid(photos, container) {
    const grid = el(`<div class="album-photo-grid"></div>`);
    const groups = new Map();
    for (const photo of photos) if (photo.halfframe_group_id) {
      const members = groups.get(photo.halfframe_group_id) || [];
      members.push(photo);
      groups.set(photo.halfframe_group_id, members);
    }
    const shown = new Set();
    for (const photo of photos) {
      if (shown.has(photo.id)) continue;
      const members = groups.get(photo.halfframe_group_id);
      const pair = members?.length === 2 ? [...members].sort((a, b) => a.id - b.id) : null;
      if (pair) pair.forEach((item) => shown.add(item.id));
      const p = pair ? { ...pair[0], pair } : photo;
      const index = visiblePhotos.push(p) - 1;
      const visual = pair ? `<span class="photo-pair ${p.orientation === "landscape" ? "photo-pair-vertical" : "photo-pair-horizontal"}">
        ${pair.map((item) => `<img src="${fileURL(item.thumb_url || item.rendered_url || item.url)}" loading="lazy" alt="">`).join("")}</span>`
        : `<img src="${fileURL(p.thumb_url || p.rendered_url || p.url)}" loading="lazy" alt="">`;
      const tile = el(`<button class="photo-tile${pair ? " photo-tile-pair" : ""}" data-id="${p.id}" data-index="${index}" aria-label="${t("photoNumber").replace("{n}", index + 1)}" aria-pressed="false">
        ${visual}
        <span class="photo-tile-check">✓</span>${p.is_favorite ? `<span class="photo-tile-heart">♥</span>` : ""}
      </button>`);
      tile.onclick = (event) => {
        if (selecting) {
          // Pointer selection is handled by the drag gesture. Keyboard and
          // assistive-tech clicks have detail 0 and must toggle the tile here.
          if (event.detail === 0) {
            if (selected.has(p.id)) selected.delete(p.id);
            else selected.add(p.id);
            paintSelection();
          }
          return;
        }
        if (performance.now() < suppressClickUntil) return;
        detail(p.id);
      };
      grid.append(tile);
    }
    container.append(grid);
    return grid;
  }

  function sheet(title, variant = "choice") {
    if (variant !== "more") page.querySelectorAll(".album-sheet-more-backdrop").forEach((item) => item.remove());
    const backdrop = el(`<div class="album-sheet-backdrop ${variant ? `album-sheet-${variant}-backdrop` : ""}">
      <div class="album-sheet ${variant ? `album-sheet-${variant}` : ""}" role="dialog" aria-modal="true">
        <div class="album-sheet-handle"></div>
        <div class="album-sheet-heading"><strong></strong><button aria-label="${t("close")}">×</button></div>
        <div class="album-sheet-content"></div>
      </div>${variant === "choice" ? `<button class="album-sheet-choice-cancel">${t("cancel")}</button>` : ""}</div>`);
    backdrop.querySelector("strong").textContent = title;
    backdrop.querySelector(".album-sheet-heading button").onclick = () => backdrop.remove();
    backdrop.querySelector(".album-sheet-choice-cancel")?.addEventListener("click", () => backdrop.remove());
    // 拖拽结束时指针常落在面板外：mousedown/mouseup 的公共祖先是 backdrop，
    // 若不抑制，拖完弹层会被 backdrop 的点击关闭误伤（C2 跟手暴露的真实缺陷）
    let suppressBackdropClick = false;
    backdrop.onclick = (event) => {
      if (event.target !== backdrop) return;
      if (suppressBackdropClick) { suppressBackdropClick = false; return; }
      backdrop.remove();
    };
    page.append(backdrop);
    const panel = backdrop.querySelector(".album-sheet");
    // C2：拖动 1:1 跟手，释放按位移/速度归位；中途反向与取消均回弹。
    // 跟手范围：把手/标题栏任意拖（落指时判定，指针捕获后 move 事件的 target 恒为面板），
    // 或内容已滚到顶时的下拉/上甩；内容可滚且不在顶时保持原生滚动。
    let startY = null, lastY = 0, lastT = 0, velocity = 0, following = false, onHandle = false;
    const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    const settle = () => {
      panel.style.transition = reduceMotion ? "none" : "transform .22s cubic-bezier(.25,.8,.3,1)";
      panel.style.transform = "";
    };
    panel.addEventListener("pointerdown", (event) => {
      if (event.target.closest("button,input,textarea,a,iframe")) return;
      startY = lastY = event.clientY; lastT = event.timeStamp; velocity = 0;
      following = false;
      onHandle = !!event.target.closest(".album-sheet-handle, .album-sheet-heading");
      try { panel.setPointerCapture(event.pointerId); } catch { /* browser gesture */ }
    });
    panel.addEventListener("pointermove", (event) => {
      if (startY == null) return;
      const dy = event.clientY - startY;
      if (!following && (onHandle || panel.scrollTop === 0
          || (dy < 0 && panel.scrollHeight <= panel.clientHeight))) {
        following = true;
        panel.style.transition = "none";
      }
      if (following) {
        // 已展开时只允许向下跟手；未展开双向跟手
        const offset = panel.classList.contains("expanded") ? Math.max(0, dy) : dy;
        panel.style.transform = `translateY(${offset}px)`;
        if (Math.abs(dy) > 6) suppressBackdropClick = true;   // 发生过拖动：抑制释放后的背景误点
      }
      const dt = event.timeStamp - lastT;
      if (dt > 0) {
        // 指数平滑速度：离散事件末段瞬时速度易尖峰，平滑后才可用于释放判定
        velocity = velocity * 0.7 + ((event.clientY - lastY) / dt) * 0.3;
      }
      lastY = event.clientY; lastT = event.timeStamp;
    });
    panel.addEventListener("pointerup", (event) => {
      if (startY == null) return;
      const moved = event.clientY - startY;
      const wasFollowing = following;
      startY = null; following = false;
      if (wasFollowing) settle();
      // 速度优先，其次位移：快上甩展开、快下甩收起/关闭（阈值与原语义一致）
      if (moved < -48 || velocity < -0.5) {
        panel.classList.add("expanded");
        panel.querySelector(".album-info-map")?.scrollIntoView({ block: "nearest", behavior: "smooth" });
      } else if ((moved > 64 || velocity > 0.5) && panel.scrollTop === 0) {
        if (panel.classList.contains("expanded")) panel.classList.remove("expanded");
        else backdrop.remove();
      }
    });
    panel.addEventListener("pointercancel", () => {
      if (startY == null) return;
      startY = null; following = false;
      settle();                                            // 取消触摸后复位
    });
    return { backdrop, content: backdrop.querySelector(".album-sheet-content") };
  }

  async function photoFiles(photos) {
    return Promise.all(photos.map(async (photo) => {
        const response = await fetch(fileURL(photo.rendered_url || photo.url));
        if (!response.ok) throw new Error(t("shareFailed"));
        const blob = await response.blob();
        return new File([blob], `photo-${photo.id}.${blob.type === "image/png" ? "png" : "jpg"}`,
          { type: blob.type || "image/jpeg" });
    }));
  }

  async function sharePhotos(photos) {
    if (!photos.length) return;
    try {
      const files = await photoFiles(photos);
      if (navigator.share && (!navigator.canShare || navigator.canShare({ files }))) {
        await navigator.share({ files, title: t("sharePhotos") });
        return;
      }
    } catch (error) {
      if (error.name === "AbortError") return;
      if (error.name !== "NotAllowedError") console.warn(error);
    }
    const { content } = sheet(t("sharePhotos"));
    content.append(el(`<p class="album-sheet-caption">${t("shareFallback")}</p>`));
    for (const photo of photos) {
      const link = el(`<a class="album-sheet-row" href="${fileURL(photo.rendered_url || photo.url)}" download="photo-${photo.id}.jpg"></a>`);
      link.textContent = t("downloadPhoto").replace("{n}", photo.id);
      content.append(link);
    }
  }

  async function saveToGallery(photos) {
    if (!photos.length) return;
    try {
      const files = await photoFiles(photos);
      if (navigator.share && (!navigator.canShare || navigator.canShare({ files }))) {
        await navigator.share({ files, title: t("saveToGallery") });
        return;
      }
    } catch (error) {
      if (error.name === "AbortError") return;
      if (error.name !== "NotAllowedError") console.warn(error);
    }
    const { content } = sheet(t("saveToGallery"));
    content.append(el(`<p class="album-sheet-caption">${t("saveToGalleryFallback")}</p>`));
    for (const photo of photos) {
      const link = el(`<a class="album-sheet-row" href="${fileURL(photo.rendered_url || photo.url)}" download="photo-${photo.id}.jpg"></a>`);
      link.textContent = t("savePhotoFile").replace("{n}", photo.id);
      content.append(link);
    }
  }

  async function chooseAlbum(ids) {
    const { albums } = await api.albums();
    const { backdrop, content } = sheet(t("moveToAlbum"));
    content.append(el(`<p class="album-sheet-caption">${t("albumKeepsOriginal")}</p>`));
    const place = async (albumId) => {
      try {
        await api.addAlbumPhotos(albumId, ids);
        if (currentAlbumId !== null && currentAlbumId !== albumId) {
          await Promise.all(ids.map((id) => api.removeAlbumPhoto(currentAlbumId, id)));
        }
        backdrop.remove();
        setSelecting(false);
        refreshContent();
      } catch (error) { alert(error.message); }
    };
    for (const album of albums) {
      const row = el(`<button class="album-sheet-row"></button>`);
      row.textContent = `${album.name} · ${formatCount("photosCount", album.photo_count)}`;
      row.onclick = () => place(album.id);
      content.append(row);
    }
    const newRow = el(`<div class="album-sheet-create"><input placeholder="${t("albumName")}" maxlength="80">
      <button class="btn primary">${t("createAlbum")}</button></div>`);
    newRow.querySelector("button").onclick = async () => {
      const name = newRow.querySelector("input").value.trim();
      if (!name) return;
      try {
        const album = await api.createAlbum(name);
        await place(album.id);
      } catch (error) { alert(error.message); }
    };
    content.append(newRow);
  }

  page.querySelector("#share-selected").onclick = () => sharePhotos(selectedPhotos());
  page.querySelector("#favorite-selected").onclick = async () => {
    const photos = selectedPhotos();
    const favorite = !photos.every((p) => p.is_favorite);
    try {
      await api.favorites(photos.map((p) => p.id), favorite);
      setSelecting(false);
      refreshContent();
    } catch (error) { alert(error.message); }
  };
  page.querySelector("#move-selected").onclick = () => chooseAlbum(selectedPhotos().map((p) => p.id));
  page.querySelector("#pair-selected").onclick = async () => {
    const photos = selectedPhotos();
    if (photos.length !== 2) return;
    try {
      await api.pairHalfPhotos(photos.map((p) => p.id).sort((a, b) => a - b));
      setSelecting(false); refreshContent();
    } catch (error) { alert(error.message); }
  };

  // Photo viewer keeps the image clear; secondary actions live in the menu.
  async function detail(id) {
    let p = await api.photo(id);
    const order = [...new Map(visiblePhotos.map((item) => [item.id, item])).values()];
    let partner = null;
    const initialItem = order.find((item) => item.id === id);
    if (initialItem?.pair) partner = await api.photo(initialItem.pair[1].id);
    const viewed = () => {
      for (const photo of partner ? [p, partner] : [p])
        api.recordPhotoView(photo.id).catch((error) => console.warn(error));
    };
    viewed();
    const opener = document.activeElement;
    const viewer = el(`<div class="album-viewer" role="dialog" aria-modal="true" aria-label="${t("photoInfo")}">
      <div class="album-viewer-top">
        <button class="album-viewer-circle" data-action="close" aria-label="${t("back")}" title="${t("back")}">‹</button>
        <div class="album-viewer-meta"><strong></strong><small></small></div>
        <button class="album-viewer-circle" data-action="more" aria-label="${t("more")}" title="${t("more")}">${ICON.more}</button>
      </div>
      <div class="album-viewer-stage"><img class="album-viewer-single" alt="">
        <div class="album-viewer-pair" hidden><img alt=""><img alt=""></div>
        <video autoplay loop muted playsinline hidden></video></div>
      <div class="album-viewer-bottom">
        <div class="album-viewer-thumbs" aria-label="${t("photos")}"></div>
        <div class="album-viewer-toolbar">
          <button data-action="share" aria-label="${t("share")}" title="${t("share")}">${ICON.share}</button>
          <div class="album-viewer-tools">
            <button data-action="favorite">${ICON.heart}</button>
            <button data-action="info" aria-label="${t("photoInfo")}" title="${t("photoInfo")}">${ICON.info}</button>
            <button data-action="film" aria-label="${t("filter")}" title="${t("filter")}">${ICON.sliders}</button>
          </div>
          <button data-action="delete" aria-label="${t("deletePhoto")}" title="${t("deletePhoto")}">${ICON.trash}</button>
        </div>
      </div>
    </div>`);
    const image = viewer.querySelector(".album-viewer-single");
    const pairStage = viewer.querySelector(".album-viewer-pair");
    const video = viewer.querySelector("video");
    const thumbnails = viewer.querySelector(".album-viewer-thumbs");
    const unmountObserver = new MutationObserver(() => {
      if (!page.isConnected) close();
    });
    unmountObserver.observe(root, { childList: true });
    const close = () => {
      document.removeEventListener("keydown", onKeydown);
      unmountObserver.disconnect();
      viewer.remove();
      page.classList.remove("album-viewing");
      opener?.focus?.();
    };
    const paint = () => {
      image.src = fileURL(p.rendered_url || p.url);
      viewer.style.setProperty("--viewer-ambient", `url("${fileURL(p.rendered_url || p.url)}")`);
      image.hidden = !!partner;
      pairStage.hidden = !partner;
      if (partner) {
        pairStage.classList.toggle("vertical", p.orientation === "landscape");
        pairStage.classList.toggle("horizontal", p.orientation !== "landscape");
        pairStage.querySelectorAll("img")[0].src = fileURL(p.rendered_url || p.url);
        pairStage.querySelectorAll("img")[1].src = fileURL(partner.rendered_url || partner.url);
      }
      viewer.querySelector(".album-viewer-meta strong").textContent = p.location_name || t("photos");
      viewer.querySelector(".album-viewer-meta small").textContent = p.created_at?.replace("T", " ") || "";
      video.hidden = !p.live_video_path;
      if (p.live_video_path) video.src = fileURL(p.live_video_path);
      else video.removeAttribute("src");
      const favorite = viewer.querySelector('[data-action="favorite"]');
      const allFavorite = p.is_favorite && (!partner || partner.is_favorite);
      favorite.classList.toggle("is-favorite", allFavorite);
      favorite.setAttribute("aria-label", allFavorite ? t("unfavorite") : t("favorite"));
      favorite.title = allFavorite ? t("unfavorite") : t("favorite");
      viewer.querySelector('[data-action="film"]').hidden = p.mode !== "normal";
      thumbnails.querySelectorAll("button").forEach((button) => {
        const active = Number(button.dataset.id) === p.id;
        button.classList.toggle("active", active);
        button.setAttribute("aria-current", active ? "true" : "false");
        if (active) button.scrollIntoView({ block: "nearest", inline: "center" });
      });
    };
    for (const item of order) {
      const button = el(`<button data-id="${item.id}" aria-label="${t("photoNumber").replace("{n}", order.indexOf(item) + 1)}">
        <img src="${fileURL(item.thumb_url || item.rendered_url || item.url)}" alt=""></button>`);
      button.onclick = async () => {
        try {
          p = await api.photo(item.id);
          partner = item.pair ? await api.photo(item.pair[1].id) : null;
          paint(); viewed();
        }
        catch (error) { alert(error.message); }
      };
      thumbnails.append(button);
    }
    thumbnails.hidden = order.length <= 1;
    const onKeydown = (event) => {
      if (document.querySelector(".album-sheet-backdrop")) return;
      if (event.key === "Escape") close();
      if (event.key === "ArrowLeft" || event.key === "ArrowRight") {
        const index = order.findIndex((item) => item.id === p.id);
        const next = order[index + (event.key === "ArrowRight" ? 1 : -1)];
        if (next) thumbnails.querySelector(`[data-id="${next.id}"]`)?.click();
      }
    };
    document.addEventListener("keydown", onKeydown);
    viewer.querySelector('[data-action="close"]').onclick = close;
    viewer.querySelector('[data-action="share"]').onclick = () => sharePhotos(partner ? [p, partner] : [p]);
    viewer.querySelector('[data-action="favorite"]').onclick = async () => {
      try {
        const favorite = !(p.is_favorite && (!partner || partner.is_favorite));
        await api.favorites(partner ? [p.id, partner.id] : [p.id], favorite);
        p.is_favorite = favorite;
        if (partner) partner.is_favorite = favorite;
        paint(); refreshContent();
      } catch (error) { alert(error.message); }
    };
    viewer.querySelector('[data-action="info"]').onclick = () => {
      const { backdrop, content } = sheet(t("photoInfo"), "info");
      const description = el(`<button class="album-info-description"></button>`);
      description.textContent = p.note || t("addDescription");
      description.onclick = () => {
        const editor = sheet(t("addDescription"));
        const form = el(`<div class="album-metadata-form"><textarea maxlength="2000"></textarea>
          <button class="btn primary">${t("save")}</button></div>`);
        form.querySelector("textarea").value = p.note || "";
        form.querySelector("button").onclick = async () => {
          try {
            p = await api.photoNote(p.id, form.querySelector("textarea").value.trim());
            description.textContent = p.note || t("addDescription");
            editor.backdrop.remove();
          } catch (error) { alert(error.message); }
        };
        editor.content.append(form);
      };
      content.append(description);
      const info = el(`<section class="album-info-card">
        <div class="album-info-date"><div><strong></strong><small></small></div>
          <button class="album-info-link" id="adjust-date">${t("adjust")}</button></div>
        <div class="album-info-device"><strong></strong><span></span></div>
        <div class="album-info-optics"><span></span><small></small></div>
        <div class="album-info-exposure"></div></section>`);
      let dateLabel = p.created_at?.replace("T", " ") || "—";
      try { dateLabel = new Intl.DateTimeFormat(localeTag(),
        { dateStyle: "full", timeStyle: "short" }).format(new Date(p.created_at)); } catch { /* ISO fallback */ }
      info.querySelector(".album-info-date strong").textContent = dateLabel;
      info.querySelector(".album-info-date small").textContent =
        (p.url || "").split("/").pop() || `${t("photoNumber").replace("{n}", p.id)}`;
      info.querySelector(".album-info-device strong").textContent = p.camera_model || t("webCamera");
      info.querySelector(".album-info-device span").textContent =
        (p.url || "").split(".").pop()?.toUpperCase() || "—";
      info.querySelector(".album-info-optics span").textContent = p.focal_length_mm
        ? `${p.focal_length_mm} mm  ƒ${valueOrDash(p.aperture)}` : t("cameraMetadataUnavailable");
      const pixels = p.pixel_width && p.pixel_height
        ? `${decimal((p.pixel_width * p.pixel_height) / 1e6)} MP · ${p.pixel_width} × ${p.pixel_height}` : "—";
      info.querySelector(".album-info-optics small").textContent = `${pixels} · ${sizeLabel(p.file_size)}`;
      const exposure = [
        `ISO ${valueOrDash(p.iso)}`,
        valueOrDash(p.focal_length_mm, " mm"),
        `${p.capture_ev == null ? "—" : decimal(Number(p.capture_ev))} EV`,
        `ƒ${valueOrDash(p.aperture)}`,
        shutterLabel(p.shutter_seconds),
      ];
      for (const value of exposure) {
        const cell = el(`<span></span>`); cell.textContent = value;
        info.querySelector(".album-info-exposure").append(cell);
      }
      const editMetadata = () => {
        const editor = sheet(t("adjust"));
        const form = el(`<div class="album-metadata-form">
          <label>${t("captureTime")}<input type="datetime-local" id="taken"></label>
          <label>${t("capturePlace")}<input type="text" id="place" maxlength="120"></label>
          <button class="btn primary" id="save">${t("save")}</button></div>`);
        form.querySelector("#taken").value = p.created_at?.slice(0, 16) || "";
        form.querySelector("#place").value = p.location_name || "";
        form.querySelector("#save").onclick = async () => {
          try {
            const created_at = form.querySelector("#taken").value;
            if (!created_at) return;
            p = await api.photoMetadata(p.id, {
              created_at, location_name: form.querySelector("#place").value.trim(),
            });
            editor.backdrop.remove(); backdrop.remove();
            paint(); refreshContent();
            viewer.querySelector('[data-action="info"]').click();
          } catch (error) { alert(error.message); }
        };
        editor.content.append(form);
      };
      info.querySelector("#adjust-date").onclick = editMetadata;
      content.append(info);
      const map = el(`<section class="album-info-map"><div class="album-info-map-frame"></div>
        <div class="album-info-map-row"><strong></strong><button class="album-info-link">${t("adjust")}</button></div></section>`);
      map.querySelector(".album-info-map-row strong").textContent =
        p.location_name || (p.lat != null ? `${p.lat.toFixed(4)}, ${p.lng.toFixed(4)}` : t("noLocationRecorded"));
      map.querySelector(".album-info-map-row button").onclick = editMetadata;
      if (p.lat != null && p.lng != null) {
        const bounds = [p.lng - .008, p.lat - .005, p.lng + .008, p.lat + .005].join(",");
        const src = new URL("https://www.openstreetmap.org/export/embed.html");
        src.searchParams.set("bbox", bounds);
        src.searchParams.set("layer", "mapnik");
        src.searchParams.set("marker", `${p.lat},${p.lng}`);
        const frame = el(`<iframe loading="lazy" title="${t("photoMap")}"></iframe>`);
        frame.src = src.toString();
        map.querySelector(".album-info-map-frame").append(frame);
      } else {
        map.classList.add("no-location");
        map.querySelector(".album-info-map-frame").textContent = t("locationMissingHint");
      }
      content.append(map);
      const entries = [...(p.memory_entries || []), ...(partner?.memory_entries || [])]
        .sort((a, b) => b.id - a.id);
      const history = el(`<div class="album-memory-history album-info-card"><h3>${t("pastMemories")}</h3></div>`);
      if (!entries.length) history.append(el(`<p class="album-sheet-caption">${t("noMemoryEntries")}</p>`));
      for (const entry of entries) {
        const card = el(`<article class="album-memory-entry"><time></time><strong>${t("memoryEntryLabel")}</strong>
          <p hidden></p><div></div></article>`);
        card.querySelector("time").textContent = entry.created_at?.replace("T", " ") || "";
        const text = card.querySelector("p");
        text.hidden = !entry.text;
        text.textContent = entry.text || "";
        for (const sticker of entry.stickers || []) {
          const chip = el(`<span class="album-memory-sticker"></span>`);
          chip.textContent = sticker;
          card.querySelector("div").append(chip);
        }
        history.append(card);
      }
      content.append(history);
    };
    let stageStartY = null;
    const stage = viewer.querySelector(".album-viewer-stage");
    stage.addEventListener("dragstart", (event) => event.preventDefault());
    stage.addEventListener("pointerdown", (event) => {
      stageStartY = event.clientY;
      try { stage.setPointerCapture(event.pointerId); } catch { /* browser gesture */ }
    });
    stage.addEventListener("pointerup", (event) => {
      if (stageStartY != null && stageStartY - event.clientY > 65)
        viewer.querySelector('[data-action="info"]').click();
      stageStartY = null;
    });
    viewer.querySelector('[data-action="film"]').onclick = async () => {
      const { backdrop, content } = sheet(t("filter"));
      const films = await api.films();
      for (const option of [{ id: null, name: t("noFilter") }, ...films]) {
        const row = el(`<button class="album-sheet-row"></button>`);
        row.innerHTML = `<span class="album-choice-check">${option.id === p.film_id ? "✓" : ""}</span><span></span>`;
        row.lastElementChild.textContent = option.name;
        row.onclick = async () => {
          try {
            p = await api.regrade(p.id, option.id);
            if (partner) partner = await api.regrade(partner.id, option.id);
            backdrop.remove();
            paint(); refreshContent();
          } catch (error) { alert(error.message); }
        };
        content.append(row);
      }
    };
    viewer.querySelector('[data-action="more"]').onclick = () => {
      const openMenu = page.querySelector(".album-sheet-more-backdrop");
      if (openMenu) { openMenu.remove(); return; }
      const { backdrop, content } = sheet(t("more"), "more");
      const add = (label, icon, action) => {
        const row = el(`<button class="album-sheet-row"></button>`);
        row.innerHTML = `<span></span>${icon}`;
        row.querySelector("span").textContent = label;
        row.onclick = () => { backdrop.remove(); action(); };
        content.append(row);
      };
      const ids = partner ? [p.id, partner.id] : [p.id];
      add(t("moveToAlbum"), ICON.folder, () => chooseAlbum(ids));
      add(t("assignTrip"), ICON.trip, async () => {
        const { trips } = await api.trips();
        const tripSheet = sheet(t("assignTrip"));
        for (const trip of trips) {
          const row = el(`<button class="album-sheet-row"></button>`);
          row.textContent = trip.name;
          row.onclick = async () => {
            try { await api.assign(trip.id, ids); tripSheet.backdrop.remove(); }
            catch (error) { alert(error.message); }
          };
          tripSheet.content.append(row);
        }
        const create = el(`<div class="album-sheet-create"><input maxlength="80" placeholder="${t("newTrip")}"><button class="btn primary">${t("create")}</button></div>`);
        create.querySelector("button").onclick = async () => {
          const name = create.querySelector("input").value.trim();
          if (!name) return;
          try {
            const trip = await api.createTrip({ name });
            await api.assign(trip.id, ids);
            tripSheet.backdrop.remove();
          } catch (error) { alert(error.message); }
        };
        tripSheet.content.append(create);
      });
      add(t("saveToGallery"), ICON.gallery, () => saveToGallery(partner ? [p, partner] : [p]));
    };
    viewer.querySelector('[data-action="delete"]').onclick = () => {
      const { backdrop, content } = sheet(t("deletePhoto"), "confirm");
      const actions = el(`<div class="album-confirm-actions"><div class="album-confirm-main">
          <strong>${t("deletePhoto")}</strong><p>${partner ? t("deletePairConfirm") : t("deleteConfirm")}</p>
          <button class="album-confirm-delete">${t("deletePhoto")}</button></div>
        <button class="album-confirm-cancel">${t("cancel")}</button></div>`);
      actions.querySelector(".album-confirm-cancel").onclick = () => backdrop.remove();
      actions.querySelector(".album-confirm-delete").onclick = async () => {
        try {
          for (const photo of partner ? [p, partner] : [p]) await api.deletePhoto(photo.id);
          backdrop.remove(); close(); refreshContent();
        } catch (error) { alert(error.message); }
      };
      content.append(actions);
    };
    page.classList.add("album-viewing");
    page.append(viewer);
    paint();
    viewer.querySelector('[data-action="close"]').focus();
  }

  const tab = {
    async photos() {
      body.innerHTML = "";
      visiblePhotos = [];
      const { days } = await api.photos({ group_by: "day" });
      for (const d of days) {
        if (currentTab !== "photos" || currentAlbumId !== null) return;
        const heading = el(`<p style="margin:14px 0 8px"><strong></strong>
          <span class="tag" style="margin-left:8px"></span></p>`);
        heading.querySelector("strong").textContent = d.date;
        heading.querySelector("span").textContent = d.locations.join(" · ");
        body.append(heading);
        photoGrid(d.photos, body);
      }
      if (currentTab !== "photos" || currentAlbumId !== null) return;
      if (!days.length) body.append(el(`<p class="tag" style="margin-top:40px;text-align:center">${t("noPhotos")}</p>`));
    },

    async albums() {
      body.innerHTML = "";
      visiblePhotos = [];
      selectBtn.hidden = true;
      const create = el(`<div class="album-create-row">
        <input id="album-name" placeholder="${t("albumName")}" maxlength="80">
        <button class="btn primary" id="create-album">${t("createAlbum")}</button>
      </div>`);
      body.append(create);
      create.querySelector("button").onclick = async () => {
        const name = create.querySelector("input").value.trim();
        if (!name) return;
        try {
          const album = await api.createAlbum(name);
          showAlbum(album.id);
        } catch (error) { alert(error.message); }
      };
      const { albums } = await api.albums();
      if (currentTab !== "albums" || currentAlbumId !== null) return;
      if (!albums.length) body.append(el(`<p class="tag album-empty">${t("noAlbums")}</p>`));
      for (const album of albums) {
        const card = el(`<button class="album-card">
          <span class="album-card-cover"></span>
          <span class="album-card-copy"><strong></strong><small></small></span>
          <span class="album-card-chevron">›</span>
        </button>`);
        if (album.cover_url) card.querySelector(".album-card-cover").append(
          el(`<img src="${fileURL(album.cover_url)}" alt="">`));
        card.querySelector("strong").textContent = album.name;
        card.querySelector("small").textContent = formatCount("photosCount", album.photo_count);
        card.onclick = () => showAlbum(album.id);
        body.append(card);
      }
    },

    async trips() {
      const [{ suggestions }, { trips }] = await Promise.all([api.suggest(), api.trips()]);
      for (const s of suggestions) {
        const card = el(`<div style="padding:12px;margin:10px 0;display:flex;justify-content:space-between;
          align-items:center;border-radius:12px;color:#6a5f47;
          background:linear-gradient(120deg,#e8ddc2,#dfd2b0)">
          <span>${t("suggestTrip").replace("{loc}", s.location_name).replace("{n}", s.photo_count).replace("{name}", s.name)}</span>
          <button class="btn primary">${t("create")}</button></div>`);
        card.querySelector("button").onclick = async () => {
          await api.createTrip({ name: s.name, start_date: s.start_date, end_date: s.end_date });
          body.innerHTML = ""; tab.trips();
        };
        body.append(card);
      }
      body.append(el(`<div style="display:flex;gap:8px;margin:10px 0">
        <input id="tn" placeholder="${t("newTrip")}" class="btn" style="border-radius:8px;flex:1">
        <button class="btn" id="tc">${t("create")}</button></div>`));
      body.querySelector("#tc").onclick = async () => {
        const name = body.querySelector("#tn").value.trim();
        if (name) { await api.createTrip({ name }); body.innerHTML = ""; tab.trips(); }
      };
      for (const tr of trips) {
        const row = el(`<div class="glass" style="padding:12px;margin:8px 0;cursor:pointer">
          <strong>${tr.name}</strong> <span class="tag">${tr.start_date || ""} ~ ${tr.end_date || ""} · ${formatCount("photosCount", tr.photo_count)}</span></div>`);
        row.onclick = async () => {
          const full = await api.trip(tr.id);
          body.innerHTML = "";
          body.append(el(`<p style="margin:12px 0"><strong>${full.name}</strong></p>`));
          const grid = el(`<div style="display:grid;grid-template-columns:repeat(3,1fr);gap:3px"></div>`);
          for (const p of full.photos) {
            const cell = el(`<div style="position:relative">
              <img src="${fileURL(p.thumb_url || p.rendered_url || p.url)}" style="width:100%;aspect-ratio:1;object-fit:cover;border-radius:6px">
              <button style="position:absolute;top:4px;right:4px" class="btn">${t("remove")}</button></div>`);
            cell.querySelector("button").onclick = async () => {
              await api.assign(tr.id, [p.id], true); body.innerHTML = ""; tab.trips();
            };
            grid.append(cell);
          }
          body.append(grid);
        };
        body.append(row);
      }
    },

    async map() {
      body.append(el(`<div id="map" style="height:100%;border-radius:12px"></div>`));
      if (!document.getElementById("leaflet-css")) {
        document.head.append(el(`<link id="leaflet-css" rel="stylesheet"
          href="https://unpkg.com/leaflet@1.9.4/dist/leaflet.css">`));
        await new Promise((res) => {
          const s = document.createElement("script");
          s.src = "https://unpkg.com/leaflet@1.9.4/dist/leaflet.js";
          s.onload = res; document.head.append(s);
        });
      }
      const map = L.map("map").setView([30.5, 114.3], 4);
      L.tileLayer("https://tile.openstreetmap.org/{z}/{x}/{y}.png", { attribution: "© OSM" }).addTo(map);
      const { points } = await api.geo();
      for (const p of points) {
        L.marker([p.lat, p.lng]).addTo(map)
          .bindPopup(`<img src="${fileURL(p.url)}" style="width:140px"><br>${p.location_name || ""}`);
      }
      if (points.length) map.setView([points[0].lat, points[0].lng], 10);
    },
  };
  async function showAlbum(albumId) {
    currentTab = "albums";
    currentAlbumId = albumId;
    setSelecting(false);
    selectBtn.hidden = false;
    paintTabs("albums");
    body.innerHTML = "";
    visiblePhotos = [];
    try {
      const album = await api.album(albumId);
      if (currentAlbumId !== albumId) return;
      const header = el(`<div class="album-detail-header">
        <div><h2></h2><span class="tag"></span></div>
        <button class="btn" id="rename">${t("renameAlbum")}</button>
      </div>`);
      header.querySelector("h2").textContent = album.name;
      header.querySelector(".tag").textContent = formatCount("photosCount", album.photos.length);
      header.querySelector("#rename").onclick = () => {
        const { backdrop, content } = sheet(t("renameAlbum"));
        const form = el(`<div class="album-sheet-create"><input maxlength="80">
          <button class="btn primary">${t("save")}</button></div>`);
        form.querySelector("input").value = album.name;
        form.querySelector("button").onclick = async () => {
          const name = form.querySelector("input").value.trim();
          if (!name) return;
          try { await api.renameAlbum(albumId, name); backdrop.remove(); showAlbum(albumId); }
          catch (error) { alert(error.message); }
        };
        content.append(form);
      };
      body.append(header);
      if (album.photos.length) photoGrid(album.photos, body);
      else body.append(el(`<p class="tag album-empty">${t("albumEmpty")}</p>`));
    } catch (error) { alert(error.message); }
  }
  openTab("photos");
  applyLanguage(page);
}
