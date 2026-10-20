import { t } from './i18n.js';

const BOLT = '<path d="M13.3 2.5 6.8 13h4.5l-.6 8.5L17.5 11H13z"/>';
const LABEL = { auto: 'flashToastAuto', on: 'flashToastOn', off: 'flashToastOff' };

export function nextFlashMode(mode) {
  return { auto: 'on', on: 'off', off: 'auto' }[mode] || 'auto';
}

export function frameLooksDark(data) {
  if (!data?.length) return false;
  let total = 0;
  for (let i = 0; i < data.length; i += 4) {
    total += data[i] * .2126 + data[i + 1] * .7152 + data[i + 2] * .0722;
  }
  return total / (data.length / 4) < 95;
}

// Web has no access to the iPhone's LED flash or light meter. This is only
// a preview-frame estimate for the prototype's white-screen flash effect.
export function shouldSimulateFlash(mode, video) {
  if (mode === 'on') return true;
  if (mode !== 'auto' || !video?.videoWidth || !video?.videoHeight) return false;
  try {
    const canvas = document.createElement('canvas');
    canvas.width = 32; canvas.height = 24;
    const ctx = canvas.getContext('2d', { willReadFrequently: true });
    ctx.drawImage(video, 0, 0, 32, 24);
    return frameLooksDark(ctx.getImageData(0, 0, 32, 24).data);
  } catch { return false; }
}

export function mountFlashControl(page, initial = 'auto') {
  const button = page.querySelector('#flash');
  const toast = page.querySelector('.camera-flash-toast');
  let mode = initial;
  let hideTimer;
  const paint = (animate = false) => {
    const badge = mode === 'auto' ? '<text x="18" y="22" font-size="8" font-weight="700">A</text>'
      : mode === 'off' ? '<path d="M4 20 20 4" class="flash-slash"/>' : '';
    button.innerHTML = `<svg viewBox="0 0 24 24" aria-hidden="true" class="camera-flash-glyph">${BOLT}${badge}</svg>`;
    button.dataset.mode = mode;
    button.setAttribute('aria-label', t(LABEL[mode]));
    if (animate) {
      button.classList.remove('flash-changed');
      void button.offsetWidth;
      button.classList.add('flash-changed');
    }
  };
  paint();
  button.onclick = () => {
    mode = nextFlashMode(mode);
    paint(true);
    toast.textContent = t(LABEL[mode]);
    toast.classList.add('visible');
    clearTimeout(hideTimer);
    hideTimer = setTimeout(() => toast.classList.remove('visible'), 1300);
  };
  return { getMode: () => mode };
}
