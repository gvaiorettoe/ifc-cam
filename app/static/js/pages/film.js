import { api } from "../api.js";
import { el, go } from "../main.js";
import { t, applyLanguage } from "../i18n.js";
import { shutter, ratchet } from "../sound.js";

export async function renderFilm(root, params) {
  const rollId = params.get("roll");
  // 无 roll 参数或卷不存在：有在拍卷自动恢复该卷（技术修正 #9 状态恢复闭环），否则回选卷页
  let roll = rollId ? await api.roll(rollId).catch(() => null) : null;
  if (!roll) {
    const shooting = (await api.rolls()).rolls.find((r) => r.status === "shooting");
    go(shooting ? `/shoot/film?roll=${shooting.id}` : "/films");
    return;
  }
  let ev = 0, flash = "auto", locked = false;
  // 状态恢复（GPT 评审修正）：刷新/重进时从后端恢复过片状态，不丢进度
  let needAdvance = !!roll.pending_advance;
  // 计数拆分（技术修正 #8）：格位与已拍张数分开；display 为后端数据不翻译
  const counterText = (r) => `${r.display} ｜ ${t("shotCount").replace("{n}", r.shot_count)}`;

  const page = el(`<div class="page shoot-page">
    <div class="shoot-topbar" style="position:relative;display:flex;justify-content:center;padding:10px">
      <button class="bkbtn" id="home" aria-label="返回"
        style="position:absolute;left:8px;top:50%;transform:translateY(-50%)">‹</button>
      <button class="btn" id="flash"></button>
    </div>
    <div class="viewfinder" style="margin:2px 12px;border-radius:14px">
      <video autoplay playsinline muted></video>
      <div style="position:absolute;left:50%;top:50%;transform:translate(-50%,-50%);width:64px;height:64px;
        border:1.5px solid rgba(255,255,255,.85);border-radius:6px;pointer-events:none"></div>
      <span class="chip chip-iso">ISO ${roll.iso ?? "—"}</span>
      <span class="chip chip-ctr" id="counter">${counterText(roll)}</span>
      <div id="blackout" style="position:absolute;inset:0;background:#000;opacity:0;pointer-events:none"></div>
      <div id="notefloat" style="position:absolute;left:50%;bottom:14px;transform:translateX(-50%);display:none"
           class="glass"></div>
    </div>
    <div class="shoot-ev" style="display:flex;align-items:center;gap:10px;padding:0 18px">
      <span class="tag">−3</span>
      <input id="ev" type="range" min="-3" max="3" step="0.5" value="0" style="flex:1">
      <span class="tag">+3</span>
      <span id="evv" class="tag" style="min-width:44px;text-align:right;opacity:1">EV 0</span>
    </div>
    <div class="shoot-modes" id="modes" style="display:flex;justify-content:center;gap:8px;padding:10px 0 2px">
      <button class="btn smode" data-m="full" data-i18n="modeFull">整格</button>
      <button class="btn smode" data-m="twin" data-i18n="modeTwin">双影</button>
      <button class="btn smode" data-m="note" data-i18n="modeNote">随手记</button>
    </div>
    <div class="glass shoot-bar" style="margin:10px;display:flex;align-items:center;justify-content:space-between;padding:12px">
      <button class="btn" id="develop" data-i18n="develop">冲洗</button>
      <button id="shutter" style="width:70px;height:70px;border-radius:50%;border:3px solid var(--ink);
        background:transparent;display:flex;align-items:center;justify-content:center;padding:0">
        <i style="width:56px;height:56px;border-radius:50%;background:#fdfbf4;display:block;
          box-shadow:inset 0 0 0 1px rgba(0,0,0,.08)"></i>
      </button>
      <div id="lever" role="button" aria-label="${t("lever")}" style="width:64px;height:64px;position:relative;
        touch-action:none;opacity:.45;cursor:pointer">
        <div class="arc" style="position:absolute;inset:-7px;border-radius:50%;border:1.5px dashed var(--accent);
          border-bottom-color:transparent;border-left-color:transparent;transform:rotate(-10deg);
          opacity:0;transition:opacity .15s"></div>
        <div class="arm" style="position:absolute;left:50%;top:50%;width:32px;height:10px;margin-top:-5px;
          border-radius:5px;transform-origin:left center;transform:rotate(-35deg);
          background:linear-gradient(180deg,color-mix(in srgb,var(--ink) 82%,#fff),var(--ink))"></div>
        <div class="hub" style="position:absolute;left:50%;top:50%;width:25px;height:25px;border-radius:50%;
          transform:translate(-50%,-50%);
          background:radial-gradient(circle at 35% 30%,color-mix(in srgb,var(--ink) 68%,#fff),var(--ink) 68%)"></div>
      </div>
    </div>
  </div>`);
  root.append(page);

  // 文案同步就绪，摄像头并行初始化（权限未决期间顶栏不留空）
  const video = page.querySelector("video");
  const flashBtn = page.querySelector("#flash");
  const flashLabel = () => ({ off: t("flashOff"), on: t("flashOn"), auto: t("flashAuto") })[flash];
  flashBtn.textContent = flashLabel();
  flashBtn.onclick = () => {
    flash = { off: "on", on: "auto", auto: "off" }[flash];
    flashBtn.textContent = flashLabel();
  };
  page.querySelector("#ev").oninput = (e) => {
    ev = parseFloat(e.target.value);
    page.querySelector("#evv").textContent = `EV ${ev > 0 ? `+${ev}` : `${ev}`}`;
  };
  // 半格三模式格间切换（§5.3，后端强制：待过片/双影 B 格不可切，409 兜底）
  let halfMode = roll.half_mode || "full";
  const smodes = [...page.querySelectorAll(".smode")];
  const paintSmodes = () => smodes.forEach((b) => {
    const on = b.dataset.m === halfMode;
    b.style.background = on ? "var(--ink)" : "";
    b.style.color = on ? "var(--bg)" : "";
    b.style.borderColor = on ? "var(--ink)" : "";
    b.disabled = needAdvance;
  });
  smodes.forEach((b) => (b.onclick = async () => {
    if (b.dataset.m === halfMode) return;
    try {
      const r = await api.setMode(rollId, b.dataset.m);
      halfMode = r.half_mode ?? b.dataset.m;
      paintSmodes();
    } catch (e) { alert(e.message); }
  }));
  paintSmodes();
  navigator.mediaDevices.getUserMedia({ video: { facingMode: "environment" } })
    .then((s) => { video.srcObject = s; })
    .catch(() => page.querySelector(".viewfinder").prepend(
      el(`<p style="color:#fff;padding:24px">${t("noCamera")}</p>`)));
  // 左上 ‹ 回主页：退出前停摄像头流
  page.querySelector("#home").onclick = () => {
    video.srcObject?.getTracks().forEach((tr) => tr.stop());
    go("/");
  };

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

  // 随手记小浮层：拍 A 格后弹出，不遮挡取景器（§5.3）；
  // 决策 #29：「稍后再写」直接收起，不阻塞过片，封卷前可在拉卷页补写
  function noteFloat(frameId) {
    const box = page.querySelector("#notefloat");
    box.style.display = "flex";
    box.innerHTML = "";
    box.append(el(`<div style="display:flex;gap:8px;align-items:center;padding:8px 12px">
      <input id="nf" placeholder="${t("notePlaceholder")}" style="border:none;border-bottom:1px dashed var(--hairline);background:transparent;outline:none;font-family:inherit;width:150px">
      <button class="btn" id="nfmic" style="padding:6px 10px">🎙</button>
      <button class="btn primary" id="nfok" style="padding:6px 14px">${t("done")}</button>
      <button class="btn" id="nflater" style="padding:6px 10px">${t("later")}</button>
    </div>`));
    const hide = () => (box.style.display = "none");
    box.querySelector("#nfok").onclick = async () => {
      await api.frameNote(frameId, { note: box.querySelector("#nf").value.trim() });
      hide();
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

  shutterBtn.onclick = async () => {
    if (locked) return;
    if (needAdvance) { reject(); return; }
    locked = true;
    const bo = page.querySelector("#blackout");
    bo.style.opacity = 1;                        // 黑屏 ~0.2s 模拟反光板（§5.2-1）
    shutter();                                   // 快门音（sound.js）
    const c = document.createElement("canvas");
    c.width = video.videoWidth; c.height = video.videoHeight;
    c.getContext("2d").drawImage(video, 0, 0);
    const blob = await new Promise((r) => c.toBlob(r, "image/png"));
    const form = new FormData();
    form.append("file", blob, "frame.png");
    form.append("ev", String(ev));
    try {
      const r = await api.shoot(rollId, form);
      needAdvance = true;
      setLever(true);
      page.querySelector("#counter").textContent = counterText(r);
      if (r.half_type === "note") noteFloat(r.frame_id);   // 随手记卷拍 A 格弹浮层
    } catch (e) {
      if (!/未过片/.test(e.message)) alert(e.message);
      else reject();
    }
    setTimeout(() => (bo.style.opacity = 0), 200);
    locked = false;
  };

  // 过片扳手：沿弧线拖拽 ≥120°（§5.2-3/4）；拨杆绕枢轴真实转动，不到位弹回
  let dragging = false, acc = 0, lastX = 0, lastRatchet = 0;
  const armTo = (deg, animate) => {
    leverArm.style.transition = animate ? "transform .22s ease-out" : "none";
    leverArm.style.transform = `rotate(${LEVER_REST + deg}deg)`;
  };
  lever.addEventListener("pointerdown", (e) => {
    if (!needAdvance) return;
    dragging = true; acc = 0; lastX = e.clientX;
    armTo(0, false);
    lever.querySelector(".arc").style.opacity = 1;   // 拖拽弧线引导（备选稿 v1 状态④）
    lever.setPointerCapture(e.pointerId);
  });
  lever.addEventListener("pointermove", (e) => {
    if (!dragging) return;
    acc += Math.abs(e.clientX - lastX);          // Web 近似：横向位移映射角度
    lastX = e.clientX;
    const deg = (acc / 240) * 120;
    armTo(Math.min(deg, 120), false);
    if (deg - lastRatchet >= 15) {               // 每齿一次轻震 + 短促噪声
      navigator.vibrate?.(12);
      ratchet();
      lastRatchet = deg;
    }
  });
  lever.addEventListener("pointerup", async () => {
    if (!dragging) return;
    dragging = false;
    lever.querySelector(".arc").style.opacity = 0;
    const deg = (acc / 240) * 120;
    if (deg < 120) { armTo(0, true); return; }   // 没拖到位，弹回
    navigator.vibrate?.(60);                     // 到位重震
    try {
      const r = await api.advance(rollId);
      needAdvance = false;
      setLever(false);
      armTo(0, true);                            // 到位弹回收尾
      page.querySelector("#counter").textContent = counterText(r);
      // 齿孔带走格动画（§5.4）：整格长、半格短
      const track = el(`<div class="sprocket-x moving"
        style="position:absolute;left:0;right:0;bottom:0"></div>`);
      page.querySelector(".viewfinder").append(track);
      if (r.travel === "half") track.style.animationIterationCount = 3;
      track.addEventListener("animationend", () => track.remove());
      if (r.roll_full) confirmDevelop(true);     // 拍满自动弹冲洗确认（§3.2-5）
    } catch (e) { alert(e.message); }
  });
  setLever(needAdvance);   // 状态恢复：待过片则扳手直接待命

  // 冲洗确认（§3.2-5）：列出照片数、空白半格数、未完成文字数；封卷不可继续拍摄、成片不可修改
  async function confirmDevelop(auto = false) {
    const r = await api.roll(rollId);
    // 从帧数据估算（拍摄中卷可见帧元数据，不暴露原片，决策 #30）
    const frames = r.frames || [];
    const seqsWithB = new Set(frames.filter((f) => f.half_slot === "B").map((f) => f.seq));
    const blankB = frames.filter((f) => f.half_slot === "A" && f.half_type !== "full"
      && !seqsWithB.has(f.seq)).length;   // 孤 A：B 位将留白
    const unwritten = frames.filter((f) => f.note_status === "blank"
      && f.half_type === "note").length;
    const modal = el(`<div style="position:fixed;inset:0;background:rgba(0,0,0,.45);z-index:40;
      display:flex;align-items:center;justify-content:center">
      <div class="glass" style="padding:22px;max-width:320px;display:flex;flex-direction:column;gap:14px">
        <strong>${t("developTitle")}</strong>
        <p style="font-size:14px;line-height:1.8">${t("developStatCount").replace("{a}", r.shot_count).replace("{b}", r.capacity)}
          ${blankB ? `<br>· ${t("developStatBlank").replace("{n}", blankB)}` : ""}
          ${unwritten ? `<br>· ${t("developStatNote").replace("{n}", unwritten)}` : ""}
          <br>${t("developWarn")}</p>
        <div style="display:flex;gap:10px;justify-content:flex-end">
          <button class="btn" id="c">${t("keepShooting")}</button>
          <button class="btn primary" id="ok">${t("confirmDevelop")}</button>
        </div></div></div>`);
    document.body.append(modal);
    modal.querySelector("#c").onclick = () => modal.remove();
    modal.querySelector("#ok").onclick = async () => {
      try {
        const { task_id } = await api.develop(rollId);
        modal.remove();
        go(`/progress?roll=${rollId}&task=${task_id}`);
      } catch (e) { alert(e.message); modal.remove(); }
    };
    if (auto) navigator.vibrate?.([30, 40, 30]);
  }
  page.querySelector("#develop").onclick = () => confirmDevelop();

  if (roll.status !== "shooting") go(`/strip?roll=${rollId}`);  // 已封卷直接看卷
  applyLanguage(page);
}
