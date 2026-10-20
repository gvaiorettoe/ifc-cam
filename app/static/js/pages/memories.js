import { showAlert as alert } from "../dialogs.js";
import { api, fileURL } from "../api.js";
import { el, go } from "../main.js";
import { t, formatCount } from "../i18n.js";

const STICKERS = ["❤️", "✨", "🌸", "☀️", "🎞️", "✈️", "🥹", "🌙", "🎉", "🌈", "🌊", "🌿",
  "⭐", "🫶", "🍀", "☕", "🎂", "🐈", "🏔️", "🌆", "💛", "📍", "🎵", "🧸"];

function entryCard(entry) {
  const card = el(`<article class="memory-entry"><time></time><strong>${t("memoryEntryLabel")}</strong>
    <p class="memory-entry-text" hidden></p><div class="memory-entry-stickers"></div></article>`);
  card.querySelector("time").textContent = entry.created_at?.replace("T", " ") || "";
  const note = card.querySelector(".memory-entry-text");
  note.hidden = !entry.text;
  note.textContent = entry.text || "";
  for (const sticker of entry.stickers || []) {
    const chip = el(`<span class="memory-sticker-chip"></span>`);
    chip.textContent = sticker;
    card.querySelector(".memory-entry-stickers").append(chip);
  }
  return card;
}

