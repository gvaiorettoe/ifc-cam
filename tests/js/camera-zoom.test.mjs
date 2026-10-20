import assert from "node:assert/strict";
import { test } from "node:test";

let devicePref = null;
globalThis.localStorage = { getItem: (key) => (key === "camera.device" ? devicePref : null) };
Object.defineProperty(globalThis, "navigator",
  { value: { language: "zh-CN", vibrate: () => {} }, configurable: true });

class FakeElement {
  constructor() {
    this.classes = new Set();
    this.classList = {
      add: (...names) => names.forEach((n) => this.classes.add(n)),
      remove: (...names) => names.forEach((n) => this.classes.delete(n)),
      contains: (n) => this.classes.has(n),
      toggle: (n, force) => (force ? this.classes.add(n) : this.classes.delete(n)),
    };
    this.style = {};
    this.dataset = {};
    this.listeners = new Map();
    this.children = new Map();
  }
  setAttribute() {}
  append(child) { (this.appended ||= []).push(child); this.child ||= child; }
  remove() { this.removed = true; }
  querySelector(sel) {
    if (!this.children.has(sel)) this.children.set(sel, new FakeElement());
    return this.children.get(sel);
  }
  querySelectorAll(sel) { return this._qa?.(sel) ?? []; }
  addEventListener(name, handler) { this.listeners.set(name, handler); }
  getBoundingClientRect() { return { left: 0, top: 0, width: 300, height: 500 }; }
  setPointerCapture() {}
  click() { this.listeners.get("click")?.({}); }
  fire(name, x, y, pointerId = 1) {
    this.listeners.get(name)?.({
      button: 0, pointerId, clientX: x, clientY: y,
      target: { closest: () => null }, preventDefault() {},
    });
  }
}

// 组胶囊桩：镜像 pro 机型结构 13｜24 48｜100 200
function pillStub(group, focals) {
  const pill = new FakeElement();
  pill.dataset.group = group;
  pill._qa = (sel) => (sel === "b"
    ? focals.map((z) => { const b = new FakeElement(); b.dataset.zoom = String(z); return b; })
    : []);
  return pill;
}

let PILLS;
globalThis.document = {
  createElement: () => {
    const el = new FakeElement();
    el.querySelector = function (sel) {
      if (sel === ".camera-zoom-readout") return this.children.get(sel) ?? this.children.set(sel, new FakeElement()).get(sel);
      return FakeElement.prototype.querySelector.call(this, sel);
    };
    el.querySelectorAll = (sel) => (sel === ".camera-zoom-pill" ? PILLS : []);
    return el;
  },
};

const { mountCameraZoom } = await import("../../app/static/js/camera-zoom.js");

function mount() {
  const viewfinder = new FakeElement();
  const video = { style: {} };
  const conflicts = [];
  const zoomCtl = mountCameraZoom(viewfinder, video, { onConflict: () => conflicts.push(1) });
  return { viewfinder, video, conflicts, zoomCtl };
}
const group = (id) => PILLS.find((p) => p.dataset.group === id);

test("点按胶囊切档吸附；同档再点在档内焦段间循环", () => {
  PILLS = [pillStub("wide", [0.5]), pillStub("standard", [1, 2]), pillStub("tele", [4, 8])];
  const { video, zoomCtl } = mount();
  assert.equal(zoomCtl.getZoom(), 1);
  assert.equal(group("standard").classList.contains("active"), true);   // 初始 1x 标准档

  group("tele").click();
  assert.equal(zoomCtl.getZoom(), 4);
  assert.equal(video.style.transform, "scale(4.000)");
  assert.equal(group("tele").classList.contains("active"), true);

  group("tele").click();   // 长焦档内 100 → 200
  assert.equal(zoomCtl.getZoom(), 8);
  assert.equal(video.style.transform, "scale(8.000)");

  group("wide").click();   // 广角 0.5x：画面不缩（Web 单摄无法更广），只切高亮
  assert.equal(zoomCtl.getZoom(), 0.5);
  assert.equal(video.style.transform, "scale(1.000)");
  assert.equal(group("wide").classList.contains("active"), true);
});

