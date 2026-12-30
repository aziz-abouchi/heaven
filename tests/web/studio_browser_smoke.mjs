import assert from 'node:assert/strict';
import { chromium } from 'playwright';

const base = process.env.HEAVEN_STUDIO_BASE_URL ?? 'http://127.0.0.1:18765';
const browser = await chromium.launch({ headless: true });
const page = await browser.newPage({ viewport: { width: 1440, height: 900 } });
const pageErrors = [];
page.on('pageerror', error => pageErrors.push(error.message));

try {
  const landing = await page.goto(base + '/hab', { waitUntil: 'domcontentloaded' });
  assert.equal(landing?.status(), 200, 'Hab landing page must load');
  assert.match(await page.locator('h1').innerText(), /HEAVEN VISION/);

  await page.locator('a[href="/hab/ide"]').click();
  await page.waitForURL('**/hab/ide');
  assert.equal(await page.title(), 'Heaven Studio');
  assert.match(await page.locator('strong').innerText(), /HEAVEN STUDIO/);
  assert.equal(await page.locator('iframe').count(), 0, 'Native Studio route must not regress to the legacy iframe shell');

  const editor = page.locator('#source');
  await editor.fill('fn main = 42');
  assert.equal(await page.locator('#count').innerText(), '12');
  assert.equal(await editor.inputValue(), 'fn main = 42');
  await editor.press('Tab');
  assert.equal(await editor.inputValue(), 'fn main = 42  ');
  assert.equal(await page.locator('#count').innerText(), '14');

  await page.setViewportSize({ width: 390, height: 844 });
  assert.equal(await page.title(), 'Heaven Studio');
  assert.equal(await page.locator('#source').isVisible(), true);

  for (const action of ['Open', 'Save', 'Build', 'Test', 'Run', 'Proof']) {
    const button = page.getByRole('button', { name: action });
    assert.equal(await button.isDisabled(), true, action + ' must not claim an unavailable backend');
  }

  await page.locator('a[href="/hab/docs"]').click();
  await page.waitForURL('**/hab/docs');
  assert.match(await page.locator('h1').innerText(), /HEAVEN DOCS/);

  assert.deepEqual(pageErrors, [], 'Browser page must not raise uncaught JavaScript errors');
  process.stdout.write('Studio headless browser smoke: OK\n');
} finally {
  await browser.close();
}
