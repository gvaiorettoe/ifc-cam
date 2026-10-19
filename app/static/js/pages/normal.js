import { api, fileURL, previewBlob } from "../api.js";
import { el, go } from "../main.js";
import { t, applyLanguage } from "../i18n.js";
import { mountCameraFocus } from "../camera-focus.js";
import { mountCameraZoom } from "../camera-zoom.js";
import { captureLocation, appendCaptureLocation } from "../capture-location.js";

const BACK_ICON = `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M14.5 5 7.5 12l7 7"/></svg>`;

export async function renderNormal(root) {
  let filmId = localStorage.getItem("normal.film") || "";
  let flash = "off", live = localStorage.getItem("normal.live") === "on";
  // 半格拍完第一张后，再决定记录文字或拍第二张。
  let halfMode = localStorage.getItem("normal.halfMode") === "twin" ? "twin" : "full";
  let stream = null;

  const page = el(`<div class="page shoot-page normal-camera">
    <div class="shoot-topbar">
      <button class="camera-icon-button" id="home" aria-label="${t("back")}">${BACK_ICON}</button>
      <div class="shoot-title">${t("normalMode")}</div>
      <button class="camera-icon-button camera-flash" id="flash" aria-label="${t("flashAuto")}"></button>
    </div>
    <div class="camera-toolrow">
      <button class="camera-tool" id="live"></button>
      <button class="camera-tool" id="half"></button>
    </div>
    <div class="viewfinder"><video autoplay playsinline muted></video>
      <div class="viewfinder-shade"></div>
      <span class="camera-gesture-hint"></span>
      <div id="flashlayer" style="position:absolute;inset:0;background:#fff;opacity:0;pointer-events:none;transition:opacity .25s"></div>
    </div>
    <div class="shoot-bar">
      <div class="camera-side"><button id="thumb" class="camera-thumb" aria-label="${t("album")}">
        <span>▧</span><img alt="" hidden></button></div>
      <button id="shutter" class="shutter-button" aria-label="${t("shoot")}" disabled><i></i></button>
      <div class="camera-side"><button class="camera-side-button" id="filmbtn" aria-label="${t("filmSim")}">
        <span class="camera-side-icon">◫</span>${t("filmSim")}</button></div>
    </div>
  </div>`);
  root.append(page);

  // 文案同步就绪，摄像头并行初始化（权限未决期间顶栏按钮不留空）
  const video = page.querySelector("video");
  const focus = mountCameraFocus(page.querySelector(".viewfinder"), video);
  // 双指变焦与单指对焦共存：第二指落下时对焦手势让位（对焦框与锁定保留）
  mountCameraZoom(page.querySelector(".viewfinder"), video,
    { onConflict: () => focus.cancelGesture() });
  const flashLabel = () => ({ off: t("flashOff"), on: t("flashOn"), auto: t("flashAuto") })[flash];
  const flashBtn = page.querySelector("#flash");
  const paintFlash = () => {
    flashBtn.innerHTML = `ϟ<span class="camera-flash-state">${flash === "auto" ? "A" : flash === "off" ? "×" : ""}</span>`;
    flashBtn.setAttribute("aria-label", flashLabel());
    flashBtn.style.color = flash === "off" ? "#aaa" : "#f3c46b";
  };
  paintFlash();
  flashBtn.onclick = () => {
    flash = { off: "on", on: "auto", auto: "off" }[flash];
    paintFlash();
  };
  const liveBtn = page.querySelector("#live");
  const paintLive = () => {
    liveBtn.textContent = `◎ ${t("live")}`;
    liveBtn.classList.toggle("active", live);
    liveBtn.setAttribute("aria-label", `${t("live")} ${live ? t("on") : t("off")}`);
  };
  paintLive();
  liveBtn.onclick = () => {
    live = !live;
    localStorage.setItem("normal.live", live ? "on" : "off");
    paintLive();
  };
  const halfLabel = () => ({ full: t("modeFull"), twin: t("modeTwin") })[halfMode];
  const halfBtn = page.querySelector("#half");
  const paintHalf = () => {
    halfBtn.textContent = halfMode === "full" ? t("half") : halfLabel();
    halfBtn.classList.toggle("active", halfMode !== "full");
    halfBtn.setAttribute("aria-label", `${t("half")} ${halfLabel()}`);
  };
  paintHalf();
  halfBtn.onclick = () => {
    halfMode = halfMode === "full" ? "twin" : "full";
    localStorage.setItem("normal.halfMode", halfMode);
    paintHalf();
  };
  const cameraRequest = navigator.mediaDevices?.getUserMedia
    ? navigator.mediaDevices.getUserMedia({ video: { facingMode: "environment" } })
    : Promise.reject(new Error("camera unavailable"));
  cameraRequest
    .then((s) => {
      if (!page.isConnected) { s.getTracks().forEach((tr) => tr.stop()); return; }
      stream = s; video.srcObject = s;
      video.onloadedmetadata = () => (page.querySelector("#shutter").disabled = false);
    })
    .catch(() => page.querySelector(".viewfinder").append(
      el(`<p class="camera-error">${t("noCamera")}</p>`)));
  // 左上 ‹ 回主页：退出前停摄像头流
  page.querySelector("#home").onclick = () => {
    stream?.getTracks().forEach((tr) => tr.stop());
    go("/");
  };
  const stopOnLeave = () => {
    stream?.getTracks().forEach((tr) => tr.stop());
    window.removeEventListener("hashchange", stopOnLeave);
  };
  window.addEventListener("hashchange", stopOnLeave);

  // 左下角缩略图 = 最近一张
  api.photos({}).then(({ photos }) => {
    const last = photos.find((p) => p.mode === "normal");
    if (last) {
      const thumb = page.querySelector("#thumb");
      thumb.querySelector("img").src = fileURL(last.rendered_url || last.url);
      thumb.querySelector("img").hidden = false;
      thumb.querySelector("span").hidden = true;
    }
  });
  page.querySelector("#thumb").onclick = () => go("/album?from=shoot/normal");

  function grabFrame(scale = 1) {
    const c = document.createElement("canvas");
    c.width = video.videoWidth * scale; c.height = video.videoHeight * scale;
    const ctx = c.getContext("2d");
    ctx.filter = `brightness(${Math.pow(2, focus.getEv()).toFixed(3)})`;
    ctx.drawImage(video, 0, 0, c.width, c.height);
    return new Promise((res) => c.toBlob(res, "image/png"));
  }

  // 滤镜选择器：抓一帧小图，逐胶卷请求后端调色预览
  function openFilmSheet() {
    const sheet = el(`<div class="camera-film-sheet">
      <div class="camera-film-sheet-head"><strong>${t("filmSim")}</strong>
        <button id="close-film" aria-label="${t("close")}">×</button></div>
      <div class="camera-film-row" id="row"></div>
    </div>`);
    document.body.append(sheet);
    const dismiss = () => { sheet.remove(); document.body.removeEventListener("click", outside); };
    const outside = (e) => { if (!sheet.contains(e.target)) dismiss(); };
    sheet.querySelector("#close-film").onclick = dismiss;
    setTimeout(() => document.body.addEventListener("click", outside), 0);
    (video.videoWidth ? grabFrame(0.25) : Promise.resolve(null)).then(async (frame) => {
      const films = await api.films();   // GET /api/films 返回裸列表
      for (const f of films) {
        const item = el(`<button class="camera-film-item">
          <img width="86" height="64" alt="">
          <span>${f.name}</span></button>`);   // 胶卷名为 API 数据，不翻译
        if (f.id === filmId) item.classList.add("selected");
        item.onclick = () => { filmId = f.id; localStorage.setItem("normal.film", f.id); dismiss(); };
        sheet.querySelector("#row").append(item);
        if (frame) previewBlob(frame, f.id).then((u) => { if (u) item.querySelector("img").src = u; });
      }
    });
  }
  page.querySelector("#filmbtn").onclick = openFilmSheet;

  page.querySelector("#shutter").onclick = async () => {
    if (!stream || !video.videoWidth) return;
    const layer = page.querySelector("#flashlayer");
    if (flash !== "off") {           // Web 无真闪光灯：屏幕白闪模拟
      layer.style.opacity = 1;
      setTimeout(() => (layer.style.opacity = 0), 120);
    }
    const blob = await grabFrame();
    const form = new FormData();
    form.append("file", blob, "shot.png");
    if (filmId) form.append("film_id", filmId);
    form.append("capture_ev", String(focus.getEv()));
    const cameraModel = stream.getVideoTracks()[0]?.label;
    if (cameraModel) form.append("camera_model", cameraModel.slice(0, 100));
    appendCaptureLocation(form, await captureLocation());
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
      const thumb = page.querySelector("#thumb");
      thumb.querySelector("img").src = fileURL(p.rendered_url || p.url);
      thumb.querySelector("img").hidden = false;
      thumb.querySelector("span").hidden = true;
    }
  };
  applyLanguage(page);
}
