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
  if (pref !== "system" && DICTS[pref]) return pref;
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

export function localeTag() {
  return { zhCN: "zh-CN", zhTW: "zh-TW", en: "en", ja: "ja", ko: "ko" }[currentLang()];
}

export function formatFramePosition(roll) {
  const frame = Math.min(Math.max(Number(roll.current_seq) || 1, 1), Number(roll.capacity) || 36);
  const slot = roll.current_slot === "B" ? "·B" : "";
  return t("framePosition").replace("{n}", frame).replace("{slot}", slot);
}

export function formatCount(key, count) {
  const selected = currentLang() === "en" && Number(count) === 1
    ? { photosCount: "photosCountOne", shotCount: "shotCountOne" }[key] || key : key;
  return t(selected).replace("{n}", count);
}

export function formatRollStats(rolls, photos) {
  if (currentLang() === "en") {
    return `${rolls} ${Number(rolls) === 1 ? "roll" : "rolls"} · ${formatCount("photosCount", photos)}`;
  }
  return t("rollsStat").replace("{r}", rolls).replace("{n}", photos);
}

export function applyLanguage(root = document) {
  root.querySelectorAll("[data-i18n]").forEach((n) => (n.textContent = t(n.dataset.i18n)));
  root.querySelectorAll("[data-i18n-ph]").forEach((n) => (n.placeholder = t(n.dataset.i18nPh)));
  document.documentElement.lang = localeTag();
  document.title = t("appName");
}
