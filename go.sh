#!/bin/bash
pkill -f "zig-out/bin/heaven" 2>/dev/null || true

NETWORK_FLAG=""
if [ "$(uname -s)" = "Darwin" ]; then
    NETWORK_FLAG="-Dnetwork=false"
fi

#rm -f .heaven_session.json

# 1. Générer le WASM EN PREMIER
zig build -Dtarget=wasm32-freestanding -Doptimize=ReleaseSmall

# 2. Le copier dans public/
cp zig-out/bin/heaven-freestanding.wasm src/vessel/public/heaven.wasm
cp core/test_suite.hvn src/vessel/public/test_suite.hvn

# 3. Nettoyer : le natif doit lire le NOUVEAU public/heaven.wasm
#rm -fr .zig-cache zig-out

# 4. Compiler le natif (embarque le nouveau wasm)
zig build $NETWORK_FLAG

# 5. Tests
zig build test $NETWORK_FLAG

# 5b. Documentation factuelle : opt-in, car docgen relance plusieurs suites.
# Utiliser HEAVEN_UPDATE_DOCS=1 uniquement apres validation des tests.
if [ "${HEAVEN_UPDATE_DOCS:-0}" = "1" ] && command -v python3 >/dev/null 2>&1 && [ -f scripts/docgen.py ]; then
    python3 scripts/docgen.py || echo "[go.sh] docgen echoue (non bloquant)"
    python3 scripts/status_gen.py || echo "[go.sh] status_gen echoue (non bloquant)"
fi

# 6. Lancer
# Debug conditionnel : traces [fns.deinit], [BOOT], [DIAG] etc.
# Activees seulement si HEAVEN_DEBUG est non-vide.
# Pour activer : HEAVEN_DEBUG=1 bash go.sh
HEAVEN_NO_LEAK_CHECK="${HEAVEN_NO_LEAK_CHECK:-1}" HEAVEN_DEBUG="${HEAVEN_DEBUG:-}" ./zig-out/bin/heaven 8080
