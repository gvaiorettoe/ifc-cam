import zhCN from "./locales/zhCN.js";
import zhTW from "./locales/zhTW.js";
import en from "./locales/en.js";
import ja from "./locales/ja.js";
import ko from "./locales/ko.js";

export const LANGS = {
  system: "跟随系统 / System / 시스템 / システム / 系統",
  zhCN: "简体中文", zhTW: "繁體中文", en: "English", ja: "日本語", ko: "한국어",
};
const DICTS = { zhCN, zhTW, en, ja, ko };

export function currentLang() {
  const pref = localStorage.getItem("lang") || "system";
  if (pref !== "system") return pref;
  const nav = (navigator.language || "en").toLowerCase();
  if (nav.includes("tw") || nav.includes("hk") || nav.includes("hant")) return "zhTW";
  if (nav.startsWith("zh")) return "zhCN";
  if (nav.startsWith("ja")) return "ja";
  if (nav.startsWith("ko")) return "ko";
  return "en";
}

export function t(key) {
  return DICTS[currentLang()][key] ?? DICTS.en[key] ?? key;
}

export function applyLanguage(root = document) {
  root.querySelectorAll("[data-i18n]").forEach((n) => (n.textContent = t(n.dataset.i18n)));
  root.querySelectorAll("[data-i18n-ph]").forEach((n) => (n.placeholder = t(n.dataset.i18nPh)));
}
