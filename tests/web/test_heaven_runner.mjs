import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const source = await readFile(new URL('../../src/vessel/public/test_heaven.js', import.meta.url), 'utf8');
const moduleUrl = 'data:text/javascript;base64,' + Buffer.from(source).toString('base64');
const { splitStatements, classifyResult } = await import(moduleUrl);

test('splitStatements preserves stateful statements and skips comments', () => {
    const input = [
        '# comment',
        'fn add(x, y) =',
        '  x + y',
        '',
        'test "addition": (add 1 2) == 3',
        'theorem t : x + 0 = x',
        'prove t by {',
        '  simplify',
        '}',
        ';; another comment',
        'assert_eq 1 1'
    ].join('\n');

    assert.deepEqual(splitStatements(input), [
        'fn add(x, y) = x + y',
        'test "addition": (add 1 2) == 3',
        'theorem t : x + 0 = x',
        'prove t by { simplify }',
        'assert_eq 1 1'
    ]);
});

test('splitStatements keeps indented guard clauses separate', () => {
    const input = [
        'f x = 1',
        '  | x == 0 = 0',
        '  | otherwise = 1'
    ].join('\n');
    assert.deepEqual(splitStatements(input), [
        'f x = 1',
        '| x == 0 = 0',
        '| otherwise = 1'
    ]);
});

test('assertions require an explicit success marker', () => {
    assert.deepEqual(classifyResult('test "ok": 1 == 1', '✓ test ok'), {
        status: 'passed', assertion: true
    });
    assert.deepEqual(classifyResult('test "bad": 1 == 2', '· 1'), {
        status: 'failed', assertion: true
    });
    assert.deepEqual(classifyResult('assert_eq 1 1', 'error: InvalidSyntax'), {
        status: 'failed', assertion: true
    });
});

test('neutral setup statements remain neutral, not passes', () => {
    assert.deepEqual(classifyResult('fn setup(x) = x', 'function declared'), {
        status: 'neutral', assertion: false
    });
    assert.deepEqual(classifyResult('test "bad": 1 == 2', '✗ mismatch'), {
        status: 'failed', assertion: true
    });
});
