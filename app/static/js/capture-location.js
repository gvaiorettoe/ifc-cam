const KEY = "camera.captureLocation";
let positionPromise = null;
let placePromise = null;

// Location is offered through the browser permission prompt on first entry.
// The app setting only records an explicit opt-out; browser permission stays authoritative.
export function locationEnabled() { return localStorage.getItem(KEY) !== "off"; }

export function setCaptureLocationEnabled(enabled) {
  localStorage.setItem(KEY, enabled ? "on" : "off");
  positionPromise = null;
  placePromise = null;
}

export async function locationPermissionState() {
  if (!navigator.geolocation) return "unavailable";
  try {
    return (await navigator.permissions?.query({ name: "geolocation" }))?.state || "unknown";
  } catch { return "unknown"; }
}

function currentPosition() {
  return new Promise((resolve, reject) => {
    navigator.geolocation.getCurrentPosition(resolve, reject,
      { enableHighAccuracy: false, maximumAge: 0, timeout: 5000 });
  });
}

// Called once at app entry (or when the user explicitly enables location in Settings).
// A denied or timed-out request stays resolved for this app session: shooting never retries it.
export function prepareCaptureLocation() {
  if (!locationEnabled() || !navigator.geolocation) return Promise.resolve(null);
  if (!positionPromise) {
    positionPromise = (async () => {
      // A denial is a system/browser choice. Do not issue another automatic request on reload.
      if (await locationPermissionState() === "denied") return null;
      return currentPosition();
    })()
      .then((position) => position
        ? { lat: position.coords.latitude, lng: position.coords.longitude }
        : null)
      .catch(() => null);
  }
  return positionPromise;
}

export async function captureLocation() {
  if (!locationEnabled() || !positionPromise) return null;
  if (placePromise) return placePromise;
  placePromise = positionPromise.then(async (position) => {
    if (!position) return null;
    const { lat, lng } = position;
    // Only the just-read device location is sent to the client-side city lookup.
    // Never fall back to IP-based location if the user denies device permission.
    let location_name = null;
    try {
      const url = new URL("https://api.bigdatacloud.net/data/reverse-geocode-client");
      url.searchParams.set("latitude", String(lat));
      url.searchParams.set("longitude", String(lng));
      url.searchParams.set("localityLanguage", navigator.language || "zh");
      const response = await fetch(url, { signal: AbortSignal.timeout(4000) });
      if (response.ok) {
        const place = await response.json();
        location_name = [place.locality || place.city, place.principalSubdivision]
          .filter(Boolean).filter((name, index, array) => array.indexOf(name) === index)
          .join(" · ").slice(0, 120) || null;
      }
    } catch { /* GPS coordinates are still useful without an online place name. */ }
    return { lat, lng, location_name };
  });
  return placePromise;
}

export function appendCaptureLocation(form, location) {
  if (!location) return;
  form.append("lat", String(location.lat));
  form.append("lng", String(location.lng));
  if (location.location_name) form.append("location_name", location.location_name);
}
