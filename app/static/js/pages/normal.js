import { drawCameraFrame } from "../camera-frame.js";
import { showAlert, openDialog } from "../dialogs.js";
import { api, fileURL, previewBlob } from "../api.js";
import { el, go } from "../main.js";
import { t, applyLanguage } from "../i18n.js";
import { mountCameraFocus } from "../camera-focus.js";
import { mountCameraZoom } from "../camera-zoom.js";
import { captureLocation, appendCaptureLocation } from "../capture-location.js";
import { createCan } from "../assets.js";
import { mountFlashControl, shouldSimulateFlash } from "../flash-control.js";

const BACK_ICON = `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M14.5 5 7.5 12l7 7"/></svg>`;

export async function renderNormal(root) {
  let filmId = localStorage.getItem("normal.film") || "";
  let live = localStorage.getItem("normal.live") === "on";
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
      <button class="camera-tool" id="live" type="button"></button>
    </div>
    <div class="viewfinder"><video autoplay playsinline muted></video>
      <div class="viewfinder-shade"></div><div class="capture-status" role="status" aria-live="polite"></div>
      <div class="camera-flash-toast" role="status" aria-live="polite"></div>
      <div id="flashlayer" style="position:absolute;inset:0;background:#fff;opacity:0;pointer-events:none;transition:opacity .25s"></div>
    </div>
    <div class="shoot-modes" role="group" aria-label="${t("modeFull")} / ${t("modeTwin")}">
      <button class="smode camera-format-option" type="button" data-m="full" aria-pressed="false" data-i18n="modeFull">135画幅</button>
      <button class="smode camera-format-option" type="button" data-m="twin" aria-pressed="false" data-i18n="modeTwin">半格相机</button>
    </div>
    <div class="shoot-bar">
      <div class="camera-side"><button id="thumb" class="camera-thumb" aria-label="${t("album")}">
        <span>▧</span><img alt="" hidden></button></div>
      <button id="shutter" class="shutter-button" aria-label="${t("shoot")}" disabled><i></i></button>
      <div class="camera-side"><button class="camera-side-button camera-film-control" id="filmbtn" aria-label="${t("filmSim")}">
        <span class="camera-film-can-wrap"></span><span class="camera-film-caption">${t("filmSim")}</span></button></div>
    </div>
  </div>`);
  root.append(page);

  // 文案同步就绪，摄像头并行初始化（权限未决期间顶栏按钮不留空）
  const video = page.querySelector("video");
  const focus = mountCameraFocus(page.querySelector(".viewfinder"), video);
  // 双指变焦与单指对焦共存：第二指落下时对焦手势让位（对焦框与锁定保留）
  const zoomControl = mountCameraZoom(page.querySelector(".viewfinder"), video,
    { onConflict: () => focus.cancelGesture() });
  const flashControl = mountFlashControl(page);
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
  const formatButtons = [...page.querySelectorAll(".camera-format-option")];
  const paintFormat = () => formatButtons.forEach((button) => {
    const selected = button.dataset.m === halfMode;
    button.classList.toggle("selected", selected);
    button.setAttribute("aria-pressed", String(selected));
  });
  formatButtons.forEach((button) => (button.onclick = () => {
    if (button.dataset.m === halfMode) return;
    halfMode = button.dataset.m;
    localStorage.setItem("normal.halfMode", halfMode);
    paintFormat();
  }));
  paintFormat();
  const cameraRequest = navigator.mediaDevices?.getUserMedia
    ? navigator.mediaDevices.getUserMedia({ video: { facingMode: "environment" } })
    : Promise.reject(new Error("camera unavailable"));
  cameraRequest
    .then((s) => {
      if (!page.isConnected) { s.getTracks().forEach((tr) => tr.stop()); return; }
      stream = s;
      const ready = () => { if (video.videoWidth && video.readyState >= 2) page.querySelector("#shutter").disabled = false; };
      video.addEventListener("loadeddata", ready, { once: true });
      video.srcObject = s;
      video.play().then(ready).catch(() => {});
      ready();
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

  // 后端已按时间倒序返回可见照片；拍摄中的胶卷原片不会出现在此列表。
  let thumbGeneration = 0;
  const paintThumb = (photo) => {
    if (!photo || !page.isConnected) return;
    const thumb = page.querySelector("#thumb");
    const img = thumb.querySelector("img");
    img.src = fileURL(photo.thumb_url || photo.rendered_url || photo.url);
    img.hidden = false;
    thumb.querySelector("span").hidden = true;
  };
  const initialThumbGeneration = thumbGeneration;
  api.photos({}).then(({ photos }) => {
    if (thumbGeneration === initialThumbGeneration) paintThumb(photos.find((p) => p.mode !== "imported"));
  }).catch(() => {});
  page.querySelector("#thumb").onclick = () => go("/album?from=shoot/normal");

  function grabFrame(scale = 1) {
    const c = document.createElement("canvas");
    c.width = video.videoWidth * scale; c.height = video.videoHeight * scale;
    const ctx = c.getContext("2d");
    ctx.filter = `brightness(${Math.pow(2, focus.getEv()).toFixed(3)})`;
    drawCameraFrame(ctx, video, zoomControl.getZoom());
    return new Promise((res) => c.toBlob(res, "image/png"));
  }

  // 滤镜选择器：抓一帧小图，逐胶卷请求后端调色预览
  let selectedFilm = null;
  const paintFilmCan = () => {
    const wrap = page.querySelector(".camera-film-can-wrap");
    wrap.replaceChildren(createCan(selectedFilm
      ? { filmId: selectedFilm.id, name: selectedFilm.name, iso: selectedFilm.iso, size: "camera" }
      : { blank: true, size: "camera" }));
    page.querySelector("#filmbtn").setAttribute("aria-label", selectedFilm
      ? `${t("filmSim")} · ${selectedFilm.name}` : t("filmSim"));
  };
  paintFilmCan();
  api.films().then((films) => {
    if (!page.isConnected) return;
    selectedFilm = films.find((film) => film.id === filmId) || null;
    if (!selectedFilm) filmId = "";
    paintFilmCan();
  }).catch(() => {});

  function openFilmSheet() {
    const dialog = openDialog({ title: t("filmSim"), cancel: t("close") });
    const sheet = dialog.body;
    sheet.innerHTML = `<div class="camera-film-row" id="row"></div>`;
    const dismiss = () => dialog.close();
    (video.videoWidth ? grabFrame(0.25) : Promise.resolve(null)).then(async (frame) => {
      const films = await api.films();   // GET /api/films 返回裸列表
      for (const f of films) {
        const item = el(`<button class="camera-film-item">
          <img width="86" height="64" alt="">
          <span>${f.name}</span></button>`);   // 胶卷名为 API 数据，不翻译
        if (f.id === filmId) item.classList.add("selected");
        item.onclick = () => {
          filmId = f.id; selectedFilm = f;
          localStorage.setItem("normal.film", f.id);
          paintFilmCan(); dismiss();
        };
        sheet.querySelector("#row").append(item);
        if (frame) previewBlob(frame, f.id).then((u) => { if (u) item.querySelector("img").src = u; });
      }
    }).catch(error => { dismiss(); showAlert(error.message); });
  }
  page.querySelector("#filmbtn").onclick = openFilmSheet;

  let capturing = false, statusTimer;
  const shutter = page.querySelector("#shutter");
  const status = page.querySelector(".capture-status");
  shutter.onclick = async () => {
    if (capturing) return;
    if (!stream || video.readyState < 2 || !video.videoWidth) { showAlert(t("noCamera")); return; }
    capturing = true; shutter.disabled = true;
    const shotMode = halfMode, shotFilm = filmId, shotLive = live, shotEv = focus.getEv(), shotZoom = zoomControl.getZoom();
    clearTimeout(statusTimer);
    status.textContent = t("captureSaving"); status.classList.add("visible");
    page.querySelector(".viewfinder").classList.remove("capture-pulse");
    void video.offsetWidth;
    page.querySelector(".viewfinder").classList.add("capture-pulse");
    const layer = page.querySelector("#flashlayer");
    if (shouldSimulateFlash(flashControl.getMode(), video)) {
      layer.style.opacity = 1;
      setTimeout(() => (layer.style.opacity = 0), 120);
    }
    try {
      const blob = await grabFrame();
      if (!blob) throw new Error(t("captureFailed"));
      const form = new FormData();
      form.append("file", blob, "shot.png");
      if (shotFilm) form.append("film_id", shotFilm);
      form.append("capture_ev", String(shotEv));
      const cameraModel = stream.getVideoTracks()[0]?.label;
      if (cameraModel) form.append("camera_model", cameraModel.slice(0, 100));
      // Location runs alongside optional Live capture; neither triggers a new permission request here.
      const location = captureLocation();
      if (shotLive && window.MediaRecorder) {
        try {
          const clipCanvas = document.createElement("canvas");
          clipCanvas.width = video.videoWidth; clipCanvas.height = video.videoHeight;
          const clipContext = clipCanvas.getContext("2d");
          clipContext.filter = `brightness(${Math.pow(2, shotEv).toFixed(3)})`;
          let frameRequest;
          const draw = () => { drawCameraFrame(clipContext, video, shotZoom); frameRequest = requestAnimationFrame(draw); };
          drawCameraFrame(clipContext, video, shotZoom);
          const clipStream = clipCanvas.captureStream(24);
          const chunks = [];
          try {
          const rec = new MediaRecorder(clipStream);
          draw();
          await new Promise((resolve, reject) => {
            let timer;
            rec.ondataavailable = e => { if (e.data.size) chunks.push(e.data); };
            rec.onstop = () => { clearTimeout(timer); resolve(); };
            rec.onerror = () => { clearTimeout(timer); reject(new Error("Live capture unavailable")); };
            rec.start();
            timer = setTimeout(() => { if (rec.state !== "inactive") rec.stop(); else resolve(); }, 3000);
          });
          if (chunks.length) form.append("live", new Blob(chunks, { type: rec.mimeType }), "live.webm");
          } finally { cancelAnimationFrame(frameRequest); clipStream.getTracks().forEach(track => track.stop()); }
        } catch (error) { console.warn("Live clip unavailable; preserving still photo", error); }
      }
      appendCaptureLocation(form, await location);
      const photo = await api.uploadPhoto(form);
      thumbGeneration++;
      // Upload already returns the rendered URL. A second metadata request must not hide a successful save.
      paintThumb(photo);
      if (!page.isConnected) return;
      if (shotMode === "twin") go(`/note?photo=${photo.id}&mode=twin`);
      else {
        status.textContent = t("captureSaved");
        statusTimer = setTimeout(() => status.classList.remove("visible"), 1300);
      }
    } catch (error) {
      status.classList.remove("visible");
      if (page.isConnected) showAlert(error.message || t("captureFailed"));
    } finally {
      capturing = false;
      if (page.isConnected) shutter.disabled = false;
    }
  };
  applyLanguage(page);
}
