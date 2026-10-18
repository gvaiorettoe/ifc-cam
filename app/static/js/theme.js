export function applyTheme() {
  // ?theme=cream|darkroom|system：一次性预览覆盖（不落库），便于调试与分享链接
  const q = new URLSearchParams(location.search).get("theme");
  const pref = q || localStorage.getItem("theme") || "system";
  const dark = pref === "darkroom" ||
    (pref === "system" && matchMedia("(prefers-color-scheme: dark)").matches);
  document.documentElement.dataset.theme = dark ? "darkroom" : "";
  const accent = localStorage.getItem("accent");
  if (accent) document.documentElement.style.setProperty("--user-accent", accent);
  else document.documentElement.style.removeProperty("--user-accent");
}
matchMedia("(prefers-color-scheme: dark)").addEventListener("change", applyTheme);
applyTheme();
