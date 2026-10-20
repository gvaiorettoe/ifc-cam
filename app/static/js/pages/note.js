import { openDialog, showAlert as alert } from "../dialogs.js";
import { api, fileURL } from "../api.js";
import { el, go } from "../main.js";
import { t, applyLanguage } from "../i18n.js";
import { captureLocation, appendCaptureLocation } from "../capture-location.js";

const EMOJIS = ["😀", "😍", "🥹", "🌊", "🎞️", "🌸", "☀️", "🌙", "🍜", "✈️", "🐈", "❤️"];

export async function renderNote(root, params) {
  const photo = await api.photo(params.get("photo"));
  const mode = params.get("mode") || "note";
  const landscape = photo.orientation === "landscape";
  // 横拍：上下排（齿孔左右）；竖拍：左右排（齿孔上下）——底片条随方向旋转
  const stripStyle = landscape
    ? "grid-template-columns:14px 1fr 14px;grid-template-rows:1fr;"
    : "grid-template-columns:1fr;grid-template-rows:14px 1fr 14px;";
  const innerStyle = landscape
    ? "grid-template-rows:1fr 1fr;" : "grid-template-columns:1fr 1fr;";

  const page = el(`<div class="page note-page">
    <div class="note-topbar"><button class="note-back" id="note-back" aria-label="${t("back")}">‹</button>
      <p class="tag">${mode === "twin" ? t("twinTitle") : t("noteTitle")}</p></div>
    <div class="filmstrip" style="flex:1;display:grid;${stripStyle}border-radius:8px;overflow:hidden">
      ${landscape ? `<div class="sprocket-y"></div>` : `<div class="sprocket-x"></div>`}
      <div style="display:grid;${innerStyle}min-height:0" id="inner">
        <div style="display:flex;align-items:center;justify-content:center;background:#000;min-height:0">
          <img src="${fileURL(photo.rendered_url || photo.url)}" alt=""
               style="max-width:100%;max-height:100%;object-fit:contain">
        </div>
        <div id="half2" style="background:#f3ead6;color:#3a3126;display:flex;flex-direction:column;min-height:0"></div>
      </div>
      ${landscape ? `<div class="sprocket-y"></div>` : `<div class="sprocket-x"></div>`}
    </div>
    <div style="display:flex;gap:10px;justify-content:center;padding:14px" id="actions"></div>
  </div>`);
  root.append(page);

  const half2 = page.querySelector("#half2");
  const actions = page.querySelector("#actions");
  const returnToCamera = () => go("/shoot/normal");
  const leaveTwin = () => {
    const dialog = openDialog({ title: t("halfExitTitle"), message: t("halfExitWarning"), cancel: t("continueHalfPhoto") });
    dialog.action(t("saveAs135"), () => {
      localStorage.setItem("normal.halfMode", "full");
      dialog.close(true); returnToCamera();
    });
    dialog.action(t("discardHalfPhoto"), async () => {
      await api.deletePhoto(photo.id);
      dialog.close(true); returnToCamera();
    }, { destructive: true });
  };
  page.querySelector("#note-back").onclick = mode === "twin" ? leaveTwin : returnToCamera;

  if (mode === "twin") {
    // 普通半格：第一张之后可在同一格写字，或再拍第二张。
    let noteDraft = "";
    const showChoices = () => {
      half2.classList.remove("half-note-editor");
      half2.style.background = "#f3ead6";
      half2.innerHTML = "";
      actions.innerHTML = "";
      half2.append(el(`<div class="half-choice">
        <span>${t("halfChoiceHint")}</span>
        <button class="btn primary" id="write">${t("recordNote")}</button>
        <button class="btn" id="again">${t("shootAgain")}</button>
      </div>`));
      half2.querySelector("#write").onclick = showNoteEditor;
      half2.querySelector("#again").onclick = shootSecond;
    };
    const showNoteEditor = () => {
      half2.innerHTML = "";
      half2.classList.add("half-note-editor");
      half2.append(el(`<textarea id="text" placeholder="${t("notePlaceholder")}"></textarea>`));
      half2.querySelector("#text").value = noteDraft;
      actions.innerHTML = "";
      actions.append(
        el(`<button class="note-choice-back" id="back-choice" aria-label="${t("back")}">‹</button>`),
        el(`<button class="btn primary" id="save-note">${t("done")}</button>`),
      );
      actions.querySelector("#back-choice").onclick = () => {
        noteDraft = half2.querySelector("#text").value;
        showChoices();
      };
      actions.querySelector("#save-note").onclick = async () => {
        try {
          await api.photoNote(photo.id, half2.querySelector("#text").value.trim());
          returnToCamera();
        } catch (error) { alert(error.message); }
      };
      half2.querySelector("#text").focus();
    };

    let stream = null;
    const stopStream = () => {
      stream?.getTracks().forEach((track) => track.stop());
      stream = null;
    };
    const stopOnLeave = () => {
      stopStream();
      window.removeEventListener("hashchange", stopOnLeave);
    };
    window.addEventListener("hashchange", stopOnLeave);
    const shootSecond = async () => {
      half2.innerHTML = "";
      half2.style.background = "#000";
      half2.append(el(`<video autoplay playsinline muted
        style="width:100%;height:100%;object-fit:cover"></video>`));
      actions.innerHTML = "";
      actions.append(
        el(`<button class="note-choice-back" id="back-choice" aria-label="${t("back")}">‹</button>`),
        el(`<button class="btn primary" id="shoot2">${t("shoot")}</button>`),
      );
      actions.querySelector("#back-choice").onclick = () => { stopStream(); showChoices(); };
      try {
        stream = await navigator.mediaDevices.getUserMedia(
          { video: { facingMode: "environment" } });
        const secondVideo = half2.querySelector("video");
        if (!page.isConnected || !secondVideo) { stopStream(); return; }
        secondVideo.srcObject = stream;
      } catch {
        half2.append(el(`<p style="color:#fff;padding:16px">${t("noCamera")}</p>`));
        return;
      }
      actions.querySelector("#shoot2").onclick = async () => {
        const video = half2.querySelector("video");
        if (!video.videoWidth) return;
        actions.querySelector("#shoot2").disabled = true;
        const c = document.createElement("canvas");
        c.width = video.videoWidth; c.height = video.videoHeight;
        c.getContext("2d").drawImage(video, 0, 0);
        const blob = await new Promise((r) => c.toBlob(r, "image/png"));
        const cameraModel = stream?.getVideoTracks()[0]?.label;
        stopStream();
        const form = new FormData();
        form.append("file", blob, "twin.png");
        form.append("pair_with_id", String(photo.id));
        if (photo.film_id) form.append("film_id", photo.film_id);  // 同格同款滤镜
        if (cameraModel) form.append("camera_model", cameraModel.slice(0, 100));
        appendCaptureLocation(form, await captureLocation());
        try {
          await api.uploadPhoto(form);
          returnToCamera();
        } catch (error) { alert(error.message); showChoices(); }
      };
    };
    showChoices();
    return;
  }

  // 随手记：照片 + 文字，1:1，照片比例不可破坏（决策 #10）
  // 概念稿 05：信纸虚线行 + 大号圆形录音键居中
  half2.style.padding = "14px";
  half2.append(el(`<textarea id="text" placeholder="${t("notePlaceholder")}" style="flex:1;background:transparent;border:none;
    outline:none;font-family:inherit;font-size:16px;line-height:30px;resize:none;
    background-image:repeating-linear-gradient(180deg,transparent 0 29px,rgba(138,125,99,.5) 29px 30px)"></textarea>`));
  half2.append(el(`<div id="emojis" style="display:flex;flex-wrap:wrap;gap:6px"></div>`));
  actions.append(
    el(`<button class="btn" id="mic" aria-label="🎙" style="width:56px;height:56px;border-radius:50%;
      border:3px solid var(--ink);background:var(--card);font-size:22px;padding:0">🎙</button>`),
    el(`<button class="btn" id="later">${t("later")}</button>`),
    el(`<button class="btn primary" id="done">${t("done")}</button>`));

  const ta = half2.querySelector("#text");
  for (const e of EMOJIS) {
    const b = el(`<button class="btn" style="padding:4px 8px">${e}</button>`);
    b.onclick = () => { ta.value += e; };
    half2.querySelector("#emojis").append(b);
  }

  // 语音转文字（Web Speech API；iOS 阶段换 SFSpeechRecognizer，spec §5.7）
  const SR = window.SpeechRecognition || window.webkitSpeechRecognition;
  const micBtn = actions.querySelector("#mic");
  if (!SR) micBtn.disabled = true;
  micBtn.onclick = () => {
    const rec = new SR();
    rec.lang = "zh-CN";
    micBtn.textContent = t("listening");
    rec.onresult = (e) => { ta.value += e.results[0][0].transcript; };
    rec.onend = () => (micBtn.textContent = "🎙");
    rec.start();
  };

  const finish = async (note) => {
    if (note) await api.photoNote(photo.id, note);
    // 「稍后再写」：不留文字直接退出，封卷前可随时在相册详情补写（决策 #29）
    returnToCamera();
  };
  actions.querySelector("#done").onclick = () => finish(ta.value.trim());
  actions.querySelector("#later").onclick = () => finish(null);
  applyLanguage(page);
}
