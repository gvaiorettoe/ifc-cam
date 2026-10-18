// 音效集中模块：Web Audio 合成，无外部资源（§5.4）
let ctx = null;
function ac() {
  ctx = ctx || new (window.AudioContext || window.webkitAudioContext)();
  return ctx;
}

export function shutter() {
  const c = ac();
  const o = c.createOscillator(), g = c.createGain();
  o.type = "square"; o.frequency.value = 2400;
  g.gain.setValueAtTime(0.18, c.currentTime);
  g.gain.exponentialRampToValueAtTime(0.001, c.currentTime + 0.07);
  o.connect(g).connect(c.destination);
  o.start(); o.stop(c.currentTime + 0.08);
}

export function ratchet() {
  const c = ac();
  const o = c.createOscillator(), g = c.createGain();
  o.type = "square"; o.frequency.value = 900;
  g.gain.setValueAtTime(0.08, c.currentTime);
  g.gain.exponentialRampToValueAtTime(0.001, c.currentTime + 0.03);
  o.connect(g).connect(c.destination);
  o.start(); o.stop(c.currentTime + 0.04);
}

export function success() {
  const c = ac();
  [660, 990].forEach((freq, i) => {
    const o = c.createOscillator(), g = c.createGain();
    o.type = "sine"; o.frequency.value = freq;
    const t = c.currentTime + i * 0.12;
    g.gain.setValueAtTime(0.0001, t);
    g.gain.exponentialRampToValueAtTime(0.16, t + 0.02);
    g.gain.exponentialRampToValueAtTime(0.001, t + 0.18);
    o.connect(g).connect(c.destination);
    o.start(t); o.stop(t + 0.2);
  });
}
