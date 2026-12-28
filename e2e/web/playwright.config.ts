import { defineConfig } from '@playwright/test';

const port = Number(process.env.WEB_E2E_PORT ?? '8089');
const baseURL = `http://127.0.0.1:${port}`;
const browserName = (process.env.PLAYWRIGHT_BROWSER?.trim() || 'chromium') as
  | 'chromium'
  | 'firefox'
  | 'webkit';
// CI installs Playwright Chromium. Local runs on Windows can set
// PLAYWRIGHT_CHANNEL=msedge to reuse the installed Edge browser.
const channel =
  browserName === 'chromium' ? process.env.PLAYWRIGHT_CHANNEL?.trim() || undefined : undefined;

export default defineConfig({
  testDir: './tests',
  timeout: 120_000,
  expect: { timeout: 20_000 },
  fullyParallel: false,
  workers: 1,
  retries: process.env.CI ? 1 : 0,
  reporter: process.env.CI ? [['line'], ['html', { open: 'never' }]] : 'list',
  outputDir: './test-results',
  use: {
    baseURL,
    locale: 'en-US',
    timezoneId: 'UTC',
    viewport: { width: 430, height: 932 },
    trace: 'retain-on-failure',
    screenshot: 'only-on-failure',
    video: 'off',
    ...(channel ? { channel } : {}),
  },
  projects: [{ name: browserName, use: { browserName } }],
  webServer: {
    command: `node serve.mjs --root ../../build/web --port ${port}`,
    url: baseURL,
    reuseExistingServer: !process.env.CI,
    timeout: 30_000,
  },
});
