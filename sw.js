const CACHE = "booking-v4";
const FILES = ["./", "style.css", "app.js", "config.js", "icon.svg", "icon-192.png", "icon-512.png", "apple-touch-icon.png", "locales/ar.json", "locales/fr.json", "locales/en.json"];
self.addEventListener("install", e => e.waitUntil(caches.open(CACHE).then(c => c.addAll(FILES))));
self.addEventListener("activate", e => e.waitUntil(
  caches.keys().then(keys => Promise.all(keys.filter(k => k !== CACHE).map(k => caches.delete(k))))
));
self.addEventListener("fetch", e => {
  const url = new URL(e.request.url);
  // Only handle this site's own files; Supabase and CDN requests go straight to the network.
  if (e.request.method !== "GET" || url.origin !== self.location.origin) return;
  e.respondWith(fetch(e.request).catch(() => caches.match(e.request)));
});
