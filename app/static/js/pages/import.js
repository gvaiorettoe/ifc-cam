import { api } from "../api.js";
import { el, go } from "../main.js";

const GROUPS = [
  ["卷信息", [["name", "卷名称"], ["film_stock", "底片"], ["film_info", "胶片信息"], ["format", "画幅"]]],
  ["拍摄", [["camera", "拍摄相机"], ["shoot_started_at", "开始拍摄时间"]]],
  ["冲洗", [["dev_process", "冲洗工艺"], ["dev_machine", "冲洗机器"], ["dev_lab", "冲洗店铺"], ["developed_at", "冲洗时间"]]],
];

export function renderImport(root) {
  let files = [];
  const page = el(`<div class="page">
    <div class="glass" style="margin:12px;padding:12px"><strong style="letter-spacing:.3em">导入真实胶卷</strong>
      <p class="tag" style="margin-top:6px">全部字段可留空 · 导入即封卷 · 不做调色</p></div>
    <div style="flex:1;overflow-y:auto;padding:0 14px" id="form"></div>
    <div style="padding:14px;display:flex;gap:10px;justify-content:center">
      <button class="btn" id="back">取消</button>
      <button class="btn primary" id="submit" disabled>导入封卷</button>
    </div>
  </div>`);
  root.append(page);
  const form = page.querySelector("#form");

  for (const [label, fields] of GROUPS) {
    const sec = el(`<div style="margin:12px 0"><p class="tag">${label}</p></div>`);
    for (const [key, ph] of fields) {
      sec.append(el(`<input name="${key}" placeholder="${ph}" class="btn"
        style="display:block;width:100%;margin:8px 0;border-radius:8px;text-align:left">`));
    }
    form.append(sec);
  }

  form.append(el(`<div style="margin:12px 0"><p class="tag">选片（1–36 张，按底片顺序排列）</p>
    <input type="file" id="files" accept="image/*" multiple>
    <div id="list" style="margin-top:10px;display:flex;flex-direction:column;gap:6px"></div></div>`));

  const listEl = form.querySelector("#list");
  const submitBtn = page.querySelector("#submit");
  function renderList() {
    listEl.innerHTML = "";
    files.forEach((f, i) => {
      const row = el(`<div class="glass" style="display:flex;align-items:center;gap:10px;padding:6px 10px">
        <span class="tag">${i + 1}</span>
        <img src="${URL.createObjectURL(f)}" style="width:44px;height:34px;object-fit:cover;border-radius:4px">
        <span style="flex:1;font-size:13px;overflow:hidden;text-overflow:ellipsis">${f.name}</span>
        <button class="btn" data-mv="-1" style="padding:2px 10px">↑</button>
        <button class="btn" data-mv="1" style="padding:2px 10px">↓</button>
      </div>`);
      row.querySelectorAll("[data-mv]").forEach((b) => (b.onclick = () => {
        const j = i + parseInt(b.dataset.mv);
        if (j < 0 || j >= files.length) return;
        [files[i], files[j]] = [files[j], files[i]];
        renderList();
      }));
      listEl.append(row);
    });
    submitBtn.disabled = !files.length || files.length > 36;
  }
  form.querySelector("#files").onchange = (e) => { files = [...e.target.files]; renderList(); };

  page.querySelector("#back").onclick = () => go("/shelf");
  submitBtn.onclick = async () => {
    const fd = new FormData();
    for (const f of files) fd.append("files", f);
    fd.append("order", JSON.stringify(files.map((f) => f.name)));
    for (const input of form.querySelectorAll("input[name]")) {
      if (input.value.trim()) fd.append(input.name, input.value.trim());
    }
    try {
      const roll = await api.importRoll(fd);
      go(`/strip?roll=${roll.id}`);
    } catch (e) { alert(e.message); }
  };
}