test("双指捏合连续缩放，第二指落下触发对焦让位一次", () => {
  PILLS = [pillStub("wide", [0.5]), pillStub("standard", [1, 2]), pillStub("tele", [4, 8])];
  const { viewfinder, video, conflicts, zoomCtl } = mount();
  viewfinder.fire("pointerdown", 100, 300, 1);
  assert.equal(conflicts.length, 0);                      // 单指不触发
  viewfinder.fire("pointerdown", 300, 300, 2);
  assert.equal(conflicts.length, 1);                      // 双指介入，对焦让位

  viewfinder.fire("pointermove", 420, 300, 2);            // 200 → 320：×1.6
  assert.equal(Math.round(zoomCtl.getZoom() * 10) / 10, 1.6);
  assert.equal(video.style.transform, "scale(1.600)");

  // 松开：1.6 不在任何锚点 ±4% 内，保持当前值不吸附
  viewfinder.fire("pointerup", 420, 300, 2);
  viewfinder.fire("pointerup", 100, 300, 1);
  assert.equal(Math.round(zoomCtl.getZoom() * 100) / 100, 1.6);
});

test("捏合结束吸附最近锚点（±4% 内）", () => {
  PILLS = [pillStub("wide", [0.5]), pillStub("standard", [1, 2]), pillStub("tele", [4, 8])];
  const { viewfinder, zoomCtl } = mount();
  viewfinder.fire("pointerdown", 100, 300, 1);
  viewfinder.fire("pointerdown", 300, 300, 2);
  viewfinder.fire("pointermove", 410, 300, 2);            // 200 → 310：×1.55
  viewfinder.fire("pointermove", 200, 300, 2);            // 200 → 100：×0.5…不对，重算
  viewfinder.fire("pointermove", 412, 300, 2);            // 200 → 312：×1.56
  assert.equal(Math.round(zoomCtl.getZoom() * 100) / 100, 1.56);
  viewfinder.fire("pointermove", 416, 300, 2);            // 200 → 316：×1.58
  // 1.58 距锚点 1（-58%）与 2（+26%）都超 4%，手动推到 2.05 附近：距离比 = 2.05/1.58
  // 312 × (2.05/1.58) ≈ 405
  viewfinder.fire("pointermove", 505, 300, 2);            // 200 → 405：×2.025
  assert.equal(Math.round(zoomCtl.getZoom() * 100) / 100, 2.03);
  viewfinder.fire("pointerup", 505, 300, 2);
  viewfinder.fire("pointerup", 100, 300, 1);
  assert.ok(Math.abs(zoomCtl.getZoom() - 2.03) < 0.01
    || Math.abs(zoomCtl.getZoom() - 2) < 0.001);          // 2.03 在锚点 2 的 ±4% 内 → 吸附到 2
  assert.equal(zoomCtl.getZoom(), 2);
});

test("无长焦机型：隐藏长焦档，数码变焦上限保留", () => {
  devicePref = "standard";
  PILLS = [pillStub("wide", [0.5]), pillStub("standard", [1, 2])];   // standard 机型
  const { viewfinder, zoomCtl } = mount();
  assert.equal(PILLS.some((p) => p.dataset.group === "tele"), false);
  assert.equal(zoomCtl.device.id, "standard");
  viewfinder.fire("pointerdown", 100, 300, 1);
  viewfinder.fire("pointerdown", 300, 300, 2);
  viewfinder.fire("pointermove", 900, 300, 2);            // ×4 → 顶住 maxDigitalZoom 4
  viewfinder.fire("pointermove", 1900, 300, 2);           // ×9 → 仍钳在 4
  assert.equal(zoomCtl.getZoom(), 4);
  devicePref = null;
});

test("读数吸附锚点时显示标称焦段，锚点间显示等效换算", () => {
  PILLS = [pillStub("wide", [0.5]), pillStub("standard", [1, 2]), pillStub("tele", [4, 8])];
  const { viewfinder, zoomCtl } = mount();
  const readout = viewfinder.appended[0].children.get(".camera-zoom-readout");
  assert.equal(readout.textContent, "24mm");        // 初始 1x 锚点
  group("tele").click();
  assert.equal(readout.textContent, "100mm");       // 4x 锚点标称 100mm，而非 24×4=96mm
  zoomCtl.setZoom(1.6);
  assert.equal(readout.textContent, "38mm");        // 锚点间按 24mm 等效换算
});
