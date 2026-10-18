import { api } from "../api.js";
import { el, go } from "../main.js";

// 首版 3 款原创胶卷的配色气质（不复制商标图形，spec §2 版权边界；决策 #27 原创命名）
// 完整 12 款陆续开发后在此补充（订阅解锁内容，spec §3.2）
const CAN = {
  nuanyang400: ["#e8d9b8", "#c96f4a"],   // 暖阳 400：暖色人像
  qingri100: ["#dce8dd", "#6f9a7a"],     // 晴日 100：清淡日光
  moji400: ["#161616", "#8a8a8a"],       // 墨纪 400：黑白纪实
};
const canCSS = (id) => {
  const [a, b] = CAN[id] || ["#8a7f6a", "#4a4238"];   // 自定义卷：中性色
  return `background:linear-gradient(105deg, ${a} 0%, ${a} 55%, ${b} 55%, ${b} 72%, ${a} 72%);`;
};

export async function renderFilms(root) {
  if (window.innerWidth > window.innerHeight) {
    root.append(el(`<div class="page" style="align-items:center;justify-content:center">
      <p>选卷请竖屏 📱</p></div>`));
    return;   // 选卷界面锁竖屏（spec §5.1）
  }
  const films = await api.films();   // GET /api/films 返回裸列表
  const groups = [["自带", films.filter((f) => f.kind !== "custom")],
                  ["我的", films.filter((f) => f.kind === "custom")]];
  let picked = null, halfMode = "full";   // 决策 #29：三模式选一

  const page = el(`<div class="page" style="padding:16px;gap:14px;overflow-y:auto">
    <h2 style="letter-spacing:.3em;font-weight:500">选择胶卷</h2>
    <div id="groups" style="flex:1"></div>
    <div id="card" class="glass" style="padding:14px;min-height:86px">
      <p class="tag">点选一只胶卷</p>
    </div>
    <div style="display:flex;gap:8px" id="modes">
      <button class="btn mode" data-m="full">整格</button>
      <button class="btn mode" data-m="twin">双影<span class="tag">（一张底片两张照片）</span></button>
      <button class="btn mode" data-m="note">随手记<span class="tag">（照片+文字，可稍后再写）</span></button>
    </div>
    <button class="btn primary" id="load" disabled>装入相机</button>
    <button class="btn" id="custom">＋ 导入我的 .cube</button>
  </div>`);
  root.append(page);

  const gbox = page.querySelector("#groups");
  for (const [label, list] of groups) {
    if (!list.length) continue;
    const sec = el(`<div><p class="tag" style="margin:8px 0">${label}</p>
      <div style="display:flex;gap:14px;overflow-x:auto;padding:6px 2px"></div></div>`);
    for (const f of list) {
      const can = el(`<div style="min-width:64px;text-align:center;transition:transform .18s">
        <div style="width:56px;height:88px;border-radius:10px 10px 8px 8px;position:relative;
          box-shadow:2px 4px 10px rgba(0,0,0,.28), inset -6px 0 10px rgba(0,0,0,.25);${canCSS(f.id)}">
          <div style="position:absolute;top:-5px;left:8px;right:8px;height:10px;border-radius:5px;
            background:#222"></div>
        </div>
        <div class="tag" style="margin-top:6px;max-width:76px">${f.name}</div>
      </div>`);
      can.onclick = () => {
        picked = f;
        gbox.querySelectorAll(":scope > div > div > div").forEach((n) => (n.style.transform = ""));
        can.style.transform = "scale(1.12)";
        page.querySelector("#card").innerHTML =
          `<strong>${f.name}</strong> <span class="tag">ISO ${f.iso}</span>
           <p style="margin-top:6px;font-size:14px;line-height:1.7">${f.description || ""}</p>`;
        page.querySelector("#load").disabled = false;
      };
      sec.querySelector("div").append(can);
    }
    gbox.append(sec);
  }

  const modeBtns = [...page.querySelectorAll(".mode")];
  const paintModes = () => modeBtns.forEach((b) =>
    (b.style.outline = b.dataset.m === halfMode ? "2px solid var(--accent)" : ""));
  modeBtns.forEach((b) => (b.onclick = () => { halfMode = b.dataset.m; paintModes(); }));
  paintModes();
  page.querySelector("#load").onclick = async () => {
    const roll = await api.createRoll(picked.id, halfMode);
    go(`/shoot/film?roll=${roll.id}`);
  };

  page.querySelector("#custom").onclick = () => {
    const sheet = el(`<div class="glass" style="position:fixed;inset:auto 12px 12px 12px;z-index:30;
      padding:16px;display:flex;flex-direction:column;gap:10px">
      <strong>导入自定义胶卷</strong>
      <input id="cname" placeholder="名称" class="btn" style="border-radius:8px">
      <label class="tag"><input type="radio" name="cmode" value="direct" checked> 直接使用（原样套 LUT）</label>
      <label class="tag"><input type="radio" name="cmode" value="optimized"> 适配优化（保护曲线防死黑死白）</label>
      <label class="tag"><input type="checkbox" id="cgrain"> 叠加颗粒</label>
      <label class="tag"><input type="checkbox" id="chalation"> 叠加光晕</label>
      <input type="file" id="cfile" accept=".cube">
      <div style="display:flex;gap:8px;justify-content:flex-end">
        <button class="btn" id="cancel">取消</button>
        <button class="btn primary" id="ok">导入</button>
      </div></div>`);
    document.body.append(sheet);
    sheet.querySelector("#cancel").onclick = () => sheet.remove();
    sheet.querySelector("#ok").onclick = async () => {
      const file = sheet.querySelector("#cfile").files[0];
      const name = sheet.querySelector("#cname").value.trim();
      if (!file || !name) return;
      const form = new FormData();
      form.append("file", file);
      form.append("name", name);
      form.append("mode", sheet.querySelector("input[name=cmode]:checked").value);
      form.append("grain", sheet.querySelector("#cgrain").checked);
      form.append("halation", sheet.querySelector("#chalation").checked);
      try {
        await api.customFilm(form);
        sheet.remove();
        root.innerHTML = "";
        renderFilms(root);   // 刷新分组，新卷出现在「我的」
      } catch (e) { alert(e.message); }
    };
  };
}