export async function renderMemories(root, params) {
  const memoryId = params.get("memory");
  const page = el(`<div class="page memories-page"><div class="page-topbar">
    <button class="page-back" id="back" aria-label="${t("back")}">‹</button>
    <strong class="page-topbar-title">${t("memories")}</strong></div>
    <div class="memories-content" id="content"></div></div>`);
  root.append(page);
  page.querySelector("#back").onclick = () => go(memoryId && params.get("from") !== "home"
    ? "/memories" : "/");
  const content = page.querySelector("#content");

  if (!memoryId) {
    const { memories } = await api.memories();
    if (!memories.length) {
      content.append(el(`<p class="memories-empty">${t("noMemories")}</p>`));
      return;
    }
    const labels = { day: t("memoryDay"), place: t("memoryPlace"), album: t("memoryAlbum"),
      trip: t("memoryTrip"), moment: t("memoryMoment") };
    for (const memory of memories) {
      const card = el(`<button class="memory-card"><img alt=""><span class="memory-card-gradient"></span>
        <span class="memory-card-copy"><small></small><strong></strong><em></em></span></button>`);
      card.querySelector("img").src = fileURL(memory.cover_url);
      card.querySelector("small").textContent = labels[memory.kind] || "";
      card.querySelector("strong").textContent = memory.title;
      card.querySelector("em").textContent = formatCount("photosCount", memory.photo_count);
      card.onclick = () => go(`/memories?memory=${encodeURIComponent(memory.id)}`);
      content.append(card);
    }
    return;
  }

  const memory = await api.memory(memoryId).catch(() => null);
  if (!memory) { go("/memories"); return; }
  let photoIndex = 0, stickers = [], loadVersion = 0;
  const detail = el(`<div class="memory-detail">
    <div class="memory-heading"><h1></h1><span></span></div>
    <div class="memory-stage"><img id="memory-photo" alt=""></div>
    <div class="memory-navigation"><button id="prev" aria-label="${t("previous")}">‹</button>
      <span id="photo-count"></span><button id="next" aria-label="${t("next")}">›</button></div>
    <div class="memory-compose"><strong>${t("writeMemory")}</strong>
      <textarea id="memory-text" maxlength="500" placeholder="${t("memoryTextHint")}"></textarea>
      <div id="selected-stickers" class="memory-selected-stickers"></div>
      <div class="memory-emoji-panel"><span>${t("addEmoji")}</span><div id="emoji-choices"></div></div>
      <div class="memory-custom-sticker"><input id="custom-sticker" maxlength="24" placeholder="${t("customStickerHint")}">
        <button id="add-custom" aria-label="${t("addSticker")}">＋</button></div>
      <button class="btn primary memory-save" id="save-memory">${t("saveMemory")}</button></div>
    <div class="memory-history"><h2>${t("pastMemories")}</h2><div id="memory-entries"></div></div>
  </div>`);
  content.append(detail);
  detail.querySelector("h1").textContent = memory.title;
  detail.querySelector(".memory-heading span").textContent =
    formatCount("photosCount", memory.photos.length);
  const paintStickers = () => {
    const selected = detail.querySelector("#selected-stickers");
    selected.replaceChildren();
    for (const [index, value] of stickers.entries()) {
      const chip = el(`<button class="memory-sticker-chip" aria-label="${t("remove")}"></button>`);
      chip.textContent = `${value} ×`;
      chip.onclick = () => { stickers.splice(index, 1); paintStickers(); };
      selected.append(chip);
    }
  };
  const paintEntries = (entries) => {
    const list = detail.querySelector("#memory-entries");
    list.replaceChildren();
    for (const entry of entries) list.append(entryCard(entry));
    if (!entries.length) list.append(el(`<p class="memories-empty">${t("noMemoryEntries")}</p>`));
  };
  const paint = async () => {
    const version = ++loadVersion;
    const photo = memory.photos[photoIndex];
    detail.querySelector("#memory-photo").src = fileURL(photo.rendered_url || photo.url);
    detail.querySelector("#photo-count").textContent = `${photoIndex + 1} / ${memory.photos.length}`;
    detail.querySelector("#prev").disabled = photoIndex === 0;
    detail.querySelector("#next").disabled = photoIndex === memory.photos.length - 1;
    detail.querySelector("#memory-text").value = "";
    stickers = []; paintStickers();
    try {
      const full = await api.photo(photo.id);
      if (version === loadVersion && page.isConnected) paintEntries(full.memory_entries || []);
    } catch (error) { if (version === loadVersion) console.warn(error); }
  };
  for (const value of STICKERS) {
    const button = el(`<button class="memory-emoji-choice" aria-label="${t("addSticker")}"></button>`);
    button.textContent = value;
    button.onclick = () => { if (stickers.length < 20) { stickers.push(value); paintStickers(); } };
    detail.querySelector("#emoji-choices").append(button);
  }
  const addCustom = () => {
    const input = detail.querySelector("#custom-sticker");
    const value = input.value.trim();
    if (!value || stickers.length >= 20) return;
    stickers.push(value); input.value = ""; paintStickers();
  };
  detail.querySelector("#add-custom").onclick = addCustom;
  detail.querySelector("#custom-sticker").onkeydown = (event) => {
    if (event.key === "Enter") { event.preventDefault(); addCustom(); }
  };
  detail.querySelector("#save-memory").onclick = async () => {
    const photoId = memory.photos[photoIndex].id;
    const text = detail.querySelector("#memory-text").value.trim();
    if (!text && !stickers.length) { detail.querySelector("#memory-text").focus(); return; }
    const button = detail.querySelector("#save-memory");
    button.disabled = true;
    try {
      const entry = await api.addPhotoMemory(photoId, { memory_id: memory.id, text, stickers });
      if (photoId === memory.photos[photoIndex].id) {
        const list = detail.querySelector("#memory-entries");
        list.querySelector(".memories-empty")?.remove();
        list.prepend(entryCard(entry));
        detail.querySelector("#memory-text").value = "";
        stickers = []; paintStickers();
      }
    } catch (error) { alert(error.message); }
    finally { button.disabled = false; }
  };
  detail.querySelector("#prev").onclick = () => { photoIndex--; paint(); };
  detail.querySelector("#next").onclick = () => { photoIndex++; paint(); };
  if (memory.stickers?.length) {
    const legacy = el(`<div class="memory-legacy"><span>${t("earlierStickers")}</span><div></div></div>`);
    for (const sticker of memory.stickers) {
      const chip = el(`<span class="memory-sticker-chip"></span>`);
      chip.textContent = sticker.emoji;
      legacy.querySelector("div").append(chip);
    }
    detail.querySelector(".memory-history").append(legacy);
  }
  paint();
}
