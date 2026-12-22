import { expect, type Page } from '@playwright/test';

/**
 * Flutter Web renders to a canvas and only exposes DOM semantics after the
 * accessibility placeholder is activated. Tests interact through those
 * semantics nodes, which mirror what a screen reader sees.
 */
export async function bootFlutterWeb(page: Page): Promise<void> {
  const placeholder = page.locator('flt-semantics-placeholder');
  await placeholder.waitFor({ state: 'attached', timeout: 60_000 });
  await placeholder.evaluate((element) => (element as HTMLElement).click());
  await expect(page.getByRole('button', { name: /Jot something down/ })).toBeVisible({
    timeout: 30_000,
  });
}

export async function openApp(page: Page): Promise<void> {
  await page.goto('/', { waitUntil: 'load' });
  await bootFlutterWeb(page);
}

export async function openComposer(page: Page): Promise<void> {
  await page.getByRole('button', { name: /Jot something down/ }).click();
  await expect(page.getByRole('button', { name: 'Create to-do' })).toBeVisible();
  const input = page
    .locator('input[data-semantics-role="text-field"], textarea[data-semantics-role="text-field"]')
    .first();
  await input.click();
}

export async function createTodo(page: Page, title: string): Promise<void> {
  await openComposer(page);
  await page.keyboard.type(title);
  await page.getByRole('button', { name: 'Create to-do' }).click();
  await expect(page.getByRole('group', { name: `Added: ${title}` })).toBeVisible();
}

export async function closeToast(page: Page, title: string): Promise<void> {
  const toast = page.getByRole('group', { name: new RegExp(`(Added|Completed).*${title}`) });
  if (await toast.count()) {
    await toast.getByRole('button', { name: 'Close' }).click();
  }
}

export async function goToTab(page: Page, name: 'Today' | 'To-dos' | 'Calendar' | 'Me'): Promise<void> {
  await page.getByRole('button', { name, exact: true }).last().click();
}
