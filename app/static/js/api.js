async function req(method, url, body) {
  const opt = { method };
  if (body !== undefined) {
    opt.headers = { "Content-Type": "application/json" };
    opt.body = JSON.stringify(body);
  }
  const r = await fetch(url, opt);
  if (!r.ok) {
    const e = await r.json().catch(() => ({}));
    throw new Error(typeof e.detail === "string" ? e.detail : `HTTP ${r.status}`);
  }
  return r.json();
}
async function postForm(url, form) {
  const r = await fetch(url, { method: "POST", body: form });
  if (!r.ok) {
    const e = await r.json().catch(() => ({}));
    throw new Error(typeof e.detail === "string" ? e.detail : `HTTP ${r.status}`);
  }
  return r.json();
}
export async function previewBlob(blob, filmId) {
  const f = new FormData();
  f.append("file", blob, "frame.png");
  f.append("film_id", filmId);
  const r = await fetch("/api/preview", { method: "POST", body: f });
  return r.ok ? URL.createObjectURL(await r.blob()) : null;
}
// 媒体按子目录受限挂载在 /media/<sub>/（计划 A 技术修正 #7；数据库永不可达）
export const fileURL = (rel) => rel ? `/media/${rel}` : null;
export const api = {
  films: () => req("GET", "/api/films"),
  photo: (id) => req("GET", `/api/photos/${id}`),
  recordPhotoView: (id) => req("POST", `/api/photos/${id}/view`),
  addPhotoMemory: (id, body) => req("POST", `/api/photos/${id}/memories`, body),
  pairHalfPhotos: (photo_ids) => req("POST", "/api/half-pairs", { photo_ids }),
  photos: (q = {}) => req("GET", "/api/photos?" + new URLSearchParams(q)),
  geo: () => req("GET", "/api/photos/geo"),
  uploadPhoto: (form) => postForm("/api/photos", form),
  regrade: (id, film_id) => req("POST", `/api/photos/${id}/film`, { film_id }),
  photoNote: (id, note) => req("PATCH", `/api/photos/${id}/note`, { note }),
  photoMetadata: (id, body) => req("PATCH", `/api/photos/${id}/metadata`, body),
  favorites: (photo_ids, favorite) => req("PATCH", "/api/photos/favorites", { photo_ids, favorite }),
  deletePhoto: (id) => req("DELETE", `/api/photos/${id}`),
  rolls: () => req("GET", "/api/rolls"),
  roll: (id) => req("GET", `/api/rolls/${id}`),
  createRoll: (film_id, half_mode, name, trial = false) =>
    req("POST", "/api/rolls", { film_id, half_mode, name, trial }),
  rewindRoll: (id) => req("POST", `/api/rolls/${id}/rewind`),
  reloadRoll: (id) => req("POST", `/api/rolls/${id}/reload`),
  shoot: (id, form) => postForm(`/api/rolls/${id}/shoot`, form),
  advance: (id) => req("POST", `/api/rolls/${id}/advance`),
  setMode: (id, half_mode) => req("PATCH", `/api/rolls/${id}/mode`, { half_mode }),
  rollPreview: (id) => req("GET", `/api/rolls/${id}/preview`),
  frameNote: (fid, body) => req("PATCH", `/api/frames/${fid}/note`, body),
  develop: (id) => req("POST", `/api/rolls/${id}/develop`),
  task: (tid) => req("GET", `/api/tasks/${tid}`),
  importRoll: (form) => postForm("/api/rolls/import", form),
  customFilm: (form) => postForm("/api/films/custom", form),
  trips: () => req("GET", "/api/trips"),
  settings: () => req("GET", "/api/settings"),
  updateSettings: (b) => req("PUT", "/api/settings", b),
  createTrip: (b) => req("POST", "/api/trips", b),
  trip: (id) => req("GET", `/api/trips/${id}`),
  assign: (id, photo_ids, remove = false) =>
    req("POST", `/api/trips/${id}/assign`, { photo_ids, remove }),
  suggest: () => req("GET", "/api/trips/suggest"),
  albums: () => req("GET", "/api/albums"),
  album: (id) => req("GET", `/api/albums/${id}`),
  createAlbum: (name) => req("POST", "/api/albums", { name }),
  renameAlbum: (id, name) => req("PATCH", `/api/albums/${id}`, { name }),
  addAlbumPhotos: (id, photo_ids) => req("POST", `/api/albums/${id}/photos`, { photo_ids }),
  removeAlbumPhoto: (id, photoId) => req("DELETE", `/api/albums/${id}/photos/${photoId}`),
  memories: () => req("GET", "/api/memories"),
  memory: (id) => req("GET", `/api/memories/${encodeURIComponent(id)}`),
  memoryStickers: (id, stickers) => req("PUT", `/api/memories/${encodeURIComponent(id)}/stickers`, { stickers }),
};
