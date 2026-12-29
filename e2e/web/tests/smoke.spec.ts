import { expect, test } from '@playwright/test';

import { bootFlutterWeb, closeToast, createTodo, goToTab, openApp, openComposer } from './helpers';

const TASK = 'Web E2E task';

test('boots on Today and navigates the four primary tabs', async ({ page }) => {
  await openApp(page);

  await expect(page.getByRole('group', { name: /Nothing on today’s timeline/ })).toBeVisible();
  await expect(page.getByRole('button', { name: /0 unscheduled to-dos waiting/ })).toBeVisible();
  await openComposer(page);
  await expect(page.locator('input[placeholder="What needs doing?"]')).toBeVisible();
  await page.getByRole('button', { name: 'Cancel' }).click();

  await goToTab(page, 'Calendar');
  await expect(page.getByRole('group', { name: 'Today', exact: true })).toBeVisible();
  await expect(page.getByRole('button', { name: 'Month', exact: true })).toBeVisible();
  await expect(page.getByRole('button', { name: 'Week', exact: true })).toBeVisible();
  // Mobile Calendar has no separate "New event" button: creating an event
  // lives in the bottom composer bar (the floating + was retired).
  await expect(
    page.getByRole('button', { name: /Continue draft|Jot something down/ }),
  ).toBeVisible();

  await goToTab(page, 'To-dos');
  await expect(page.getByRole('group', { name: 'To-dos', exact: true })).toBeVisible();
  await expect(page.getByRole('button', { name: 'Select', exact: true })).toBeVisible();
  await expect(page.getByRole('button', { name: 'Unscheduled', exact: true })).toBeVisible();

  await goToTab(page, 'Me');
  await expect(page.getByRole('group', { name: 'Me', exact: true })).toBeVisible();
  await expect(page.getByRole('button', { name: /Appearance/ })).toBeVisible();
});

test('creates a to-do and keeps it after a full page reload', async ({ page }) => {
  await openApp(page);
  await createTodo(page, TASK);

  await expect(page.getByRole('button', { name: /1 unscheduled to-dos waiting/ })).toBeVisible();

  await page.reload({ waitUntil: 'load' });
  await bootFlutterWeb(page);

  await expect(page.getByRole('button', { name: /1 unscheduled to-dos waiting/ })).toBeVisible();
});

test('completes a to-do and undoes it from the toast', async ({ page }) => {
  await openApp(page);
  await createTodo(page, TASK);
  await closeToast(page, TASK);
  await goToTab(page, 'To-dos');

  const complete = page.getByRole('checkbox', { name: `Complete ${TASK}`, exact: true });
  await expect(complete).toBeVisible();
  await complete.click();

  await expect(page.getByRole('checkbox', { name: `Mark ${TASK} incomplete`, exact: true })).toBeVisible();
  await expect(page.getByRole('group', { name: `Completed “${TASK}”` })).toBeVisible();

  await page.getByRole('button', { name: 'Undo', exact: true }).click();
  await expect(complete).toBeVisible();
  await expect(page.getByRole('checkbox', { name: `Mark ${TASK} incomplete`, exact: true })).toHaveCount(0);
});

test('search finds the saved to-do', async ({ page }) => {
  await openApp(page);
  await createTodo(page, TASK);
  await closeToast(page, TASK);

  await page.getByRole('button', { name: 'Search', exact: true }).click();
  const searchInput = page
    .locator('input[data-semantics-role="text-field"], textarea[data-semantics-role="text-field"]')
    .first();
  await expect(searchInput).toBeVisible();
  await searchInput.click();
  await page.keyboard.type('Web E2E');

  const result = page.getByRole('button', { name: /Web E2E task/ });
  await expect(result).toBeVisible();
  await expect(result).toContainText('Personal');
  await expect(result).toContainText('To-do');
});

test('appearance choices persist through the preferences store', async ({ page }) => {
  await openApp(page);
  await goToTab(page, 'Me');
  await page.getByRole('button', { name: /Appearance/ }).click();

  await page.getByRole('button', { name: 'Mist', exact: true }).click();
  await page.getByRole('button', { name: 'Dark', exact: true }).click();

  const readPrefs = () =>
    page.evaluate(() => ({
      style: localStorage.getItem('flutter.theme_style'),
      accent: localStorage.getItem('flutter.theme_color'),
      mode: localStorage.getItem('flutter.theme_mode'),
    }));
  await expect
    .poll(readPrefs)
    .toEqual({ style: '"mist"', accent: '"blue"', mode: '"dark"' });

  await page.reload({ waitUntil: 'load' });
  await bootFlutterWeb(page);
  await goToTab(page, 'Me');

  await expect(page.getByRole('button', { name: /Appearance/ })).toContainText('Mist · Blue');
  expect(await readPrefs()).toEqual({ style: '"mist"', accent: '"blue"', mode: '"dark"' });
});
