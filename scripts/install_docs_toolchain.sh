#!/usr/bin/env bash
# One pinned, checksum-verified mdBook toolchain for both published books.
set -euo pipefail

MDBOOK_VERSION="0.5.0"
MDBOOK_SHA256="4a00aa3fc44cee2721efb7b9b7b599877f28360967f8dfaa61ee2990f2736f77"
MERMAID_VERSION="0.17.1"
MERMAID_SHA256="9afcfa5b8463afe606d48595a7ae338564302903e626ea5b6edb8007d29393a5"

BIN_DIR="${HOME}/.local/bin"
mkdir -p "$BIN_DIR"
export PATH="$BIN_DIR:$PATH"

install_archive() {
  local name="$1" url="$2" digest="$3" archive="$4"
  curl -fL --retry 3 --retry-all-errors "$url" -o "$archive"
  printf '%s  %s\n' "$digest" "$archive" | sha256sum --check -
  tar -xzf "$archive" -C "$BIN_DIR"
}

install_archive mdbook \
  "https://github.com/rust-lang/mdBook/releases/download/v${MDBOOK_VERSION}/mdbook-v${MDBOOK_VERSION}-x86_64-unknown-linux-gnu.tar.gz" \
  "$MDBOOK_SHA256" /tmp/mdbook.tar.gz
install_archive mdbook-mermaid \
  "https://github.com/badboy/mdbook-mermaid/releases/download/v${MERMAID_VERSION}/mdbook-mermaid-v${MERMAID_VERSION}-x86_64-unknown-linux-gnu.tar.gz" \
  "$MERMAID_SHA256" /tmp/mdbook-mermaid.tar.gz

chmod +x "$BIN_DIR/mdbook" "$BIN_DIR/mdbook-mermaid"
mdbook --version
mdbook-mermaid --version
mdbook --version | grep -F "v${MDBOOK_VERSION}"
mdbook-mermaid --version | grep -F "${MERMAID_VERSION}"

mdbook-mermaid install docs/book
mdbook-mermaid install docs/book-v2

if [[ -n "${GITHUB_PATH:-}" ]]; then
  printf '%s\n' "$BIN_DIR" >> "$GITHUB_PATH"
fi
