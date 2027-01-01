import assert from 'node:assert/strict';
import { chromium } from 'playwright';
import { readFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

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
  await page.waitForFunction(() => document.documentElement.dataset.studioReady === 'true', null, { timeout: 10000 }).catch(error => {
    throw new Error('Studio initialization marker missing; page errors: ' + pageErrors.join(' | '), { cause: error });
  });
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
  const editedSource = await editor.inputValue();
  const renderedEditorState = await page.locator('#editor-state').innerText();
  const renderedHighlight = await page.locator('#highlight').innerText();
  assert.equal(
    await page.locator('#count').innerText(),
    String(editedSource.length),
    'character counter must follow editor input; editor length=' + editedSource.length +
      ', state=' + renderedEditorState + ', highlight length=' + renderedHighlight.length +
      ', page errors=' + pageErrors.join(' | ')
  );
  assert.equal(await editor.inputValue(), "let answer = 42\n-- a Heaven comment\nfn main = answer");
  assert.match(await page.locator('#editor-state').innerText(), /Modified locally/, 'manual edits must be marked as modified');
  assert.ok(await page.locator('#highlight .tok-keyword').count() >= 2, 'Heaven keywords must be highlighted');
  const keywordColor = await page.locator('#highlight .tok-keyword').first().evaluate(el => getComputedStyle(el).color);
  const plainColor = await page.locator('#highlight').evaluate(el => getComputedStyle(el).color);
  assert.notEqual(keywordColor, plainColor, 'keyword highlighting must be visibly distinct from plain source text');
  assert.equal(await page.locator('#highlight .tok-number').innerText(), '42', 'numeric literals must be highlighted');
  assert.equal(await page.locator('#cursor').innerText(), 'Ln 3, Col 17', 'cursor position must track the editor selection');
  assert.match(await page.locator('#highlight .tok-comment').innerText(), /Heaven comment/, 'comments must be highlighted');
  const editorBox = await page.locator('.editor-shell').boundingBox();
  assert.ok(editorBox && editorBox.height >= 400, 'editor must use the available vertical workspace');
  await editor.fill(Array.from({ length: 60 }, (_, i) => 'let value' + i + ' = ' + i).join('\n'));
  assert.ok(await editor.evaluate(el => el.scrollHeight > el.clientHeight), 'long source must scroll inside the editor');
  await editor.evaluate(el => { el.scrollTop = el.scrollHeight; el.dispatchEvent(new Event('scroll')); });
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  const scrollState = await page.evaluate(() => ({ source: document.querySelector('#source').scrollTop, highlightTransform: document.querySelector('#highlight').style.transform }));
  assert.ok(scrollState.source > 0, 'long source must reach a non-zero scroll position');
  assert.equal(scrollState.highlightTransform, 'translate(0px, -' + scrollState.source + 'px)', 'highlight layer must stay visually synchronized without an independent scroll container');
  assert.equal(await editor.getAttribute('wrap'), 'off', 'editor must preserve long source lines without wrapping');
  const longLine = 'let horizontal = ' + 'x'.repeat(240);
  await editor.fill(longLine);
  await editor.evaluate(el => { el.scrollLeft = el.scrollWidth; el.dispatchEvent(new Event('scroll')); });
  const horizontalState = await page.evaluate(() => ({ source: document.querySelector('#source').scrollLeft, highlightTransform: document.querySelector('#highlight').style.transform }));
  assert.ok(horizontalState.source > 0, 'long lines must reach a non-zero horizontal scroll position');
  assert.equal(horizontalState.highlightTransform, 'translate(-' + horizontalState.source + 'px, 0px)', 'highlight layer must stay synchronized during horizontal scrolling');

  await editor.fill('fn main = 42');
  await editor.press('Tab');
  assert.equal(await editor.inputValue(), 'fn main = 42  ');
  assert.equal(await page.locator('#count').innerText(), '14');

  const keyboardSave = page.waitForEvent('download');
  await editor.press('Control+s');
  const keyboardDownload = await keyboardSave;
  assert.equal(keyboardDownload.suggestedFilename(), 'scratch.hvn', 'Ctrl+S must export the scratch buffer');
  const keyboardDownloadPath = await keyboardDownload.path();
  assert.ok(keyboardDownloadPath);
  assert.equal(await readFile(keyboardDownloadPath, 'utf8'), 'fn main = 42  ');
  const keyboardOpen = page.waitForEvent('filechooser');
  await editor.press('Control+o');
  const chooser = await keyboardOpen;
  await chooser.setFiles({ name: 'shortcut.hvn', mimeType: 'text/plain', buffer: Buffer.from('fn shortcut = 7', 'utf8') });
  await page.waitForFunction(() => document.querySelector('#source').value === 'fn shortcut = 7', null, { timeout: 5000 });
  assert.equal(await editor.inputValue(), 'fn shortcut = 7', 'Ctrl+O must import through the explicit local file picker');

  await page.setViewportSize({ width: 390, height: 844 });
  assert.equal(await page.title(), 'Heaven Studio');
  assert.equal(await page.locator('#source').isVisible(), true);

  const localSource = 'fn imported = 42\n-- UTF-8: café\n';
  await page.locator('#local-file').setInputFiles({
    name: 'imported.hvn',
    mimeType: 'text/plain',
    buffer: Buffer.from(localSource, 'utf8'),
  });
  assert.equal(await editor.inputValue(), localSource, 'local import must populate only the scratch editor');
  assert.match(await page.locator('#editor-state').innerText(), /Imported locally: imported.hvn/);
  assert.doesNotMatch(await page.locator('#editor-state').innerText(), /Modified locally/, 'a successful import establishes a clean scratch baseline');

  await page.evaluate(() => {
    const original = File.prototype.arrayBuffer;
    const pending = new Map();
    File.prototype.arrayBuffer = function () {
      const name = this.name;
      return new Promise((resolve, reject) => pending.set(name, async () => {
        try { resolve(await original.call(this)); } catch (error) { reject(error); }
      }));
    };
    window.__studioPendingImports = pending;
    window.__studioRestoreArrayBuffer = () => { File.prototype.arrayBuffer = original; };
  });
  await page.locator('#local-file').setInputFiles({
    name: 'older.hvn',
    mimeType: 'text/plain',
    buffer: Buffer.from('fn older = 1', 'utf8'),
  });
  await page.waitForFunction(() => window.__studioPendingImports?.has('older.hvn'));
  await page.locator('#local-file').setInputFiles({
    name: 'newer.hvn',
    mimeType: 'text/plain',
    buffer: Buffer.from('fn newer = 2', 'utf8'),
  });
  await page.waitForFunction(() => window.__studioPendingImports?.has('newer.hvn'));
  await page.evaluate(async () => window.__studioPendingImports.get('newer.hvn')());
  await page.waitForFunction(() => document.querySelector('#source').value === 'fn newer = 2');
  await page.evaluate(async () => window.__studioPendingImports.get('older.hvn')());
  assert.equal(await editor.inputValue(), 'fn newer = 2', 'a slower earlier import must not overwrite the latest selected file');
  assert.match(await page.locator('#editor-state').innerText(), /Imported locally: newer.hvn/, 'the latest import must retain its status message');
  await page.evaluate(() => {
    window.__studioRestoreArrayBuffer();
    delete window.__studioPendingImports;
    delete window.__studioRestoreArrayBuffer;
  });
  await page.locator('#local-file').setInputFiles({
    name: 'imported.hvn',
    mimeType: 'text/plain',
    buffer: Buffer.from(localSource, 'utf8'),
  });
  // File input change handlers are asynchronous: wait for File.arrayBuffer()
  // and the editor update before asserting the restored baseline.
  await page.waitForFunction(
    expected => document.querySelector('#source')?.value === expected,
    localSource,
    { timeout: 5000 },
  );
  assert.equal(await editor.inputValue(), localSource, 'the scratch baseline must be restored after the import race test');
  const modifiedSource = localSource + '-- unsaved edit\n';
  await editor.fill(modifiedSource);
  assert.match(await page.locator('#editor-state').innerText(), /Modified locally/);
  await editor.fill(localSource);
  assert.doesNotMatch(await page.locator('#editor-state').innerText(), /Modified locally/, 'reverting to the imported baseline must clear the modified status');
  assert.match(await page.locator('#editor-state').innerText(), /Imported locally: imported.hvn/);
  await editor.fill(modifiedSource);

  await page.locator('#local-file').setInputFiles({
    name: 'invalid.hvn',
    mimeType: 'application/octet-stream',
    buffer: Buffer.from([0xff, 0xfe]),
  });
  await page.waitForFunction(() => /valid UTF-8/.test(document.querySelector('#editor-state')?.innerText ?? ''), null, { timeout: 5000 });
  assert.match(await page.locator('#editor-state').innerText(), /valid UTF-8/, 'invalid UTF-8 must be rejected');
  assert.equal(await editor.inputValue(), modifiedSource, 'failed import must not destroy the current scratch buffer');
  assert.match(await page.locator('#editor-state').innerText(), /Modified locally/, 'failed import must preserve the dirty-state warning');

  await page.locator('#local-file').setInputFiles({
    name: 'oversized.hvn',
    mimeType: 'text/plain',
    buffer: Buffer.alloc(1048577, 0x61),
  });
  assert.match(await page.locator('#editor-state').innerText(), /maximum local file size is 1 MiB/, 'oversized local files must be rejected');
  assert.equal(await editor.inputValue(), modifiedSource, 'oversized import must not destroy the current scratch buffer');
  assert.match(await page.locator('#editor-state').innerText(), /Modified locally/, 'oversized import must preserve the dirty-state warning');

  const downloadPromise = page.waitForEvent('download');
  await page.getByRole('button', { name: 'Export scratch' }).click();
  const download = await downloadPromise;
  assert.equal(download.suggestedFilename(), 'scratch.hvn');
  const downloadPath = await download.path();
  assert.ok(downloadPath);
  assert.equal(await readFile(downloadPath, 'utf8'), modifiedSource, 'export must preserve the exact scratch contents');
  assert.match(await page.locator('#editor-state').innerText(), /Exported locally/, 'successful export must clear the modified status');
  await editor.fill(modifiedSource + '-- edited after export\n');
  assert.match(await page.locator('#editor-state').innerText(), /Modified locally/, 'editing after export must mark the new baseline as modified');
  await editor.fill(modifiedSource);
  assert.doesNotMatch(await page.locator('#editor-state').innerText(), /Modified locally/, 'reverting to the exported baseline must clear the modified status');
  assert.match(await page.locator('#editor-state').innerText(), /Exported locally: scratch.hvn/);

  for (const action of ['Open', 'Save', 'Build', 'Test', 'Run', 'Proof']) {
    const button = page.getByRole('button', { name: action });
    assert.equal(await button.isDisabled(), true, action + ' must not claim an unavailable backend');
  }

  await page.locator('a[href="/hab/docs"]').click();
  await page.waitForURL('**/hab/docs');
  assert.match(await page.locator('h1').innerText(), /HEAVEN DOCS/);

  // Exercise the GitHub Pages scratch editor directly from its repository file.
  await page.goto(pathToFileURL(resolve('src/vessel/public/studio.html')).href);
  const scratch = page.locator('#source');
  await scratch.fill('fn main = 1\nfn next = 2');
  await scratch.evaluate(el => el.setSelectionRange(0, el.value.length));
  await scratch.press('Tab');
  assert.equal(await scratch.inputValue(), '  fn main = 1\n  fn next = 2', 'Tab must indent every selected line');
  await scratch.press('Shift+Tab');
  assert.equal(await scratch.inputValue(), 'fn main = 1\nfn next = 2', 'Shift+Tab must remove one indentation level from selected lines');

  await page.evaluate(() => {
    const original = File.prototype.arrayBuffer;
    const pending = new Map();
    File.prototype.arrayBuffer = function () {
      const name = this.name;
      return new Promise((resolve, reject) => pending.set(name, async () => {
        try { resolve(await original.call(this)); } catch (error) { reject(error); }
      }));
    };
    window.__scratchPendingImports = pending;
    window.__scratchRestoreArrayBuffer = () => { File.prototype.arrayBuffer = original; };
  });
  await page.locator('#file').setInputFiles({ name: 'older.hvn', mimeType: 'text/plain', buffer: Buffer.from('fn older = 1') });
  await page.waitForFunction(() => window.__scratchPendingImports?.has('older.hvn'));
  await scratch.fill('fn edited while import pending = 3');
  await page.evaluate(async () => window.__scratchPendingImports.get('older.hvn')());
  assert.equal(await scratch.inputValue(), 'fn edited while import pending = 3', 'a pending import must not overwrite edits made after it started');
  await page.evaluate(() => { window.__scratchRestoreArrayBuffer(); delete window.__scratchPendingImports; delete window.__scratchRestoreArrayBuffer; });

  await scratch.fill('  fn main = 1');
  await scratch.evaluate(el => el.setSelectionRange(el.value.length, el.value.length));
  await scratch.press('Enter');
  assert.equal(await scratch.inputValue(), '  fn main = 1\n  ', 'Enter must preserve the current line indentation');
  await scratch.fill('fn main = 1\nfn next = 2');
  await scratch.evaluate(el => el.setSelectionRange(0, 'fn main = 1\n'.length));
  await scratch.press('Tab');
  assert.equal(await scratch.inputValue(), '  fn main = 1\nfn next = 2', 'a selection ending at the next line start must not indent that next line');

  assert.deepEqual(pageErrors, [], 'Browser page must not raise uncaught JavaScript errors');
  process.stdout.write('Studio headless browser smoke: OK\n');
} finally {
  await browser.close();
}
