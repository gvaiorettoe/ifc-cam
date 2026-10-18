import { api, fileURL } from "../api.js";
import { el, go } from "../main.js";
import { t, applyLanguage } from "../i18n.js";

export async function renderAlbum(root) {
  const page = el(`<div class="page">
    <div class="glass" style="margin:12px;padding:10px;display:flex;gap:8px;align-items:center">
      <button class="btn" data-tab="photos" data-i18n="photos" style="padding:6px 14px;font-size:13px">照片</button>
      <button class="btn" data-tab="trips" data-i18n="trips" style="padding:6px 14px;font-size:13px">旅行</button>
      <button class="btn" data-tab="map" data-i18n="map" style="padding:6px 14px;font-size:13px">地图</button>
      <span style="flex:1"></span>
      <button class="btn" id="back" data-i18n="back">返回</button>
    </div>
    <div id="body" style="flex:1;overflow-y:auto;padding:0 14px 14px"></div>
  </div>`);
  root.append(page);
  const body = page.querySelector("#body");
  page.querySelector("#back").onclick = () => go("/");
  // 概念稿 11：页签胶囊，选中深色实心
  const tabs = [...page.querySelectorAll("[data-tab]")];
  const paintTabs = (name) => tabs.forEach((b) => {
    const on = b.dataset.tab === name;
    b.style.background = on ? "var(--ink)" : "";
    b.style.color = on ? "var(--bg)" : "";
    b.style.borderColor = on ? "var(--ink)" : "";
  });
  tabs.forEach((b) => (b.onclick = () => {
    body.innerHTML = ""; paintTabs(b.dataset.tab); tab[b.dataset.tab]();
  }));
  paintTabs("photos");

  // —— 照片详情（换滤镜 / 实况 / 下载 / 归入旅行）——
  async function detail(id) {
    const p = await api.photo(id);
    const src = fileURL(p.rendered_url || p.url);
    const { trips } = await api.trips();
    const d = el(`<div style="position:fixed;inset:0;background:rgba(0,0,0,.92);z-index:40;
      overflow-y:auto;display:flex;flex-direction:column;align-items:center;gap:12px;padding:18px">
      <img src="${src}" style="max-width:100%;max-height:60%;object-fit:contain">
      ${p.live_video_path ? `<video src="${fileURL(p.live_video_path)}" autoplay loop muted playsinline
        style="max-width:60%;border-radius:8px"></video>` : ""}
      ${p.note ? `<p style="color:#e8e2d4">${p.note}</p>` : ""}
      <div style="display:flex;gap:8px;flex-wrap:wrap;justify-content:center">
        <select id="film" class="btn"><option value="">${t("noFilter")}</option></select>
        <select id="trip" class="btn"><option value="">${t("assignTrip")}</option></select>
        <a class="btn primary" href="${src}" download>${t("download")}</a>
        <button class="btn" id="del">${t("deletePhoto")}</button>
        <button class="btn" id="x">${t("close")}</button>
      </div></div>`);
    const sel = d.querySelector("#film");
    const films = await api.films();   // GET /api/films 返回裸列表
    for (const f of films) {
      const o = el(`<option value="${f.id}">${f.name}</option>`);   // 胶卷名不翻译
      if (f.id === p.film_id) o.selected = true;
      sel.append(o);
    }
    sel.onchange = async () => {   // 非破坏性换滤镜（决策 #8）
      try {
        const np = await api.regrade(p.id, sel.value || null);
        d.querySelector("img").src = fileURL(np.rendered_url || np.url) + "?t=" + Date.now();
      } catch (e) { alert(e.message); }
    };
    const tsel = d.querySelector("#trip");
    for (const tr of trips) tsel.append(el(`<option value="${tr.id}">${tr.name}</option>`));
    tsel.onchange = async () => { if (tsel.value) await api.assign(tsel.value, [p.id]); };
    d.querySelector("#x").onclick = () => d.remove();
    // 删除确认（决策 #24）：Web 阶段无系统相册，勾选禁用并注明 iOS 生效
    d.querySelector("#del").onclick = () => {
      const m = el(`<div style="position:fixed;inset:0;background:rgba(0,0,0,.55);z-index:50;
        display:flex;align-items:center;justify-content:center">
        <div class="glass" style="padding:22px;max-width:320px;display:flex;flex-direction:column;gap:14px">
          <strong>${t("deletePhoto")}</strong>
          <p style="font-size:14px;line-height:1.7">${t("deleteConfirm")}</p>
          <label class="tag" style="display:flex;gap:8px;align-items:center;opacity:.6">
            <input type="checkbox" disabled>
            ${t("deleteAlsoSystem")}（${t("iosPhase")}）
          </label>
          <div style="display:flex;gap:10px;justify-content:flex-end">
            <button class="btn" id="c">${t("cancel")}</button>
            <button class="btn primary" id="ok">${t("delete")}</button>
          </div></div></div>`);
      document.body.append(m);
      m.querySelector("#c").onclick = () => m.remove();
      m.querySelector("#ok").onclick = async () => {
        await api.deletePhoto(p.id);
        m.remove();
        d.remove();
        body.innerHTML = "";
        tab.photos();
      };
    };
    document.body.append(d);
  }

  const tab = {
    async photos() {
      const { days } = await api.photos({ group_by: "day" });
      for (const d of days) {
        body.append(el(`<p style="margin:14px 0 8px"><strong>${d.date}</strong>
          <span class="tag" style="margin-left:8px">${d.locations.join(" · ")}</span></p>`));
        const grid = el(`<div style="display:grid;grid-template-columns:repeat(3,1fr);gap:3px"></div>`);
        for (const p of d.photos) {
          const img = el(`<img src="${fileURL(p.thumb_url || p.rendered_url || p.url)}" loading="lazy" alt=""
            style="width:100%;aspect-ratio:1;object-fit:cover;border-radius:6px;cursor:pointer">`);
          img.onclick = () => detail(p.id);
          grid.append(img);
        }
        body.append(grid);
      }
      if (!days.length) body.append(el(`<p class="tag" style="margin-top:40px;text-align:center">${t("noPhotos")}</p>`));
    },

    async trips() {
      const [{ suggestions }, { trips }] = await Promise.all([api.suggest(), api.trips()]);
      for (const s of suggestions) {
        const card = el(`<div style="padding:12px;margin:10px 0;display:flex;justify-content:space-between;
          align-items:center;border-radius:12px;color:#6a5f47;
          background:linear-gradient(120deg,#e8ddc2,#dfd2b0)">
          <span>${t("suggestTrip").replace("{loc}", s.location_name).replace("{n}", s.photo_count).replace("{name}", s.name)}</span>
          <button class="btn primary">${t("create")}</button></div>`);
        card.querySelector("button").onclick = async () => {
          await api.createTrip({ name: s.name, start_date: s.start_date, end_date: s.end_date });
          body.innerHTML = ""; tab.trips();
        };
        body.append(card);
      }
      body.append(el(`<div style="display:flex;gap:8px;margin:10px 0">
        <input id="tn" placeholder="${t("newTrip")}" class="btn" style="border-radius:8px;flex:1">
        <button class="btn" id="tc">${t("create")}</button></div>`));
      body.querySelector("#tc").onclick = async () => {
        const name = body.querySelector("#tn").value.trim();
        if (name) { await api.createTrip({ name }); body.innerHTML = ""; tab.trips(); }
      };
      for (const tr of trips) {
        const row = el(`<div class="glass" style="padding:12px;margin:8px 0;cursor:pointer">
          <strong>${tr.name}</strong> <span class="tag">${tr.start_date || ""} ~ ${tr.end_date || ""} · ${t("photosCount").replace("{n}", tr.photo_count)}</span></div>`);
        row.onclick = async () => {
          const full = await api.trip(tr.id);
          body.innerHTML = "";
          body.append(el(`<p style="margin:12px 0"><strong>${full.name}</strong></p>`));
          const grid = el(`<div style="display:grid;grid-template-columns:repeat(3,1fr);gap:3px"></div>`);
          for (const p of full.photos) {
            const cell = el(`<div style="position:relative">
              <img src="${fileURL(p.thumb_url || p.rendered_url || p.url)}" style="width:100%;aspect-ratio:1;object-fit:cover;border-radius:6px">
              <button style="position:absolute;top:4px;right:4px" class="btn">${t("remove")}</button></div>`);
            cell.querySelector("button").onclick = async () => {
              await api.assign(tr.id, [p.id], true); body.innerHTML = ""; tab.trips();
            };
            grid.append(cell);
          }
          body.append(grid);
        };
        body.append(row);
      }
    },

    async map() {
      body.append(el(`<div id="map" style="height:100%;border-radius:12px"></div>`));
      if (!document.getElementById("leaflet-css")) {
        document.head.append(el(`<link id="leaflet-css" rel="stylesheet"
          href="https://unpkg.com/leaflet@1.9.4/dist/leaflet.css">`));
        await new Promise((res) => {
          const s = document.createElement("script");
          s.src = "https://unpkg.com/leaflet@1.9.4/dist/leaflet.js";
          s.onload = res; document.head.append(s);
        });
      }
      const map = L.map("map").setView([30.5, 114.3], 4);
      L.tileLayer("https://tile.openstreetmap.org/{z}/{x}/{y}.png", { attribution: "© OSM" }).addTo(map);
      const { points } = await api.geo();
      for (const p of points) {
        L.marker([p.lat, p.lng]).addTo(map)
          .bindPopup(`<img src="${fileURL(p.url)}" style="width:140px"><br>${p.location_name || ""}`);
      }
      if (points.length) map.setView([points[0].lat, points[0].lng], 10);
    },
  };
  tab.photos();
  applyLanguage(page);
}
