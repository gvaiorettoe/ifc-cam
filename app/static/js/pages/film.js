import { drawCameraFrame } from "../camera-frame.js";
import { openDialog, showAlert as alert } from "../dialogs.js";
import { api } from "../api.js";
import { el, go } from "../main.js";
import { t, applyLanguage, formatFramePosition, formatCount } from "../i18n.js";
import { shutter, ratchet } from "../sound.js";
import { mountCameraFocus } from "../camera-focus.js";
import { mountCameraZoom } from "../camera-zoom.js";
import { captureLocation, appendCaptureLocation } from "../capture-location.js";
import { mountFlashControl } from "../flash-control.js";

const BACK_ICON = `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M14.5 5 7.5 12l7 7"/></svg>`;

export async function renderFilm(root, params) {
  const rollId = params.get("roll");
  // 无 roll 参数或卷不存在：有在拍卷自动恢复该卷（技术修正 #9 状态恢复闭环），否则回选卷页
  let roll = rollId ? await api.roll(rollId).catch(() => null) : null;
  if (!roll) {
    const shooting = (await api.rolls()).rolls.find((r) => r.status === "shooting");
    go(shooting ? `/shoot/film?roll=${shooting.id}` : "/films");
    return;
  }
  if (roll.status === "rewound") { go("/films"); return; }
  let locked = false;
  // 状态恢复（GPT 评审修正）：刷新/重进时从后端恢复过片状态，不丢进度
  let needAdvance = !!roll.pending_advance;
  let shotCount = roll.shot_count;
  const lightAdvance = localStorage.getItem("lightAdvance") === "1";
  // 计数拆分（技术修正 #8）：格位与已拍张数分开；display 为后端数据不翻译
  const counterText = (r) => `${formatFramePosition(r)} ｜ ${formatCount("shotCount", r.shot_count)}`;

  const page = el(`<div class="page shoot-page film-camera">
    <div class="shoot-topbar">
      <button class="camera-icon-button" id="home" aria-label="${t("back")}">${BACK_ICON}</button>
      <div class="shoot-title"></div>
      <button class="camera-icon-button camera-flash" id="flash" aria-label="${t("flashAuto")}"></button>
    </div>
    <div class="camera-flash-toast" role="status" aria-live="polite"></div>
    <div class="viewfinder">
      <video autoplay playsinline muted></video>
      <div class="viewfinder-shade"></div>
      <div class="camera-meta"><span class="camera-iso">ISO ${roll.iso ?? "—"}</span>
        <span id="counter">${counterText(roll)}</span></div>
      <div id="blackout" style="position:absolute;inset:0;background:#000;opacity:0;pointer-events:none"></div>
      <div id="notefloat" class="camera-note-float" style="display:none"></div>
    </div>
    <div class="shoot-modes" id="modes">
      <button class="smode" data-m="full" data-i18n="modeFull">135画幅</button>
      <button class="smode" data-m="twin" data-i18n="modeTwin">半格相机</button>
      ${roll.half_mode === "note" ? `<button class="smode" data-m="note" data-i18n="modeNote">随手记</button>` : ""}
      <button id="frame-note" class="camera-frame-note-entry" hidden></button>
    </div>
    <div class="shoot-bar">
      <div class="camera-side"><button class="camera-side-button" id="develop">
        <span class="camera-side-icon">◌</span><span class="camera-develop-label"></span></button></div>
      <button id="shutter" class="shutter-button" aria-label="${t("shoot")}" disabled><i></i></button>
      <div class="camera-side camera-side-lever"><div id="lever" class="camera-lever" role="button" tabindex="0" aria-label="${t(lightAdvance ? "lightAdvanceAction" : "lever")}">
        <div class="arc"></div><div class="arm"></div><div class="hub"></div>
      </div><span class="lever-label">${t(lightAdvance ? "lightAdvanceAction" : "lever")}</span></div>
    </div>
  </div>`);
  root.append(page);
  const developButton = page.querySelector("#develop");
  const paintDevelopAction = () => {
    developButton.querySelector(".camera-develop-label").textContent = t(shotCount ? "develop" : "rewind");
    developButton.setAttribute("aria-label", t(shotCount ? "develop" : "rewind"));
  };
  paintDevelopAction();
  page.querySelector(".shoot-title").textContent = roll.virtual
    ? `${roll.name || t("filmMode")} · ${t("virtualRoll")}` : (roll.name || t("filmMode"));

  // 文案同步就绪，摄像头并行初始化（权限未决期间顶栏不留空）
  const video = page.querySelector("video");
  const focus = mountCameraFocus(page.querySelector(".viewfinder"), video);
  // 双指变焦与单指对焦共存：第二指落下时对焦手势让位（对焦框与锁定保留）
  const zoomControl = mountCameraZoom(page.querySelector(".viewfinder"), video,
    { onConflict: () => focus.cancelGesture() });
  const noteEntry = page.querySelector("#frame-note");
  let activeNoteFrameId = null;
  let activeNoteSeq = null;
  let activeNoteText = "";
  const showNoteEntry = (frameId, seq, text = "") => {
    activeNoteFrameId = frameId;
    activeNoteSeq = seq;
    activeNoteText = text || "";
    noteEntry.hidden = !frameId;
    noteEntry.textContent = activeNoteText ? t("frameNoteEdit") : t("frameNoteAction");
  };
  if (roll.half_mode === "twin") {
    const first = roll.frames?.find((f) => f.seq === roll.current_seq
      && f.half_slot === "A" && f.half_type === "twin");
    if (first) showNoteEntry(first.id, first.seq, first.note);
  }
  mountFlashControl(page);
  // 两种画幅可在完整画格之间切换；半格 B 尚未拍完时锁定。
  let halfMode = roll.half_mode || "full";
  let currentSlot = roll.current_slot;
  const smodes = [...page.querySelectorAll(".smode")];
  const paintSmodes = () => smodes.forEach((b) => {
    const on = b.dataset.m === halfMode;
    b.classList.toggle("selected", on);
    b.disabled = needAdvance || currentSlot === "B";
  });
  smodes.forEach((b) => (b.onclick = async () => {
    if (b.dataset.m === halfMode) return;
    try {
      const r = await api.setMode(rollId, b.dataset.m);
      halfMode = r.half_mode ?? b.dataset.m;
      showNoteEntry(null, null);
      paintSmodes();
    } catch (e) { alert(e.message); }
  }));
  paintSmodes();
  const cameraRequest = navigator.mediaDevices?.getUserMedia
    ? navigator.mediaDevices.getUserMedia({ video: { facingMode: "environment" } })
    : Promise.reject(new Error("camera unavailable"));
  cameraRequest
    .then((s) => {
      if (!page.isConnected) { s.getTracks().forEach((tr) => tr.stop()); return; }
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
    video.srcObject?.getTracks().forEach((tr) => tr.stop());
    go("/");
  };
  const stopOnLeave = () => {
    video.srcObject?.getTracks().forEach((tr) => tr.stop());
    window.removeEventListener("hashchange", stopOnLeave);
  };
  window.addEventListener("hashchange", stopOnLeave);

  const lever = page.querySelector("#lever");
  const leverArm = lever.querySelector(".arm");
  const leverHub = lever.querySelector(".hub");
  const LEVER_REST = -35;                    // 休息角（概念稿 03：杆指右上）
  const shutterBtn = page.querySelector("#shutter");   // 不与 sound.js 的 shutter() 同名
  const setLever = (ready) => {
    lever.style.opacity = ready ? 1 : 0.45;
    [leverArm, leverHub].forEach((n) => n.getAnimations().forEach((a) => a.cancel()));
    // 呼吸发光待命（§5.2-2）：枢轴 accent 光环常亮 + 杆体亮度呼吸
    leverHub.style.boxShadow = ready
      ? "0 0 0 3px color-mix(in srgb, var(--accent) 55%, transparent)" : "";
    if (ready) {
      const opt = { duration: 1100, iterations: Infinity, direction: "alternate", easing: "ease-in-out" };
      leverArm.animate([{ filter: "brightness(1)" }, { filter: "brightness(1.45)" }], opt);
      leverHub.animate([{ filter: "brightness(1)" }, { filter: "brightness(1.45)" }], opt);
    }
    paintSmodes();   // 待过片期间模式不可切（§5.3）
  };
  const reject = () => {   // 未过片按快门：轻晃拒绝 + 双短震（§5.2-5）
    shutterBtn.animate([{ transform: "translateX(0)" }, { transform: "translateX(-5px)" },
      { transform: "translateX(5px)" }, { transform: "translateX(0)" }], { duration: 180 });
    navigator.vibrate?.([40, 60, 40]);
  };

  // 半格 A/B 共用一条旁注，存于 A；旧版 note 画幅仍可编辑。
  function noteFloat(frameId, initialText = "", shared = false) {
    const box = page.querySelector("#notefloat");
    box.style.display = "flex";
    box.innerHTML = "";
    box.append(el(`<div class="camera-note-form">
      <div style="display:flex;align-items:center;justify-content:space-between">
        <strong>${shared ? t("frameNoteAction") : t("noteTitle")}</strong>
        <button id="nfclose" aria-label="${t("back")}" style="width:30px;height:30px;flex:none;
          border-radius:50%;border:none;cursor:pointer;padding:0 2px 2px 0;
          background:rgba(255,255,255,.09);color:#f4f2ec;font-size:16px;line-height:1">‹</button>
      </div>
      ${shared ? `<p>${t("frameNoteShared")}</p>` : ""}
      <textarea id="nf" rows="2" placeholder="${t("notePlaceholder")}"></textarea>
      <div class="camera-note-actions">
        <button class="btn" id="nfmic" aria-label="🎙">🎙</button>
        <button class="btn" id="nflater">${t("later")}</button>
        <button class="btn primary" id="nfok">${t("done")}</button>
      </div>
    </div>`));
    box.querySelector("#nf").value = localStorage.getItem(`filmNoteDraft.${frameId}`)
      ?? initialText;   // 未保存草稿优先于已存文字（草稿更新，技术修正 #9）
    const ta = box.querySelector("#nf");
    ta.oninput = () =>
      localStorage.setItem(`filmNoteDraft.${frameId}`, ta.value);   // 逐字暂存
    const hide = () => (box.style.display = "none");
    box.querySelector("#nfclose").onclick = hide;   // 方案一：小号 ‹ 返回
    box.querySelector("#nfok").onclick = async () => {
      try {
        const updated = await api.frameNote(frameId, { note: box.querySelector("#nf").value.trim() });
        localStorage.removeItem(`filmNoteDraft.${frameId}`);        // 已入库，清草稿
        if (shared && activeNoteFrameId === frameId) showNoteEntry(frameId, activeNoteSeq, updated.note);
        hide();
      } catch (error) { alert(error.message); }
    };
    box.querySelector("#nflater").onclick = hide;   // 留白是合法结果，随时可补
    const SR = window.SpeechRecognition || window.webkitSpeechRecognition;
    box.querySelector("#nfmic").onclick = () => {
      if (!SR) return;
      const rec = new SR(); rec.lang = "zh-CN";
      rec.onresult = (e) => (box.querySelector("#nf").value += e.results[0][0].transcript);
      rec.start();
    };
  }
  noteEntry.onclick = () => {
    // 方案二：再点一次「记录这一刻」= 收起浮层（开关式）
    if (!activeNoteFrameId) return;
    const box = page.querySelector("#notefloat");
    if (box.style.display !== "none") { box.style.display = "none"; return; }
    noteFloat(activeNoteFrameId, activeNoteText, true);
  };

  shutterBtn.onclick = async () => {
    if (locked) return;
    if (!video.videoWidth) return;
    if (needAdvance) { reject(); return; }
    page.querySelector("#notefloat").style.display = "none";
    locked = true;
    const bo = page.querySelector("#blackout");
    bo.style.opacity = 1;                        // 黑屏 ~0.2s 模拟反光板（§5.2-1）
    shutter();                                   // 快门音（sound.js）
    try {
    const c = document.createElement("canvas");
    c.width = video.videoWidth; c.height = video.videoHeight;
    drawCameraFrame(c.getContext("2d"), video, zoomControl.getZoom());
    const blob = await new Promise((r) => c.toBlob(r, "image/png"));
    if (!blob) throw new Error(t("captureFailed"));
    const form = new FormData();
    form.append("file", blob, "frame.png");
    form.append("ev", String(focus.getEv()));
    const cameraModel = video.srcObject?.getVideoTracks()[0]?.label;
    if (cameraModel) form.append("camera_model", cameraModel.slice(0, 100));
    appendCaptureLocation(form, await captureLocation());
      const r = await api.shoot(rollId, form);
      needAdvance = !!r.pending_advance;   // 免过片模式下后端已自动过片
      currentSlot = r.current_slot ?? (needAdvance ? r.half_slot : (await api.roll(rollId)).current_slot);
      setLever(needAdvance);
      page.querySelector("#counter").textContent = counterText(r);
      shotCount = r.shot_count;
      paintDevelopAction();
      if (r.half_type === "twin") showNoteEntry(r.note_frame_id, r.seq, r.note_text);
      else if (r.half_type === "note") noteFloat(r.frame_id); // 已有旧卷兼容
      if (!needAdvance && r.current_seq && activeNoteSeq !== r.current_seq) showNoteEntry(null, null);
      if (r.roll_full) await confirmDevelop(true);
    } catch (e) {
      if (!/未过片/.test(e.message)) alert(e.message);
      else reject();
    } finally {
      setTimeout(() => (bo.style.opacity = 0), 200);
      locked = false;
    }
  };

  // 过片扳手：沿弧线拖拽 ≥120°（§5.2-3/4）；拨杆绕枢轴真实转动，不到位弹回
  // C3：角度取「距落指点的实际位移」而非累计路程——来回搓动会退回进度，不能蒙混过片
  let dragging = false, degNow = 0, startX = 0, lastRatchet = 0;
  const armTo = (deg, animate) => {
    leverArm.style.transition = animate ? "transform .22s ease-out" : "none";
    leverArm.style.transform = `rotate(${LEVER_REST + deg}deg)`;
  };
  lever.addEventListener("pointerdown", (e) => {
    if (!needAdvance || lightAdvance) return;
    dragging = true; degNow = 0; lastRatchet = 0; startX = e.clientX;
    armTo(0, false);
    lever.querySelector(".arc").style.opacity = 1;   // 拖拽弧线引导（备选稿 v1 状态④）
    lever.setPointerCapture(e.pointerId);
  });
  lever.addEventListener("pointermove", (e) => {
    if (!dragging) return;
    degNow = Math.max(0, Math.min(120, (Math.abs(e.clientX - startX) / 240) * 120));
    armTo(degNow, false);
    if (degNow - lastRatchet >= 15) {              // 每齿一次轻震 + 短促噪声
      navigator.vibrate?.(12);
      ratchet();
      lastRatchet = degNow;
    } else if (lastRatchet - degNow >= 15) {
      lastRatchet = degNow;                        // 退回后重新过齿能再次棘轮
    }
  });
  const advanceOnce = async () => {
    if (!needAdvance || locked) return;
    locked = true;
    page.querySelector("#notefloat").style.display = "none";
    navigator.vibrate?.(60);                     // 到位重震
    try {
      const r = await api.advance(rollId);
      needAdvance = false;
      currentSlot = r.half_slot;
      setLever(false);
      armTo(0, true);                            // 到位弹回收尾
      page.querySelector("#counter").textContent = counterText(r);
      if (activeNoteSeq !== r.seq) showNoteEntry(null, null);
      // 齿孔带走格动画（§5.4）：整格长、半格短
      const track = el(`<div class="sprocket-x moving"
        style="position:absolute;left:0;right:0;bottom:0"></div>`);
      page.querySelector(".viewfinder").append(track);
      if (r.travel === "half") track.style.animationIterationCount = 3;
      track.addEventListener("animationend", () => track.remove());
      if (r.roll_full) confirmDevelop(true);     // 拍满自动弹冲洗确认（§3.2-5）
    } catch (e) { alert(e.message); }
    finally { locked = false; }
  };
  lever.addEventListener("pointerup", async () => {
    if (!dragging) return;
    dragging = false;
    lever.querySelector(".arc").style.opacity = 0;
    if (degNow < 120) { armTo(0, true); return; }   // 没拖到位，弹回
    await advanceOnce();
  });
  lever.addEventListener("pointercancel", () => {
    dragging = false; degNow = 0;
    lever.querySelector(".arc").style.opacity = 0;
    armTo(0, true);
  });
  if (lightAdvance) lever.onclick = () => advanceOnce();
  lever.onkeydown = (event) => {
    if (event.key !== "Enter" && event.key !== " ") return;
    event.preventDefault();
    advanceOnce();
  };
  setLever(needAdvance);   // 状态恢复：待过片则扳手直接待命

  // 冲洗确认（§3.2-5）：列出照片数、空白半格数、未完成文字数；封卷不可继续拍摄、成片不可修改
  async function confirmDevelop(auto = false) {
    const r = await api.roll(rollId);
    if (r.shot_count === 0) {
      const dialog = openDialog({ title: t("rewindTitle"), message: t("rewindHint"), cancel: t("keepShooting") });
      dialog.action(t("confirmRewind"), async () => {
        await api.rewindRoll(rollId);
        dialog.body.innerHTML = `<div class="camera-rewind-animation" aria-hidden="true"><span></span></div>`;
        dialog.panel.querySelector("h2").textContent = t("rewinding");
        await new Promise(resolve => setTimeout(resolve, 650));
        dialog.close(true); go("/films");
      });
      return;
    }
    // 从帧数据估算（拍摄中卷可见帧元数据，不暴露原片，决策 #30）
    const frames = r.frames || [];
    const seqsWithB = new Set(frames.filter((f) => f.half_slot === "B").map((f) => f.seq));
    const blankB = frames.filter((f) => f.half_slot === "A" && f.half_type === "twin"
      && !seqsWithB.has(f.seq)).length;   // 孤 A：B 位将留白
    const unwritten = frames.filter((f) => f.note_status === "blank"
      && f.half_type === "note").length;
    const message = [t("developStatCount").replace("{a}", r.shot_count).replace("{b}", r.capacity),
      blankB ? t("developStatBlank").replace("{n}", blankB) : "",
      unwritten ? t("developStatNote").replace("{n}", unwritten) : "", t("developWarn")].filter(Boolean).join("\n");
    const dialog = openDialog({ title: t("developTitle"), message, cancel: t("keepShooting") });
    dialog.action(t("confirmDevelop"), async () => {
      const { task_id } = await api.develop(rollId);
      dialog.close(true); go(`/progress?roll=${rollId}&task=${task_id}`);
    });
    if (auto) navigator.vibrate?.([30, 40, 30]);
  }
  developButton.onclick = () => confirmDevelop();

  if (roll.status !== "shooting") go(`/strip?roll=${rollId}`);  // 已封卷直接看卷
  applyLanguage(page);
}
