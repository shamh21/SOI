const CACHE_NAME = "codex-iphone-pwa-v71";
const APP_SHELL = [
  "/",
  "/static/app.css",
  "/static/app.js",
  "/manifest.webmanifest",
  "/static/icons/apple-touch-icon.png",
  "/static/icons/icon-192.png",
  "/static/icons/icon-512.png",
  "/static/splash/apple-splash-750x1334.png",
  "/static/splash/apple-splash-1334x750.png",
  "/static/splash/apple-splash-828x1792.png",
  "/static/splash/apple-splash-1792x828.png",
  "/static/splash/apple-splash-1080x2340.png",
  "/static/splash/apple-splash-2340x1080.png",
  "/static/splash/apple-splash-1125x2436.png",
  "/static/splash/apple-splash-2436x1125.png",
  "/static/splash/apple-splash-1170x2532.png",
  "/static/splash/apple-splash-2532x1170.png",
  "/static/splash/apple-splash-1179x2556.png",
  "/static/splash/apple-splash-2556x1179.png",
  "/static/splash/apple-splash-1242x2688.png",
  "/static/splash/apple-splash-2688x1242.png",
  "/static/splash/apple-splash-1284x2778.png",
  "/static/splash/apple-splash-2778x1284.png",
  "/static/splash/apple-splash-1290x2796.png",
  "/static/splash/apple-splash-2796x1290.png"
];
const APP_SHELL_QUERY_KEYS = new Set(["source", "view", "share", "count"]);

function isAppShellNavigation(url) {
  if (url.pathname !== "/") {
    return false;
  }
  return [...url.searchParams.keys()].every((key) => APP_SHELL_QUERY_KEYS.has(key));
}

function cacheAppShell(response) {
  if (!response || !response.ok) {
    return response;
  }
  const copy = response.clone();
  caches.open(CACHE_NAME).then((cache) => cache.put("/", copy));
  return response;
}

function offlineShellResponse() {
  return new Response(
    '<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover"><meta name="theme-color" content="#070809"><title>Codex</title><style>html,body{height:100%;margin:0;background:#070809;color:#f7f2e8;font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif}body{display:grid;place-items:center}main{text-align:center;padding:24px}img{width:72px;height:72px;border-radius:18px}h1{font-size:22px;line-height:1.2;margin:18px 0 6px}p{margin:0;color:#b8b0a3;font-size:15px}</style></head><body><main><img src="/static/icons/apple-touch-icon.png" alt=""><h1>Codex</h1><p>Offline</p></main></body></html>',
    {
      status: 200,
      headers: {
        "Content-Type": "text/html; charset=utf-8",
        "Cache-Control": "no-store"
      }
    }
  );
}

function appShellFallback() {
  return caches.match("/").then((cached) => cached || offlineShellResponse());
}

self.addEventListener("install", (event) => {
  event.waitUntil(
    caches.open(CACHE_NAME).then((cache) => cache.addAll(APP_SHELL))
  );
  self.skipWaiting();
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches.keys().then((names) =>
      Promise.all(names.map((name) => (name === CACHE_NAME ? undefined : caches.delete(name))))
    )
  );
  self.clients.claim();
});

self.addEventListener("fetch", (event) => {
  const request = event.request;
  if (request.method !== "GET") {
    return;
  }

  const url = new URL(request.url);
  if (url.origin !== self.location.origin) {
    return;
  }

  if (url.pathname.startsWith("/api/")) {
    return;
  }

  if (request.mode === "navigate") {
    if (!isAppShellNavigation(url)) {
      event.respondWith(fetch(request));
      return;
    }

    event.respondWith(
      fetch(request)
        .then((response) => cacheAppShell(response))
        .catch(() => appShellFallback())
    );
    return;
  }

  event.respondWith(
    caches.match(request).then((cached) => {
      if (cached) {
        return cached;
      }
      return fetch(request).then((response) => {
        if (response && response.ok) {
          const copy = response.clone();
          caches.open(CACHE_NAME).then((cache) => cache.put(request, copy));
        }
        return response;
      });
    })
  );
});
