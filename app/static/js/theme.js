const reducedTransparency = matchMedia("(prefers-reduced-transparency: reduce)");
const increasedContrast = matchMedia("(prefers-contrast: more)");

export const ACCENTS = [
  { id: "blue", label: "accentBlue", light: "#42678b", dark: "#93b8d5" },
  { id: "green", label: "accentGreen", light: "#28756d", dark: "#80c5b3" },
  { id: "plum", label: "accentPlum", light: "#745184", dark: "#bf9bcb" },
  { id: "coral", label: "accentCoral", light: "#a34b45", dark: "#e0a095" },
  { id: "slate", label: "accentSlate", light: "#505c69", dark: "#aebbc7" },
];

export function selectedAccent() {
  return ACCENTS.find(({ id }) => id === localStorage.getItem("accentPalette")) || ACCENTS[0];
}

export function applyGlass() {
  const root = document.documentElement;
  const mode = localStorage.getItem("glassMode") || "system";
  const capable = CSS.supports("backdrop-filter", "blur(1px)") ||
    CSS.supports("-webkit-backdrop-filter", "blur(1px)");
  const strength = Math.max(0, Math.min(100, Number(localStorage.getItem("glassStrength") ?? 48) || 0));
  const solid = !capable || mode === "off" ||
    (mode === "system" && reducedTransparency.matches);
  root.dataset.glass = solid ? "solid" : mode;
  const alpha = solid ? 1 : mode === "manual" ? .38 + strength * .0052 : .68;
  root.style.setProperty("--glass-alpha", String(increasedContrast.matches ? Math.max(alpha, .88) : alpha));
  root.style.setProperty("--glass-blur", `${solid ? 0 : mode === "manual" ? 12 + strength * .22 : 23}px`);
  root.style.setProperty("--glass-saturate", solid ? "1" : "1.45");
}

export function applyTheme() {
  // ?theme=cream|darkroom|system：一次性预览覆盖（不落库），便于调试与分享链接
  const q = new URLSearchParams(location.search).get("theme");
  const pref = q || localStorage.getItem("theme") || "system";
  const dark = pref === "darkroom" ||
    (pref === "system" && matchMedia("(prefers-color-scheme: dark)").matches);
  document.documentElement.dataset.theme = dark ? "darkroom" : "";
  const accent = selectedAccent();
  document.documentElement.style.setProperty("--user-accent", dark ? accent.dark : accent.light);
  document.documentElement.style.setProperty("--accent-ink", dark ? "#111820" : "#ffffff");
  applyGlass();
}
matchMedia("(prefers-color-scheme: dark)").addEventListener("change", applyTheme);
reducedTransparency.addEventListener("change", applyGlass);
increasedContrast.addEventListener("change", applyGlass);
applyTheme();
