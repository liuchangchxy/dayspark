import { expect, test } from '@playwright/test';
import { mkdirSync } from 'node:fs';
import { join } from 'node:path';

import { bootFlutterWeb, closeToast, createTodo, goToTab, openApp } from './helpers';

const OFFLINE_TASK = 'Offline SW task';
const EVIDENCE_DIR = process.env.OFFLINE_EVIDENCE_DIR?.trim() || '';

async function maybeScreenshot(page: import('@playwright/test').Page, name: string): Promise<void> {
  if (!EVIDENCE_DIR) return;
  mkdirSync(EVIDENCE_DIR, { recursive: true });
  await page.screenshot({ path: join(EVIDENCE_DIR, name), fullPage: false });
}

test('service worker precaches static assets and supports offline reload and writes', async ({
  page,
  context,
  browserName,
}) => {
  // First online visit: boot app and wait for sw.js to finish precaching & activate.
  await openApp(page);
  const swInfo = await page.evaluate(async () => {
    if (!('serviceWorker' in navigator)) {
      return { supported: false, activeScriptURL: null, state: null, cacheNames: [] as string[], cacheCount: 0, sampleUrls: [] as string[] };
    }
    const reg = await navigator.serviceWorker.ready;
    const active = reg.active;
    const cacheNames = await caches.keys();
    let cacheCount = 0;
    const sampleUrls: string[] = [];
    for (const name of cacheNames) {
      const cache = await caches.open(name);
      const keys = await cache.keys();
      cacheCount += keys.length;
      for (const req of keys) {
        sampleUrls.push(new URL(req.url).pathname);
      }
    }
    return {
      supported: true,
      activeScriptURL: active?.scriptURL ?? null,
      state: active?.state ?? null,
      cacheNames,
      cacheCount,
      sampleUrls,
    };
  });

  expect(swInfo.supported).toBe(true);
  expect(swInfo.activeScriptURL).toMatch(/\/sw\.js$/);
  expect(swInfo.state).toBe('activated');
  expect(swInfo.cacheNames.some((n) => n.includes('dayspark-web'))).toBe(true);
  expect(swInfo.cacheCount).toBeGreaterThan(10);

  // Required static assets are precached; backend/API/SW-stub paths are absent.
  const joinedPaths = swInfo.sampleUrls.join('\n');
  expect(joinedPaths).toMatch(/\/index\.html/);
  expect(joinedPaths).toMatch(/\/main\.dart\.js/);
  expect(joinedPaths).toMatch(/\/flutter_bootstrap\.js/);
  expect(joinedPaths).toMatch(/\/drift_worker\.js/);
  expect(joinedPaths).toMatch(/\/sqlite3\.wasm/);
  expect(joinedPaths).toMatch(/\/canvaskit\//);
  expect(joinedPaths).not.toMatch(/\/flutter_service_worker\.js/);
  expect(joinedPaths).not.toMatch(/\/(api|sync|auth|oauth|mcp|attachments)(\/|$)/);
  await maybeScreenshot(page, `${browserName}-1-online-loaded.png`);

  // Go offline and reload directly after first activation (no prior controlled reload needed).
  await context.setOffline(true);
  await page.reload({ waitUntil: 'load' });
  await bootFlutterWeb(page);

  const controllerUrl = await page.evaluate(() => navigator.serviceWorker.controller?.scriptURL ?? null);
  expect(controllerUrl).toMatch(/\/sw\.js$/);
  await maybeScreenshot(page, `${browserName}-2-offline-reloaded.png`);

  // Create a to-do offline and verify it survives another offline reload.
  await createTodo(page, OFFLINE_TASK);
  await closeToast(page, OFFLINE_TASK);
  await expect(page.getByRole('button', { name: /1 unscheduled to-dos waiting/ })).toBeVisible();

  await page.reload({ waitUntil: 'load' });
  await bootFlutterWeb(page);
  await expect(page.getByRole('button', { name: /1 unscheduled to-dos waiting/ })).toBeVisible();

  // Complete the to-do offline and verify completion survives another offline reload.
  await goToTab(page, 'To-dos');
  const completeBtn = page.getByRole('checkbox', { name: `Complete ${OFFLINE_TASK}`, exact: true });
  await expect(completeBtn).toBeVisible();
  await completeBtn.click();
  await expect(page.getByRole('checkbox', { name: `Mark ${OFFLINE_TASK} incomplete`, exact: true })).toBeVisible();
  await maybeScreenshot(page, `${browserName}-3-offline-completed.png`);

  await page.reload({ waitUntil: 'load' });
  await bootFlutterWeb(page);
  await goToTab(page, 'To-dos');
  const doneToggle = page.getByRole('button', { name: /^Done\s+1$/ });
  await expect(doneToggle).toBeVisible();
  const incompleteBtn = page.getByRole('checkbox', { name: `Mark ${OFFLINE_TASK} incomplete`, exact: true });
  if ((await incompleteBtn.count()) === 0) {
    await doneToggle.click();
  }
  await expect(incompleteBtn).toBeVisible();

  // Restore online and verify normal reload preserves the persisted state.
  await context.setOffline(false);
  await page.reload({ waitUntil: 'load' });
  await bootFlutterWeb(page);
  await goToTab(page, 'To-dos');
  await expect(page.getByRole('button', { name: /^Done\s+1$/ })).toBeVisible();
  if ((await incompleteBtn.count()) === 0) {
    await page.getByRole('button', { name: /^Done\s+1$/ }).click();
  }
  await expect(incompleteBtn).toBeVisible();
  await maybeScreenshot(page, `${browserName}-4-online-restored.png`);
});
