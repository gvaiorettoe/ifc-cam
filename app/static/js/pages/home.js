import { api } from "../api.js";
import { el, go } from "../main.js";
import { applyLanguage, t } from "../i18n.js";

const homeIcon = {
  settings: `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M10 2.75h4l.55 2.16 1.56.65 1.91-1.15 2.83 2.83-1.15 1.91.65 1.56L22.5 11v2l-2.16.55-.65 1.56 1.15 1.91-2.83 2.83-1.91-1.15-1.56.65L14 21.5h-4l-.55-2.16-1.56-.65-1.91 1.15-2.83-2.83 1.15-1.91-.65-1.56L1.5 13v-2l2.16-.55.65-1.56-1.15-1.91 2.83-2.83 1.91 1.15 1.56-.65L10 2.75Z"/><circle cx="12" cy="12" r="3"/></svg>`,
  album: `<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="3" y="3" width="18" height="18" rx="3"/><circle cx="9" cy="9" r="1.5"/><path d="m4 18 5-5 3 3 3-4 5 6"/></svg>`,
  shelf: `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M3 19h18M5 4v14m14-14v14M7 7h10M7 14h10"/><rect x="8" y="8" width="3" height="6" rx=".7"/><rect x="13" y="8" width="3" height="6" rx=".7"/></svg>`,
};

export function renderHome(root) {
  const page = el(`<div class="page home-page">
    <header class="home-header">
      <span class="home-mark">FRAME <b>36</b></span>
      <button class="home-settings" id="settings" aria-label="${t("settings")}">${homeIcon.settings}</button>
    </header>
    <main class="home-content">
      <div class="home-intro">
        <span class="home-eyebrow">CAMERA / JOURNAL</span>
        <h1 data-i18n="appName">胶片相机</h1>
        <p data-i18n="slogan">把每一卷，都当成最后一卷</p>
      </div>
      <div class="home-actions">
        <button class="home-action home-action-normal" id="normal">
          <span class="home-action-number">01 / DIGITAL</span>
          <span class="home-action-title" data-i18n="normalMode">普通模式</span>
          <svg class="home-action-art" viewBox="0 0 146 108" aria-hidden="true"><path d="M22 31V18h16m63 0h16v13M22 76v13h16m63 0h16V76"/><path d="M35 53h69M69.5 26v54"/><circle cx="69.5" cy="53" r="14"/><path d="M105 38l9-9m-5 17 12-3"/></svg>
          <span class="home-action-arrow">↗</span>
        </button>
        <button class="home-action home-action-film" id="film">
          <span class="home-action-number">02 / FILM</span>
          <span class="home-action-title" data-i18n="filmMode">胶片模式</span>
          <svg class="home-action-art" viewBox="0 0 146 108" aria-hidden="true"><circle cx="44" cy="53" r="24"/><circle cx="44" cy="53" r="8"/><path d="M67 41c17-5 33-4 52 0v32c-20-4-37-5-52 0M78 40v34m30-34v34M79 49h28m-28 16h28"/><path d="M83 46v3m10-3v3m10-3v3M83 65v3m10-3v3m10-3v3"/></svg>
          <span class="home-action-arrow">↗</span>
        </button>
      </div>
      <button class="home-memory-card" id="memories">
        <img alt="" id="memory-cover" hidden>
        <span class="home-memory-copy"><small data-i18n="memories">回忆</small>
          <strong id="memory-title"></strong></span>
        <span class="home-memory-arrow" aria-hidden="true">›</span>
      </button>
    </main>
    <nav class="home-nav">
      <button id="album"><span>${homeIcon.album}</span><span data-i18n="album">相册</span></button>
      <button id="shelf"><span>${homeIcon.shelf}</span><span data-i18n="shelf">胶卷册</span></button>
    </nav>
  </div>`);
  page.querySelector("#normal").onclick = () => go("/shoot/normal");
  page.querySelector("#film").onclick = async () => {
    // 有在拍卷直接回拍摄页（技术修正 #9），没有才进选卷页
    try {
      const shooting = (await api.rolls()).rolls.find((r) => r.status === "shooting");
      go(shooting ? `/shoot/film?roll=${shooting.id}` : "/films");
    } catch (error) {
      console.warn("Could not load active roll", error);
      go("/films"); // 选卷页展示可重试错误，避免首页按钮静默无反应
    }
  };
  page.querySelector("#album").onclick = () => go("/album?from=home");
  page.querySelector("#shelf").onclick = () => go("/shelf?from=home");
  page.querySelector("#settings").onclick = () => go("/settings");
  const memoryCard = page.querySelector("#memories");
  memoryCard.querySelector("#memory-title").textContent = t("noMemories");
  memoryCard.onclick = () => go("/memories");
  api.memories().then(({ memories }) => {
    if (!page.isConnected || !memories.length) return;
    const memory = memories[0];
    memoryCard.querySelector("#memory-title").textContent = memory.title;
    const cover = memoryCard.querySelector("#memory-cover");
    if (memory.cover_url) {
      cover.src = `/media/${memory.cover_url}`;
      cover.hidden = false;
    }
    memoryCard.onclick = () => go(`/memories?memory=${encodeURIComponent(memory.id)}&from=home`);
  }).catch(() => {});
  applyLanguage(page);
  root.append(page);
}
