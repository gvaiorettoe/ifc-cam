import { api, fileURL } from "../api.js";
import { el, go } from "../main.js";
import { t, applyLanguage } from "../i18n.js";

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

  const page = el(`<div class="page" style="padding:14px">
    <p class="tag" style="text-align:center;margin-bottom:10px">${mode === "twin" ? t("twinTitle") : t("noteTitle")}</p>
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
  const fadeOut = () =>
    page.animate([{ opacity: 1 }, { opacity: 0 }], { duration: 320 }).onfinish =
      () => go("/album");

  if (mode === "twin") {
    // 双影（决策 #29）：文字区替换为「再拍一张」入口，第二张拍完两张并列，无文字区
    half2.append(el(`<button class="btn primary" id="again"
      style="margin:auto">${t("shootAgain")}</button>`));
    actions.append(el(`<button class="btn" id="skip">${t("justThisOne")}</button>`));
    page.querySelector("#skip").onclick = fadeOut;

    let stream = null;
    half2.querySelector("#again").onclick = async () => {
      half2.innerHTML = "";
      half2.style.background = "#000";
      half2.append(el(`<video autoplay playsinline muted
        style="width:100%;height:100%;object-fit:cover"></video>`));
      actions.innerHTML = "";
      actions.append(el(`<button class="btn primary" id="shoot2">${t("shoot")}</button>`));
      try {
        stream = await navigator.mediaDevices.getUserMedia(
          { video: { facingMode: "environment" } });
        half2.querySelector("video").srcObject = stream;
      } catch {
        half2.append(el(`<p style="color:#fff;padding:16px">${t("noCamera")}</p>`));
        return;
      }
      actions.querySelector("#shoot2").onclick = async () => {
        const video = half2.querySelector("video");
        const c = document.createElement("canvas");
        c.width = video.videoWidth; c.height = video.videoHeight;
        c.getContext("2d").drawImage(video, 0, 0);
        const blob = await new Promise((r) => c.toBlob(r, "image/png"));
        stream.getTracks().forEach((tr) => tr.stop());
        const form = new FormData();
        form.append("file", blob, "twin.png");
        if (photo.film_id) form.append("film_id", photo.film_id);  // 同格同款滤镜
        const p2 = await api.uploadPhoto(form);
        half2.innerHTML = "";
        half2.style.background = "#000";
        half2.append(el(`<img src="${fileURL(p2.rendered_url)}" alt=""
          style="max-width:100%;max-height:100%;object-fit:contain;margin:auto">`));
        actions.innerHTML = "";
        actions.append(el(`<button class="btn primary" id="done">${t("done")}</button>`));
        actions.querySelector("#done").onclick = fadeOut;
      };
    };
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
    fadeOut();
  };
  actions.querySelector("#done").onclick = () => finish(ta.value.trim());
  actions.querySelector("#later").onclick = () => finish(null);
  applyLanguage(page);
}
