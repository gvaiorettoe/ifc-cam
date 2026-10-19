import { t } from "./i18n.js";

const clamp = (value, min, max) => Math.max(min, Math.min(max, value));

// Browser cameras expose point focus and manual AE/AF inconsistently. Keep the
// gesture and rendered exposure stable, and request hardware control when available.
export function mountCameraFocus(viewfinder, video) {
  const focus = document.createElement("div");
  focus.className = "camera-focus";
  focus.setAttribute("aria-hidden", "true");
  focus.innerHTML = `<span class="camera-focus-box"></span>
    <span class="camera-focus-rail"><span class="camera-focus-sun">☼</span></span>
    <span class="camera-focus-value"></span>
    <span class="camera-focus-lock">${t("focusLocked")}</span>`;
  viewfinder.append(focus);

  const hint = viewfinder.querySelector(".camera-gesture-hint");
  if (hint) hint.textContent = t("focusHint");
  let ev = 0;
  let gesture = null;
  let locked = false;
  let holdTimer;
  let hideTimer;
  // 显隐状态机：shown 为意图态（目标可见性）。位置与缩放全走 transform，
  // 透明度走 opacity——出现/移动/隐退全程 60fps，不触发布局
  let shown = false;
  let curX = -999, curY = -999;

  function setPose(x, y, scale) {
    focus.style.transform =
      `translate(${(x - 49).toFixed(1)}px, ${(y - 49).toFixed(1)}px) scale(${scale})`;
  }

  function hideFocus() {
    if (!shown) return;
    shown = false;
    focus.classList.remove("visible");
    setPose(curX, curY, 1.06);   // 隐退：淡出 + 轻微放大收尾
  }

  function paintExposure() {
    video.style.filter = `brightness(${Math.pow(2, ev).toFixed(3)})`;
    focus.querySelector(".camera-focus-sun").style.transform =
      `translateY(${(-ev / 3 * 42).toFixed(1)}px)`;
    focus.querySelector(".camera-focus-value").textContent =
      `${ev > 0 ? "+" : ""}${ev.toFixed(1)}`;
  }

  function scheduleHide() {
    clearTimeout(hideTimer);
    hideTimer = setTimeout(() => {
      focus.classList.remove("show-exposure");
      if (!locked) hideFocus();
    }, 2200);
  }

  function showAt(x, y) {
    clearTimeout(hideTimer);             // 新的点击打断待隐退
    focus.classList.remove("locked", "show-exposure");
    curX = x; curY = y;
    if (shown) {
      // 移动：框不消失、不显隐切换，跟手缓动滑向新点（iPhone 原生手感）
      setPose(x, y, 1);
    } else {
      // 出现：先在点击位置无过渡就位（略大 + 透明），下一拍缩放淡入
      focus.classList.add("snap");
      setPose(x, y, 1.12);
      void focus.offsetWidth;            // 初始姿态先落地，过渡才从它开始
      focus.classList.remove("snap");
      focus.classList.add("visible");
      setPose(x, y, 1);
    }
    shown = true;
    if (gesture?.swiping) focus.classList.add("show-exposure");
  }

  async function requestPointFocus(x, y, lock = false) {
    const track = video.srcObject?.getVideoTracks()?.[0];
    if (!track?.getCapabilities || !track.applyConstraints) return;
    try {
      const capabilities = track.getCapabilities();
      const constraint = {};
      if (capabilities.pointsOfInterest) constraint.pointsOfInterest = [{ x, y }];
      if (lock) {
        if (capabilities.focusMode?.includes?.("manual")) constraint.focusMode = "manual";
        if (capabilities.exposureMode?.includes?.("manual")) constraint.exposureMode = "manual";
      } else {
        if (capabilities.focusMode?.includes?.("single-shot")) constraint.focusMode = "single-shot";
        else if (capabilities.focusMode?.includes?.("continuous")) constraint.focusMode = "continuous";
        if (capabilities.exposureMode?.includes?.("continuous")) constraint.exposureMode = "continuous";
      }
      if (Object.keys(constraint).length) await track.applyConstraints({ advanced: [constraint] });
    } catch { /* The on-screen gesture still works when hardware controls are unavailable. */ }
  }

  viewfinder.addEventListener("pointerdown", (event) => {
    if (event.button !== 0 || event.target.closest("button, input, textarea, a, [role='button']")) return;
    const bounds = viewfinder.getBoundingClientRect();
    const rawX = event.clientX - bounds.left;
    const rawY = event.clientY - bounds.top;
    const x = clamp(rawX, 49, Math.max(49, bounds.width - 49));
    const y = clamp(rawY, 49, Math.max(49, bounds.height - 49));
    showAt(x, y);
    focus.classList.toggle("rail-left", x > bounds.width - 80);
    hint?.classList.add("dismissed");
    locked = false;
    clearTimeout(hideTimer);
    clearTimeout(holdTimer);
    gesture = {
      id: event.pointerId, startX: event.clientX, startY: event.clientY,
      startEv: ev, x: clamp(rawX / bounds.width, 0, 1),
      y: clamp(rawY / bounds.height, 0, 1), moved: false, swiping: false, held: false,
    };
    try { viewfinder.setPointerCapture(event.pointerId); } catch { /* Touch still works. */ }
    requestPointFocus(gesture.x, gesture.y);
    holdTimer = setTimeout(() => {
      if (!gesture || gesture.id !== event.pointerId || gesture.moved) return;
      locked = true;
      gesture.held = true;
      focus.classList.add("locked");
      requestPointFocus(gesture.x, gesture.y, true);
    }, 550);
  });

  viewfinder.addEventListener("pointermove", (event) => {
    if (!gesture || gesture.id !== event.pointerId) return;
    const dx = event.clientX - gesture.startX;
    const dy = event.clientY - gesture.startY;
    if (!gesture.swiping && (Math.abs(dx) > 10 || Math.abs(dy) > 10)) {
      gesture.moved = true;
      clearTimeout(holdTimer);
      if (Math.abs(dy) >= 10 && Math.abs(dy) >= Math.abs(dx) * 1.1) {
        gesture.swiping = true;
        if (shown) focus.classList.add("show-exposure");
      }
    }
    if (!gesture.swiping) return;
    ev = clamp(Math.round((gesture.startEv - dy / 92) * 10) / 10, -3, 3);
    paintExposure();
    clearTimeout(hideTimer);
  });

  function end(event) {
    if (!gesture || gesture.id !== event.pointerId) return;
    clearTimeout(holdTimer);
    if (gesture.swiping) focus.classList.remove("show-exposure");
    if (!gesture.swiping && !gesture.held && !gesture.moved) {
      ev = 0;
      paintExposure();
    }
    gesture = null;
    scheduleHide();
  }
  viewfinder.addEventListener("pointerup", end);
  viewfinder.addEventListener("pointercancel", end);
  viewfinder.addEventListener("contextmenu", (event) => {
    if (!event.target.closest("button, input, textarea, a, [role='button']")) event.preventDefault();
  });
  paintExposure();
  return {
    getEv: () => ev,
    isLocked: () => locked,
    cancelGesture() {
      // 双指变焦接管（职责分清）：取消本次单指手势；对焦框与已锁定状态保留
      clearTimeout(holdTimer);
      gesture = null;
      focus.classList.remove("show-exposure");
    },
  };
}
