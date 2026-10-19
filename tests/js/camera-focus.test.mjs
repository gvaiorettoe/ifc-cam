import assert from "node:assert/strict";
import { test } from "node:test";

globalThis.localStorage = { getItem: () => null };
Object.defineProperty(globalThis, "navigator", { value: { language: "zh-CN" }, configurable: true });

class FakeElement {
  constructor() {
    this.classes = new Set();
    this.classList = {
      add: (...names) => names.forEach((name) => this.classes.add(name)),
      remove: (...names) => names.forEach((name) => this.classes.delete(name)),
      contains: (name) => this.classes.has(name),
      toggle: (name, force) => {
        if (force) this.classes.add(name);
        else this.classes.delete(name);
      },
    };
    this.style = {};
    this.listeners = new Map();
    this.children = new Map();
  }
  setAttribute() {}
  append(child) {
    this.appended ||= [];
    this.appended.push(child);
    this.child ||= child;
  }
  cloneNode() {
    const copy = new FakeElement();
    copy.classes = new Set(this.classes);
    copy.style = { ...this.style };
    return copy;
  }
  remove() { this.removed = true; }
  querySelector(selector) {
    if (!this.children.has(selector)) this.children.set(selector, new FakeElement());
    return this.children.get(selector);
  }
  addEventListener(name, handler) { this.listeners.set(name, handler); }
  getBoundingClientRect() { return { left: 0, top: 0, width: 300, height: 500 }; }
  setPointerCapture() {}
  fire(name, x, y, pointerId = 1) {
    this.listeners.get(name)?.({
      button: 0, pointerId, clientX: x, clientY: y,
      target: { closest: () => null }, preventDefault() {},
    });
  }
}

globalThis.document = { createElement: () => new FakeElement() };
globalThis.requestAnimationFrame = (callback) => setTimeout(callback, 0);
const { mountCameraFocus } = await import("../../app/static/js/camera-focus.js");

test("tap focuses without showing exposure; vertical swipe reveals and adjusts it", async () => {
  const viewfinder = new FakeElement();
  const video = { style: {}, srcObject: null };
  const controls = mountCameraFocus(viewfinder, video);
  const focus = viewfinder.child;

  viewfinder.fire("pointerdown", 150, 200);
  assert.equal(focus.classList.contains("visible"), true);
  assert.equal(focus.classList.contains("show-exposure"), false);
  viewfinder.fire("pointerup", 150, 200);
  assert.equal(controls.getEv(), 0);

  viewfinder.fire("pointerdown", 150, 200);
  viewfinder.fire("pointermove", 151, 100);
  // 新模型：框已在场（不消失重现），下滑开始即出曝光轨
  assert.equal(focus.classList.contains("show-exposure"), true);
  assert.ok(controls.getEv() > 0);
  viewfinder.fire("pointerup", 151, 100);
  assert.equal(focus.classList.contains("show-exposure"), false);

  viewfinder.fire("pointerdown", 150, 200);
  assert.equal(focus.classList.contains("show-exposure"), false);
  viewfinder.fire("pointerup", 150, 200);
  assert.equal(controls.getEv(), 0);
});

test("second tap glides the visible frame to the new point without vanishing", async () => {
  const viewfinder = new FakeElement();
  mountCameraFocus(viewfinder, { style: {}, srcObject: null });
  const focus = viewfinder.child;

  viewfinder.fire("pointerdown", 100, 200);
  assert.equal(viewfinder.appended.length, 1);
  assert.equal(focus.classList.contains("visible"), true);
  assert.equal(focus.classList.contains("snap"), false);        // 就位姿态已清场
  assert.equal(focus.style.transform, "translate(51.0px, 151.0px) scale(1)");
  viewfinder.fire("pointerup", 100, 200);

  // 移动：框保持 visible，transform 带缩放 1 滑向新点——不消失、不重现
  viewfinder.fire("pointerdown", 210, 300);
  assert.equal(focus.classList.contains("visible"), true);
  assert.equal(focus.style.transform, "translate(161.0px, 251.0px) scale(1)");
  viewfinder.fire("pointerup", 210, 300);
});

test("release fades the frame out with a slight scale-up; a new tap re-appears at its point", async () => {
  const viewfinder = new FakeElement();
  mountCameraFocus(viewfinder, { style: {}, srcObject: null });
  const focus = viewfinder.child;

  viewfinder.fire("pointerdown", 100, 200);
  viewfinder.fire("pointerup", 100, 200);
  assert.equal(focus.classList.contains("visible"), true);
  await new Promise((resolve) => setTimeout(resolve, 2300));     // 延迟自动隐退
  assert.equal(focus.classList.contains("visible"), false);
  assert.equal(focus.style.transform, "translate(51.0px, 151.0px) scale(1.06)");

  // 隐退后再点：在新点重新出现（不携带旧位置滑过来）
  viewfinder.fire("pointerdown", 210, 300);
  assert.equal(focus.classList.contains("visible"), true);
  assert.equal(focus.style.transform, "translate(161.0px, 251.0px) scale(1)");
  viewfinder.fire("pointerup", 210, 300);
});

test("long press locks AE/AF until the next tap", async () => {
  const viewfinder = new FakeElement();
  const requested = [];
  const video = {
    style: {},
    srcObject: { getVideoTracks: () => [{
      getCapabilities: () => ({ pointsOfInterest: true, focusMode: ["manual", "continuous"], exposureMode: ["manual", "continuous"] }),
      applyConstraints: async (value) => { requested.push(value); },
    }] },
  };
  const controls = mountCameraFocus(viewfinder, video);
  viewfinder.fire("pointerdown", 100, 220);
  await new Promise((resolve) => setTimeout(resolve, 570));
  assert.equal(controls.isLocked(), true);
  assert.equal(viewfinder.child.classList.contains("locked"), true);
  assert.equal(viewfinder.child.classList.contains("show-exposure"), false);
  assert.equal(requested.at(-1).advanced[0].focusMode, "manual");
  assert.equal(requested.at(-1).advanced[0].exposureMode, "manual");
  viewfinder.fire("pointerup", 100, 220);
  viewfinder.fire("pointerdown", 160, 240);
  assert.equal(controls.isLocked(), false);
  viewfinder.fire("pointerup", 160, 240);
});
