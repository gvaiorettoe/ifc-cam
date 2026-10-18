export function applyTheme() {
  const pref = localStorage.getItem("theme") || "system";
  const dark = pref === "darkroom" ||
    (pref === "system" && matchMedia("(prefers-color-scheme: dark)").matches);
  document.documentElement.dataset.theme = dark ? "darkroom" : "";
  const accent = localStorage.getItem("accent");
  if (accent) document.documentElement.style.setProperty("--user-accent", accent);
  else document.documentElement.style.removeProperty("--user-accent");
}
matchMedia("(prefers-color-scheme: dark)").addEventListener("change", applyTheme);
applyTheme();
