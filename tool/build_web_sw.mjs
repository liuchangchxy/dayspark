// Generates build/web/sw.js and build/web/sw-manifest.json using Workbox.
// Precaches static app shell, JS/WASM, CanvasKit, Drift SQLite WASM, and assets
// with content-hash revisions so offline reload works reliably without caching
// API/auth/sync/attachment traffic or disrupting open tabs during updates.
import { createHash } from 'node:crypto';
import { existsSync, statSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { join, resolve } from 'node:path';

const require = createRequire(import.meta.url);
const { generateSW, getManifest } = require('./web_sw/node_modules/workbox-build');

const CACHE_ID = 'dayspark-web';
const MAX_FILE_SIZE_BYTES = 32 * 1024 * 1024; // 32 MiB (covers main.dart.js and canvaskit.wasm)

function parseArg(name, fallback) {
  const index = process.argv.indexOf(name);
  return index !== -1 && index + 1 < process.argv.length ? process.argv[index + 1] : fallback;
}

const webDir = resolve(parseArg('--dir', resolve(import.meta.dirname, '../build/web')));
const swDest = join(webDir, 'sw.js');
const manifestDest = join(webDir, 'sw-manifest.json');

if (!existsSync(join(webDir, 'index.html'))) {
  console.error(`FAIL: index.html not found in ${webDir}; run flutter build web first.`);
  process.exit(1);
}

const hasWasmEntry = existsSync(join(webDir, 'main.dart.wasm'));
const globIgnores = [
  'sw.js',
  'sw.js.map',
  'sw-manifest.json',
  'workbox-*.js',
  'workbox-*.js.map',
  'flutter_service_worker.js',
  '.last_build_id',
  '**/*.map',
  '**/*.symbols',
  // Skip Skwasm/Wimp renderer binaries when the bundle is dart2js + CanvasKit.
  ...(hasWasmEntry
    ? []
    : [
        'canvaskit/skwasm.js',
        'canvaskit/skwasm.wasm',
        'canvaskit/skwasm_heavy.js',
        'canvaskit/skwasm_heavy.wasm',
        'canvaskit/wimp.js',
        'canvaskit/wimp.wasm',
      ]),
];

// Exclude backend/user-data paths if the static bundle shares an origin with the server.
const navigateFallbackDenylist = [
  /^\/api(\/|$)/,
  /^\/sync(\/|$)/,
  /^\/auth(\/|$)/,
  /^\/oauth(\/|$)/,
  /^\/mcp(\/|$)/,
  /^\/attachments(\/|$)/,
  /^\/health(\/|$)/,
  /^\/\.well-known(\/|$)/,
  /^\/devices(\/|$)/,
];

const globOptions = {
  globDirectory: webDir,
  globPatterns: [
    '**/*.{html,js,mjs,css,wasm,json,png,jpg,jpeg,svg,ico,ttf,otf,woff,woff2,frag,bin,mp3}',
    'assets/NOTICES',
  ],
  globIgnores,
  maximumFileSizeToCacheInBytes: MAX_FILE_SIZE_BYTES,
};

const manifestResult = await getManifest({
  ...globOptions,
  globIgnores: [...globIgnores],
});

const result = await generateSW({
  ...globOptions,
  globIgnores: [...globIgnores],
  swDest,
  cacheId: CACHE_ID,
  inlineWorkboxRuntime: true,
  // Safe update lifecycle: finish precaching completely, then wait for existing
  // tabs to close before activating. Do not force skipWaiting/clientsClaim.
  skipWaiting: false,
  clientsClaim: false,
  cleanupOutdatedCaches: true,
  // Offline navigation fallback to precached app shell.
  navigateFallback: 'index.html',
  navigateFallbackDenylist,
  // No runtimeCaching: only precached static assets are ever stored by the SW.
  // Cross-origin, non-GET, API, auth, sync, and attachment requests are untouched.
  sourcemap: false,
  mode: 'production',
});

for (const warning of [...manifestResult.warnings, ...result.warnings]) {
  console.warn(`WARN: ${warning}`);
}

const entries = manifestResult.manifestEntries
  .map((entry) => {
    const rel = entry.url.replaceAll('\\', '/');
    const filePath = join(webDir, rel);
    return {
      url: rel,
      revision: entry.revision ?? null,
      size: statSync(filePath).size,
    };
  })
  .sort((a, b) => a.url.localeCompare(b.url));

const versionHash = createHash('sha256')
  .update(entries.map((e) => `${e.url}:${e.revision}`).join('\n'))
  .digest('hex')
  .slice(0, 16);

const totalBytes = entries.reduce((sum, e) => sum + e.size, 0);
const manifest = {
  cacheId: CACHE_ID,
  version: versionHash,
  generator: 'workbox-build',
  maxFileSizeBytes: MAX_FILE_SIZE_BYTES,
  skipWaiting: false,
  clientsClaim: false,
  hasWasmEntry,
  entryCount: entries.length,
  totalBytes,
  excludedPatterns: globIgnores,
  entries,
};

writeFileSync(manifestDest, `${JSON.stringify(manifest, null, 2)}\n`, 'utf8');

console.log(
  `Generated ${swDest} and ${manifestDest}: ` +
    `version=${versionHash}, entries=${result.count}, ` +
    `size=${(result.size / (1024 * 1024)).toFixed(2)} MiB`,
);
