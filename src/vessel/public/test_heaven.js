// test_heaven.js — Browser runner for the canonical Heaven test suite.
// Statements are split with the same indentation/brace contract as
// src/runtime/test_runner.zig. Unknown output is never counted as a pass.

export function splitStatements(source) {
    const statements = [];
    let buffer = '';
    let braceDepth = 0;

    for (const rawLine of source.split('\n')) {
        const trimmed = rawLine.trim();
        if (!trimmed || trimmed.startsWith('#') || trimmed.startsWith(';;') ||
            trimmed.startsWith('--') || trimmed.startsWith('//')) continue;

        const indented = rawLine.startsWith(' ') || rawLine.startsWith('\t');
        const inBlock = braceDepth > 0;
        const clauseContinuation = indented && trimmed.startsWith('|');

        if (buffer.length > 0 && (!indented || clauseContinuation) && !inBlock) {
            statements.push(buffer);
            buffer = '';
        }

        if (buffer.length > 0 && !clauseContinuation) buffer += ' ';
        buffer += trimmed;

        for (const char of trimmed) {
            if (char === '{') braceDepth++;
            if (char === '}') braceDepth--;
        }
    }

    if (buffer.length > 0) statements.push(buffer);
    return statements;
}

export function classifyResult(statement, result) {
    const text = String(result ?? '');
    const assertion = /^\s*(?:test\b|assert_(?:eq|err)\b)/.test(statement);
    const failed = text.includes('✗') || /^\s*(?:error|Error)\s*:/i.test(text);
    const passed = !failed && (text.startsWith('✓') || text.includes(': ✓'));

    if (failed || (assertion && !passed)) {
        return { status: 'failed', assertion };
    }
    if (passed) {
        return { status: 'passed', assertion };
    }
    return { status: 'neutral', assertion };
}

async function runTests(wasm) {
    const output = document.getElementById('output');
    const summaryEl = document.getElementById('summary');
    output.replaceChildren();

    const started = performance.now();
    const memStart = wasm.memory ? wasm.memory.buffer.byteLength : 0;
    let memPeak = memStart;
    let passed = 0;
    let failed = 0;
    let neutral = 0;
    let assertions = 0;

    const header = document.createElement('div');
    header.style.marginBottom = '10px';
    header.textContent = '── Running tests from test_suite.hvn (WASM) ──';
    output.appendChild(header);

    let suiteText;
    try {
        const response = await fetch('test_suite.hvn', { cache: 'no-store' });
        if (!response.ok) throw new Error('HTTP ' + response.status);
        suiteText = await response.text();
        if (!suiteText.trim()) throw new Error('test_suite.hvn is empty');
    } catch (error) {
        const message = '✗ Cannot load test_suite.hvn: ' + error;
        output.appendChild(document.createTextNode(message));
        summaryEl.textContent = message;
        summaryEl.dataset.status = 'failed';
        return { ok: false, passed, failed: 1, neutral, assertions };
    }

    const statements = splitStatements(suiteText);
    if (statements.length === 0) {
        summaryEl.textContent = '✗ No executable statements found';
        summaryEl.dataset.status = 'failed';
        return { ok: false, passed, failed: 1, neutral, assertions };
    }

    for (let index = 0; index < statements.length; index++) {
        const statement = statements[index];
        const isAssertion = /^\s*(?:test\b|assert_(?:eq|err)\b)/.test(statement);
        if (isAssertion) assertions++;

        const t0 = performance.now();
        let result;
        try {
            result = wasm.heavenEval(statement);
            if (typeof result !== 'string') {
                throw new Error('WASM evaluator returned a non-string result');
            }
        } catch (error) {
            result = 'error: ' + error;
        }
        const elapsed = performance.now() - t0;

        if (wasm.memory) {
            const current = wasm.memory.buffer.byteLength;
            if (current > memPeak) memPeak = current;
        }

        const classification = classifyResult(statement, result);
        let icon;
        if (classification.status === 'failed') {
            icon = '✗';
            failed++;
        } else if (classification.status === 'passed') {
            icon = '✓';
            passed++;
        } else {
            icon = '·';
            neutral++;
        }

        const line = document.createElement('div');
        line.className = 'test-result ' + classification.status;
        const source = document.createElement('code');
        source.textContent = statement;
        const value = document.createElement('code');
        value.textContent = result;
        line.append(document.createTextNode(icon + ' '), source,
            document.createTextNode(' → '), value);
        const timing = document.createElement('span');
        timing.style.cssText = 'color:#666;font-size:0.85em';
        timing.textContent = ' (' + elapsed.toFixed(2) + 'ms)';
        line.appendChild(timing);
        output.appendChild(line);
    }

    const wall = performance.now() - started;
    const ok = assertions > 0 && failed === 0;
    const summary = [
        '── Tests finished ──',
        '  ✓ ' + passed + ' passed',
        '  ✗ ' + failed + ' failed',
        '  · ' + neutral + ' neutral',
        '  Assertions: ' + assertions,
        '  Total statements: ' + statements.length,
        '  wall time: ' + wall.toFixed(2) + ' ms',
        '  peak mem: ' + (memPeak / 1024).toFixed(0) + ' KB',
        ok ? '  RESULT: PASS' : '  RESULT: FAIL'
    ].join('\n');

    const perf = document.createElement('pre');
    perf.style.cssText = 'margin-top:20px;padding:10px;border:1px solid #00ff41;color:#00ff41;background:#000;';
    perf.textContent = summary;
    output.appendChild(perf);

    summaryEl.textContent = ok
        ? '🎉 ' + passed + ' checks passed (' + neutral + ' non-assertion statements)'
        : '⚠️ Browser suite failed: ' + assertions + ' assertions, ' + failed + ' failures';
    summaryEl.dataset.status = ok ? 'passed' : 'failed';
    return { ok, passed, failed, neutral, assertions, statements: statements.length };
}

export { runTests };
