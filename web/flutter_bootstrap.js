{{flutter_js}}
{{flutter_build_config}}

// Boot Flutter without Flutter's deprecated serviceWorkerSettings loader.
// Passing serviceWorkerUrl into _flutter.loader.load() triggers a deprecation
// warning and blocks for 4s waiting for activation when a new SW intentionally
// waits for existing tabs to close (skipWaiting: false).
_flutter.loader.load();

if ('serviceWorker' in navigator) {
  const registerServiceWorker = () => {
    const swUrl = new URL('sw.js', document.baseURI).toString();
    navigator.serviceWorker.register(swUrl).catch((error) => {
      console.warn('DaySpark service worker registration failed:', error);
    });
  };
  if (document.readyState === 'complete') {
    registerServiceWorker();
  } else {
    window.addEventListener('load', registerServiceWorker, { once: true });
  }
}
