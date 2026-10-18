import { api, fileURL, previewBlob } from "../api.js";
import { el, go } from "../main.js";

export async function renderNormal(root) {
  let filmId = localStorage.getItem("normal.film") || "";
  let flash = "auto", live = false;
  // 决策 #29：半格三模式选一（整格/双影/随手记）
  let halfMode = localStorage.getItem("normal.halfMode") || "full";
  let stream = null;

  const page = el(`<div class="page">
    <div class="glass" style="margin:10px;display:flex;justify-content:space-around;padding:10px">
      <button class="btn" id="flash">⚡ 自动</button>
      <button class="btn" id="live">实况 关</button>
      <button class="btn" id="half"></button>
    </div>
    <div class="viewfinder"><video autoplay playsinline muted></video>
      <div id="flashlayer" style="position:absolute;inset:0;background:#fff;opacity:0;pointer-events:none;transition:opacity .25s"></div>
    </div>
    <div class="glass" style="margin:10px;display:flex;align-items:center;justify-content:space-between;padding:12px">
      <img id="thumb" width="52" height="52" style="border-radius:10px;object-fit:cover;background:var(--hairline)" alt="">
      <button id="shutter" aria-label="快门" style="width:72px;height:72px;border-radius:50%;
        border:5px solid var(--ink);background:transparent"></button>
      <button class="btn" id="filmbtn">胶片模拟</button>
    </div>
  </div>`);
  root.append(page);

  const video = page.querySelector("video");
  try {
    stream = await navigator.mediaDevices.getUserMedia({ video: { facingMode: "environment" } });
    video.srcObject = stream;
  } catch {
    page.querySelector(".viewfinder").append(
      el(`<p style="color:#fff;padding:24px">无法访问摄像头（需 HTTPS 或 localhost 授权）</p>`));
  }

  const flashLabel = { off: "⚡ 关", on: "⚡ 开", auto: "⚡ 自动" };
  page.querySelector("#flash").onclick = (e) => {
    flash = { off: "on", on: "auto", auto: "off" }[flash];
    e.target.textContent = flashLabel[flash];
  };
  page.querySelector("#live").onclick = (e) => {
    live = !live; e.target.textContent = `实况 ${live ? "开" : "关"}`;
  };
  const halfLabel = { full: "整格", twin: "双影", note: "随手记" };
  const halfBtn = page.querySelector("#half");
  halfBtn.textContent = halfLabel[halfMode];
  halfBtn.onclick = () => {
    halfMode = { full: "twin", twin: "note", note: "full" }[halfMode];
    localStorage.setItem("normal.halfMode", halfMode);
    halfBtn.textContent = halfLabel[halfMode];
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
          <div class="tag" style="margin-top:4px">${f.name}</div></div>`);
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
}
