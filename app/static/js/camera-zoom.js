import { t } from "./i18n.js";

const clamp = (value, min, max) => Math.max(min, Math.min(max, value));

// 机型镜头配置（决策 D3/#18 细化）：Web 样机无法探测真实镜头，用配置对象模拟；
// iOS 阶段把 currentDevice() 换成真机探测（AVCaptureDevice 枚举），返回同构配置即可。
const DEVICE_PROFILES = {
  // 模拟 iPhone Pro：广角 13 ｜ 标准 24 48 ｜ 长焦 100 200
  pro: {
    id: "pro",
    groups: [
      { id: "wide", labelKey: "zoomWide", focals: [{ mm: 13, zoom: 0.5 }] },
      { id: "standard", labelKey: "zoomStandard", focals: [{ mm: 24, zoom: 1 }, { mm: 48, zoom: 2 }] },
      { id: "tele", labelKey: "zoomTele", focals: [{ mm: 100, zoom: 4 }, { mm: 200, zoom: 8 }] },
    ],
    maxDigitalZoom: 8,
  },
  // 模拟无长焦机型：去掉长焦档，双指数码变焦能力保留
  standard: {
    id: "standard",
    groups: [
      { id: "wide", labelKey: "zoomWide", focals: [{ mm: 13, zoom: 0.5 }] },
      { id: "standard", labelKey: "zoomStandard", focals: [{ mm: 24, zoom: 1 }, { mm: 48, zoom: 2 }] },
    ],
    maxDigitalZoom: 4,
  },
};

// 预留真机接口：iOS 阶段在此读机型并返回对应配置
export function currentDevice() {
  return DEVICE_PROFILES[localStorage.getItem("camera.device")] || DEVICE_PROFILES.pro;
}

const SNAP_RATIO = 0.04;   // 锚点吸附容差（±4%）
const eqMm = (z) => Math.round(24 * z);

