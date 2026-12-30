import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const root = new URL('../../', import.meta.url);
const legacy = await readFile(new URL('core/http.hvn', root), 'utf8');

test('legacy HTTP module has no network or filesystem IO primitives', () => {
  assert.doesNotMatch(legacy, /\\braw_syscall6\\b/);
  assert.doesNotMatch(legacy, /\\bio_(?:open|read|write|close)\\b/);
});

test('legacy HTTP module exposes no server entrypoint or request-serving chain', () => {
  for (const name of [
    'http_serve',
    'http_serve_loop',
    'http_handle_one',
    'http_serve_file',
    'http_serve_fd',
    'http_read_request',
    'http_extract_path',
    'http_sock_reuse'
  ]) {
    assert.doesNotMatch(legacy, new RegExp('^' + name + '\\s+', 'm'), name + ' must remain retired');
  }
  assert.match(legacy, /LEGACY HTTP SERVER RETIRED/);
});
