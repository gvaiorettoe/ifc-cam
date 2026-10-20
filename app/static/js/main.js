import "./theme.js";
import { renderHome } from "./pages/home.js";
import { renderNormal } from "./pages/normal.js";
import { renderNote } from "./pages/note.js";
import { renderFilms } from "./pages/films.js";
import { renderFilm } from "./pages/film.js";
import { renderProgress } from "./pages/progress.js";
import { renderShelf } from "./pages/shelf.js";
import { renderStrip } from "./pages/strip.js";
import { renderAlbum } from "./pages/album.js";
import { renderImport } from "./pages/import.js";
import { renderSettings } from "./pages/settings.js";
import { renderMemories } from "./pages/memories.js";
import { t, localeTag } from "./i18n.js";
import { locationEnabled, prepareCaptureLocation } from "./capture-location.js";

const routes = {
  "": renderHome,
  "shoot/normal": renderNormal,
  "note": renderNote,
  "films": renderFilms,
  "shoot/film": renderFilm,
  "progress": renderProgress,
  "shelf": renderShelf,
  "strip": renderStrip,
  "album": renderAlbum,
  "import": renderImport,
  "settings": renderSettings,
  "memories": renderMemories,
};

export function el(html) {
  const t = document.createElement("template");
  t.innerHTML = html.trim();
  return t.content.firstElementChild;
}
export const go = (hash) => { location.hash = hash; };
let locationPending = false;

function startLocation() {
  locationPending = true;
  document.getElementById("app").innerHTML = `<main class="location-choice"><p role="status">${t("locationWaiting")}</p></main>`;
  prepareCaptureLocation().finally(() => { locationPending = false; route(); });
}

function route() {
  if (locationPending) return;
  document.documentElement.lang = localeTag();
  document.title = t("appName");
  const hash = location.hash.replace(/^#\/?/, "");
  const [path, qs] = hash.split("?");
  const params = new URLSearchParams(qs || "");
  const app = document.getElementById("app");
  app.innerHTML = "";
  // Each navigation owns its mount: a late async response cannot append into the next page.
  const mount = document.createElement("div");
  mount.style.height = "100%";
  app.append(mount);
  (routes[path] || renderHome)(mount, params);
}
window.addEventListener("hashchange", route);
if (locationEnabled()) startLocation();
else route();