// 变焦交互：底部焦段分组胶囊（点按切换/循环）+ 双指捏合连续缩放。
// 职责分清：单指归对焦（camera-focus），双指归变焦；第二指落下时经 onConflict 让出。
export function mountCameraZoom(viewfinder, video, { onConflict } = {}) {
  const device = currentDevice();
  const anchors = device.groups.flatMap((g) => g.focals.map((f) => f.zoom));
  const anchorMm = new Map(device.groups.flatMap((g) => g.focals.map((f) => [f.zoom, f.mm])));
  const minZoom = Math.min(...anchors);
  const maxZoom = device.maxDigitalZoom;

  const bar = document.createElement("div");
  bar.className = "camera-zoom";
  bar.innerHTML = `<div class="camera-zoom-readout" aria-hidden="true">24mm</div>
    <div class="camera-zoom-pills">${device.groups.map((g) => `
      <button class="camera-zoom-pill" data-group="${g.id}" aria-label="${t(g.labelKey)}">${g.focals.map((f) => `<b data-zoom="${f.zoom}">${f.mm}</b>`).join("")}</button>`).join("")}
    </div>`;
  viewfinder.append(bar);
  const readout = bar.querySelector(".camera-zoom-readout");
  const pills = [...bar.querySelectorAll(".camera-zoom-pill")];

  let zoom = 1;
  let pinching = false;
  let startDist = 0;
  let startZoom = 1;
  let readoutTimer;
  const points = new Map();   // pointerId → {x, y}

  // Web 数码裁切：单摄画面即 1x(24mm)，广角 0.5x 无法更广——只切高亮不缩画面
  const displayScale = (z) => Math.max(1, z);

  function applyVideo(animated) {
    video.style.transition = animated ? "transform .2s cubic-bezier(.25,.8,.3,1)" : "none";
    video.style.transform = `scale(${displayScale(zoom).toFixed(3)})`;
  }

  function nearestAnchor(z = zoom) {
    return anchors.reduce((best, a) =>
      Math.abs(a - z) / a < Math.abs(best - z) / best ? a : best, anchors[0]);
  }

  function paint(animateReadout = false) {
    const near = nearestAnchor();
    const snapped = Math.abs(near - zoom) / near <= SNAP_RATIO;
    for (const pill of pills) {
      const inGroup = [...pill.querySelectorAll("b")].some((b) => Number(b.dataset.zoom) === near);
      pill.classList.toggle("active", snapped && inGroup);
      for (const b of pill.querySelectorAll("b")) {
        b.classList.toggle("on", snapped && Number(b.dataset.zoom) === near);
      }
    }
    // 吸附锚点时显示该档标称焦段（胶囊文案 13/24/48/100/200），否则按 24mm 等效换算
    readout.textContent = `${snapped && anchorMm.has(near) ? anchorMm.get(near) : eqMm(zoom)}mm`;
    if (animateReadout) {
      readout.classList.add("show");
      clearTimeout(readoutTimer);
      readoutTimer = setTimeout(() => readout.classList.remove("show"), 1200);
    }
  }

  function setZoom(z, { animated = false, readout: showReadout = false } = {}) {
    zoom = clamp(z, minZoom, maxZoom);
    applyVideo(animated);
    paint(showReadout);
  }

  function snapIfNear() {
    const near = nearestAnchor();
    if (Math.abs(near - zoom) / near <= SNAP_RATIO) {
      setZoom(near, { animated: true });
      navigator.vibrate?.(8);   // 吸附轻震（iPhone 手感）
    }
  }

  // —— 分组胶囊：点按切档吸附；同档再点循环档内焦段 ——
  for (const pill of pills) {
    pill.addEventListener("click", () => {
      const group = device.groups.find((g) => g.id === pill.dataset.group);
      const wasActive = pill.classList.contains("active");
      let target = group.focals[0].zoom;
      if (wasActive && group.focals.length > 1) {
        const idx = group.focals.findIndex((f) => Math.abs(f.zoom - zoom) / f.zoom <= SNAP_RATIO);
        target = group.focals[(idx + 1) % group.focals.length].zoom;
      }
      setZoom(target, { animated: true, readout: true });
      navigator.vibrate?.(8);
    });
  }

  // —— 双指捏合：距离比连续缩放，结束吸附锚点 ——
  const distance = () => {
    const [a, b] = [...points.values()];
    return Math.hypot(a.x - b.x, a.y - b.y);
  };
  viewfinder.addEventListener("pointerdown", (event) => {
    if (event.target.closest("button, input, textarea, a, [role='button']")) return;
    points.set(event.pointerId, { x: event.clientX, y: event.clientY });
    if (points.size === 2) {
      pinching = true;
      startDist = distance();
      startZoom = zoom;
      onConflict?.();          // 双指介入：单指对焦手势让位（对焦框与锁定保留）
      navigator.vibrate?.(6);
      readout.classList.add("show");
    }
    try { viewfinder.setPointerCapture(event.pointerId); } catch { /* 触摸设备同样工作 */ }
  });
  viewfinder.addEventListener("pointermove", (event) => {
    if (!points.has(event.pointerId)) return;
    points.set(event.pointerId, { x: event.clientX, y: event.clientY });
    if (!pinching || points.size !== 2 || startDist <= 0) return;
    setZoom(startZoom * (distance() / startDist));
  });
  function endPoint(event) {
    const wasPinching = pinching && points.has(event.pointerId);
    points.delete(event.pointerId);
    if (points.size < 2 && pinching) {
      pinching = false;
      readout.classList.remove("show");
      snapIfNear();
    } else if (wasPinching) {
      snapIfNear();
    }
  }
  viewfinder.addEventListener("pointerup", endPoint);
  viewfinder.addEventListener("pointercancel", endPoint);

  video.style.willChange = "transform";
  applyVideo(false);
  paint();
  return {
    getZoom: () => zoom,
    setZoom: (z) => setZoom(z, { animated: true, readout: true }),
    device,
  };
}
