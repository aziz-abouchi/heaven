#!/usr/bin/env python3
"""Check local Markdown links in README, specs and both published mdBooks."""
from pathlib import Path
from urllib.parse import unquote, urlsplit
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
BOOKS = (ROOT / 'docs/book/src', ROOT / 'docs/book/src-v2')
LINK = re.compile(r'!?\[[^\]]*\]\(\s*(<[^>]+>|[^)\s]+)', re.MULTILINE)
FENCE = re.compile(r'(?ms)^\s*(`{3,}|~{3,}).*?^\s*\1\s*$')
BACKTICK = chr(96)
INLINE_CODE = re.compile(BACKTICK + r'+[^' + BACKTICK + r']*' + BACKTICK + r'+')
errors = []
checked = 0
sources = [ROOT / 'README.md']
spec = ROOT / 'docs/spec'
if spec.is_dir():
    sources.extend(sorted(spec.rglob('*.md')))
else:
    errors.append('docs/spec: source directory missing')
for book in BOOKS:
    if not book.is_dir():
        errors.append(str(book.relative_to(ROOT)) + ': book source directory missing')
        continue
    sources.extend(sorted(book.rglob('*.md')))

for source in sources:
    content = INLINE_CODE.sub('', FENCE.sub('', source.read_text(encoding='utf-8')))
    for match in LINK.finditer(content):
        target = match.group(1).strip('<>')
        if not target or target.startswith('#'):
            continue
        parsed = urlsplit(target)
        if parsed.scheme or parsed.netloc or not parsed.path:
            continue
        path_text = unquote(parsed.path)
        checked += 1
        if path_text.startswith('/heaven/'):
            route = path_text[len('/heaven/'):].strip('/').split('/', 1)[0]
            routes = {'repl': 'repl.html', 'ide': 'ide.html', 'dashboard': 'dashboard.html', 'test': 'test.html', 'process': 'process-frame.html', 'debugger': 'debugger-frame.html', 'docs': 'docs.html'}
            target_file = routes.get(route)
            if target_file is None or not (ROOT / 'src/vessel/public' / target_file).is_file():
                errors.append(f'{source.relative_to(ROOT)}: missing published app route {path_text!r}')
            continue
        candidate = (source.parent / path_text).resolve()
        if not candidate.exists():
            line = content.count('\\n', 0, match.start()) + 1
            errors.append(f'{source.relative_to(ROOT)}:{line}: missing target {path_text!r}')
if errors:
    print(f'Markdown link check failed: {len(errors)} missing target(s) across {checked} links.')
    print('\n'.join(errors))
    sys.exit(1)
print(f'Markdown link check passed: {checked} local links checked in {len(sources)} Markdown files.')
