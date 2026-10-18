import { api, fileURL, previewBlob } from "../api.js";
import { el, go } from "../main.js";
import { t, applyLanguage } from "../i18n.js";

export async function renderNormal(root) {
  let filmId = localStorage.getItem("normal.film") || "";
  let flash = "auto", live = false;
  // 决策 #29：半格三模式选一（整格/双影/随手记）
  let halfMode = localStorage.getItem("normal.halfMode") || "full";
  let stream = null;

  const page = el(`<div class="page shoot-page">
    <div class="shoot-topbar" style="position:relative;display:flex;justify-content:center;gap:10px;padding:10px">
      <button class="bkbtn" id="home" aria-label="返回"
        style="position:absolute;left:8px;top:50%;transform:translateY(-50%)">‹</button>
      <button class="btn" id="flash"></button>
      <button class="btn" id="live"></button>
      <button class="btn" id="half"></button>
    </div>
    <div class="viewfinder" style="margin:2px 12px;border-radius:14px"><video autoplay playsinline muted></video>
      <div style="position:absolute;left:50%;top:50%;transform:translate(-50%,-50%);width:64px;height:64px;
        border:1.5px solid rgba(255,255,255,.85);border-radius:6px;pointer-events:none"></div>
      <div id="flashlayer" style="position:absolute;inset:0;background:#fff;opacity:0;pointer-events:none;transition:opacity .25s"></div>
    </div>
    <div class="glass shoot-bar" style="margin:10px;display:flex;align-items:center;justify-content:space-between;padding:12px">
      <img id="thumb" width="52" height="52" style="border-radius:10px;object-fit:cover;background:var(--hairline)" alt="">
      <button id="shutter" aria-label="快门" style="width:72px;height:72px;border-radius:50%;
        border:3px solid var(--ink);background:transparent;display:flex;align-items:center;justify-content:center;padding:0">
        <i style="width:58px;height:58px;border-radius:50%;background:#fdfbf4;display:block;
          box-shadow:inset 0 0 0 1px rgba(0,0,0,.08)"></i>
      </button>
      <button class="btn" id="filmbtn" aria-label="${t("filmSim")}" style="font-size:22px;padding:8px 12px">🎞</button>
    </div>
  </div>`);
  root.append(page);

  // 文案同步就绪，摄像头并行初始化（权限未决期间顶栏按钮不留空）
  const video = page.querySelector("video");
  const flashLabel = () => ({ off: t("flashOff"), on: t("flashOn"), auto: t("flashAuto") })[flash];
  const flashBtn = page.querySelector("#flash");
  flashBtn.textContent = flashLabel();
  flashBtn.onclick = () => {
    flash = { off: "on", on: "auto", auto: "off" }[flash];
    flashBtn.textContent = flashLabel();
  };
  const liveBtn = page.querySelector("#live");
  const liveLabel = () => `${t("live")} ${live ? t("on") : t("off")}`;
  liveBtn.textContent = liveLabel();
  liveBtn.onclick = () => { live = !live; liveBtn.textContent = liveLabel(); };
  const halfLabel = () => ({ full: t("modeFull"), twin: t("modeTwin"), note: t("modeNote") })[halfMode];
  const halfBtn = page.querySelector("#half");
  halfBtn.textContent = halfLabel();
  halfBtn.onclick = () => {
    halfMode = { full: "twin", twin: "note", note: "full" }[halfMode];
    localStorage.setItem("normal.halfMode", halfMode);
    halfBtn.textContent = halfLabel();
  };
  navigator.mediaDevices.getUserMedia({ video: { facingMode: "environment" } })
    .then((s) => { stream = s; video.srcObject = s; })
    .catch(() => page.querySelector(".viewfinder").append(
      el(`<p style="color:#fff;padding:24px">${t("noCamera")}</p>`)));
  // 左上 ‹ 回主页：退出前停摄像头流
  page.querySelector("#home").onclick = () => {
    stream?.getTracks().forEach((tr) => tr.stop());
    go("/");
  };

  // 左下角缩略图 = 最近一张
  api.photos({}).then(({ photos }) => {
    const last = photos.find((p) => p.mode === "normal");
    if (last) page.querySelector("#thumb").src = fileURL(last.rendered_url || last.url);
  });
  page.querySelector("#thumb").onclick = () => go("/album");

  function grabFrame(scale = 1) {
    const c = document.createElement("canvas");
    c.width = video.videoWidth * scale; c.height = video.videoHeight * scale;
    c.getContext("2d").drawImage(video, 0, 0, c.width, c.height);
    return new Promise((res) => c.toBlob(res, "image/png"));
  }

  // 滤镜选择器：抓一帧小图，逐胶卷请求后端调色预览
  function openFilmSheet() {
    const sheet = el(`<div style="position:fixed;inset:auto 0 0 0;z-index:30" class="glass">
      <div style="display:flex;gap:10px;overflow-x:auto;padding:14px" id="row"></div>
    </div>`);
    document.body.append(sheet);
    const close = (e) => { if (!sheet.contains(e.target)) { sheet.remove(); document.body.removeEventListener("click", close); } };
    setTimeout(() => document.body.addEventListener("click", close), 0);
    grabFrame(0.25).then(async (frame) => {
      const films = await api.films();   // GET /api/films 返回裸列表
      for (const f of films) {
        const item = el(`<div style="min-width:86px;text-align:center">
          <img width="86" height="64" style="border-radius:8px;object-fit:cover;background:#000" alt="">
          <div class="tag" style="margin-top:4px">${f.name}</div></div>`);   // 胶卷名为 API 数据，不翻译
        if (f.id === filmId) item.style.outline = `2px solid var(--accent)`;
        item.onclick = () => { filmId = f.id; localStorage.setItem("normal.film", f.id); sheet.remove(); };
        sheet.querySelector("#row").append(item);
        previewBlob(frame, f.id).then((u) => { if (u) item.querySelector("img").src = u; });
      }
    });
  }
  page.querySelector("#filmbtn").onclick = openFilmSheet;

  page.querySelector("#shutter").onclick = async () => {
    if (!stream) return;
    const layer = page.querySelector("#flashlayer");
    if (flash !== "off") {           // Web 无真闪光灯：屏幕白闪模拟
      layer.style.opacity = 1;
      setTimeout(() => (layer.style.opacity = 0), 120);
    }
    const blob = await grabFrame();
    const form = new FormData();
    form.append("file", blob, "shot.png");
    if (filmId) form.append("film_id", filmId);
    if (live && window.MediaRecorder) {
      // 实况近似（决策 #2）：快门后录 3 秒循环视频
      const rec = new MediaRecorder(stream);
      const chunks = [];
      rec.ondataavailable = (e) => chunks.push(e.data);
      rec.start();
      await new Promise((r) => setTimeout(r, 3000));
      rec.stop();
      await new Promise((r) => (rec.onstop = r));
      form.append("live", new Blob(chunks, { type: rec.mimeType }), "live.webm");
    }
    const { id } = await api.uploadPhoto(form);
    if (halfMode !== "full") go(`/note?photo=${id}&mode=${halfMode}`);
    else {
      const p = await api.photo(id);
      page.querySelector("#thumb").src = fileURL(p.rendered_url || p.url);
    }
  };
  applyLanguage(page);
}
