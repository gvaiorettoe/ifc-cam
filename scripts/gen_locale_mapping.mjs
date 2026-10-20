// 从五套 Web 字典重新生成《多语言键与文案映射.md》（G3 → Xcode String Catalog 迁移用）。
// 运行：node scripts/gen_locale_mapping.mjs
import { writeFileSync } from "node:fs";

const root = new URL("../app/static/js/locales/", import.meta.url);
const langs = [["zhCN", "简中"], ["zhTW", "繁中"], ["en", "English"], ["ja", "日本語"], ["ko", "한국어"]];
const dicts = {};
for (const [code] of langs) {
  const mod = await import(new URL(`${code}.js`, root));
  dicts[code] = mod.default ?? mod[code] ?? mod[Object.keys(mod)[0]];
}
const keys = Object.keys(dicts.zhCN);
for (const [code] of langs) {
  const missing = keys.filter((k) => !(k in dicts[code]));
  if (missing.length) throw new Error(`${code} 缺 ${missing.length} 键：${missing.slice(0, 5).join(",")}`);
}
const cell = (v) => String(v ?? "").replaceAll("|", "\\|").replaceAll("\n", "<br>");
const params = (v) => [...new Set([...String(v).matchAll(/\{(\w+)\}/g)].map((m) => m[1]))].join(", ") || "—";

const lines = [
  "# 多语言键与文案映射",
  "",
  "> 由 `node scripts/gen_locale_mapping.mjs` 从 Web 字典生成（当前 " + keys.length + " 键）；供 Xcode String Catalog 迁移。用户自定义卷名保留原文，产品三款原创卷名作为品牌名保留。`zh-HK`/`zh-TW` 对应繁中；未支持语言回退英文。日期、数值用当前应用语言的 Intl 格式；复数需在 Swift String Catalog 重新定义。",
  "",
  "| key | 简中 | 繁中 | English | 日本語 | 한국어 | 参数 |",
  "| --- | --- | --- | --- | --- | --- | --- |",
];
for (const k of keys) {
  lines.push(`| ${k} | ${langs.map(([c]) => cell(dicts[c][k])).join(" | ")} | ${params(dicts.zhCN[k] ?? dicts.en[k])} |`);
}
writeFileSync(new URL("../交接文档/多语言键与文案映射.md", import.meta.url), lines.join("\n") + "\n");
console.log(`written ${keys.length} keys`);
