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

  const initialEditorBox = await page.locator('.editor-shell').boundingBox();
  assert.ok(initialEditorBox && initialEditorBox.height >= 400, 'editor must start at a usable height without manual resizing');
  assert.equal(await page.locator('.editor-shell').evaluate(el => getComputedStyle(el).resize), 'vertical', 'editor shell must retain its resize handle');
  const highlightStyle = await page.locator('#highlight').evaluate(el => getComputedStyle(el).color);
  assert.notEqual(highlightStyle, 'rgba(0, 0, 0, 0)', 'highlight layer must remain visibly rendered');
  const editor = page.locator('#source');
  await editor.fill("let answer = 42\n-- a Heaven comment\nfn main = answer");
  assert.equal(await page.locator('#count').innerText(), String((await editor.inputValue()).length));
  assert.equal(await editor.inputValue(), "let answer = 42\n-- a Heaven comment\nfn main = answer");
  assert.ok(await page.locator('#highlight .tok-keyword').count() >= 2, 'Heaven keywords must be highlighted');
  const keywordColor = await page.locator('#highlight .tok-keyword').first().evaluate(el => getComputedStyle(el).color);
  const plainColor = await page.locator('#highlight').evaluate(el => getComputedStyle(el).color);
  assert.notEqual(keywordColor, plainColor, 'keyword highlighting must be visibly distinct from plain source text');
  assert.equal(await page.locator('#highlight .tok-number').innerText(), '42', 'numeric literals must be highlighted');
  assert.match(await page.locator('#highlight .tok-comment').innerText(), /Heaven comment/, 'comments must be highlighted');
  const editorBox = await page.locator('.editor-shell').boundingBox();
  assert.ok(editorBox && editorBox.height >= 400, 'editor must use the available vertical workspace');
  await editor.fill(Array.from({ length: 60 }, (_, i) => 'let value' + i + ' = ' + i).join('\n'));
  assert.ok(await editor.evaluate(el => el.scrollHeight > el.clientHeight), 'long source must scroll inside the editor');
  await editor.evaluate(el => { el.scrollTop = el.scrollHeight; el.dispatchEvent(new Event('scroll')); });
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  const scrollState = await page.evaluate(() => ({ source: document.querySelector('#source').scrollTop, highlight: document.querySelector('#highlight-scroll').scrollTop, highlightHeight: document.querySelector('#highlight-scroll').scrollHeight, highlightClient: document.querySelector('#highlight-scroll').clientHeight }));
  assert.ok(scrollState.source > 0, 'long source must reach a non-zero scroll position');
  assert.ok(scrollState.highlightHeight > scrollState.highlightClient, 'highlight layer must have matching scrollable content');
  assert.equal(scrollState.highlight, scrollState.source, 'highlight layer must stay scroll-synchronized');
  await editor.fill('fn main = 42');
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
