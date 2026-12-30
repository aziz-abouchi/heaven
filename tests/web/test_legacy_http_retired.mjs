import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const root = new URL('../../', import.meta.url);
const legacy = await readFile(new URL('core/http.hvn', root), 'utf8');
const code = legacy
  .split(String.fromCharCode(10))
  .filter(line => !line.trimStart().startsWith('--'))
  .join(String.fromCharCode(10));

test('legacy HTTP module has no network or filesystem IO primitives', () => {
  assert.equal(code.includes('raw_syscall6'), false);
  for (const primitive of ['io_open', 'io_read', 'io_write', 'io_close']) {
    assert.equal(code.includes(primitive), false, primitive + ' must remain retired');
  }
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
    assert.doesNotMatch(code, new RegExp('^' + name + ' +', 'm'), name + ' must remain retired');
  }
  assert.match(legacy, /LEGACY HTTP SERVER RETIRED/);
});
