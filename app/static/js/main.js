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
};

export function el(html) {
  const t = document.createElement("template");
  t.innerHTML = html.trim();
  return t.content.firstElementChild;
}
export const go = (hash) => { location.hash = hash; };

function route() {
  const hash = location.hash.replace(/^#\/?/, "");
  const [path, qs] = hash.split("?");
  const params = new URLSearchParams(qs || "");
  const app = document.getElementById("app");
  app.innerHTML = "";
  (routes[path] || renderHome)(app, params);
}
window.addEventListener("hashchange", route);
route();
