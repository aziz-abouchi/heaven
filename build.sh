#!/usr/bin/env bash
set -eo pipefail

export ZIG_GLOBAL_CACHE_DIR="$(pwd)/.zig-cache/global"
mkdir -p "$ZIG_GLOBAL_CACHE_DIR"

# Mode rapide par défaut pour le build complet. Le GPA reste disponible :
# retain_metadata=false a supprimé le panic DebugAllocator reproduit en 2026.
# tests/leak_guard.sh exerce explicitement le GPA, y compris le reproducer QBE.
# Pour lancer tout le build avec le contrôle GPA : HEAVEN_NO_LEAK_CHECK=0 bash build.sh
export HEAVEN_NO_LEAK_CHECK="${HEAVEN_NO_LEAK_CHECK:-1}"

ROOT_DIR=$(pwd)
VENDOR_DIR="$ROOT_DIR/vendor"

# A CI/local profile must reuse one build configuration across build, tests
# and differential checks. Default behavior remains network-enabled locally.
BUILD_ARGS=()
if [ "${HEAVEN_NETWORK:-true}" = "false" ]; then
    BUILD_ARGS+=("-Dnetwork=false")
fi

#─── Pins vendor (A1 — build reproductible) ───
# Voir vendor/manifest.lock. Ne jamais remplacer un pin par un clone
# de master : c'est ce qui a rendu la provenance irrécupérable.
TCC_COMMIT="0fb54300b56512754221d80adda85ddb9815bceb"  # release_0_9_27-1442
TS_COMMIT="6070dbfefd326bd735e5683eb128cc1b57dad0c0"   # runtime tree-sitter (releve T3 2026-12-09)

#─── Bootstrap parsers tree-sitter ───
# Epinglage T3 : sha256 des parser.c valides par la suite verte du releve.
# Derive amont => echec BRUYANT ici, jamais un trou silencieux dans le bridge.
hash256() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
    else shasum -a 256 "$1" | cut -d' ' -f1; fi
}
parser_pin() {
    case "$1" in
        pie) echo "46567a9885085bead48076fdf666b76310a7927df23746caab5174f094057ce4" ;;
        c)   echo "aa7ad42226d22eb61bdd8e9199901712bb3c314f750b83399e730f7faccc5179" ;;
        zig) echo "eb33e631b120744b53489e035c6cf1041e4bf86ca74eb13e2538a21fd5499030" ;;
    esac
}
setup_parser() {
    local name=$1
    local source=$2
    local target="$VENDOR_DIR/tree-sitter-$name"

    if [ ! -d "$target" ]; then
        echo "[FORGE] Clonage parser $name..."
        if [[ $source == http* ]]; then
            git clone "$source" "$target"
        else
            cp -r "$source" "$target"
        fi
    fi

    if [ ! -f "$target/src/parser.c" ]; then
        echo "[FORGE] Generation parser $name..."
        (cd "$target" && tree-sitter generate)
    fi

    local pin; pin=$(parser_pin "$name")
    if [ -n "$pin" ]; then
        local actual; actual=$(hash256 "$target/src/parser.c")
        if [ "$actual" != "$pin" ]; then
            echo "[FORGE] ERROR: parser $name derive (T3 ${pin:0:16} vs ${actual:0:16})." >&2
            echo "[FORGE]        rm -rf $target puis relancer, ou mettre a jour parser_pin()." >&2
            exit 1
        fi
        echo "[FORGE] parser $name : sha256 T3 OK (${actual:0:16})"
    fi
}

#─── Tree-sitter runtime (lib.c) ───
if [ ! -d "$VENDOR_DIR/tree-sitter" ]; then
    echo "[FORGE] Clonage tree-sitter runtime..."
    git clone https://github.com/tree-sitter/tree-sitter.git "$VENDOR_DIR/tree-sitter"
    git -C "$VENDOR_DIR/tree-sitter" checkout --detach "$TS_COMMIT"
fi
echo "[FORGE] tree-sitter runtime présent."

setup_parser "pie" "https://github.com/syrkis/tree-sitter-pie"
setup_parser "c" "https://github.com/tree-sitter/tree-sitter-c"
setup_parser "zig" "https://github.com/maxxnino/tree-sitter-zig"

echo "[FORGE] Parsers prêts."

# TCC
if [ ! -d "$VENDOR_DIR/tcc" ]; then
    echo "[FORGE] Clonage TCC (epingle $TCC_COMMIT)..."
    git clone https://github.com/TinyCC/tinycc.git "$VENDOR_DIR/tcc"
    git -C "$VENDOR_DIR/tcc" checkout --detach "$TCC_COMMIT"
fi

rm -f vendor/tcc/config.h
# Générer config.h adapté à l'OS
if [ -d "$VENDOR_DIR/tcc" ]; then
    OS=$(uname -s)
    ARCH=$(uname -m)
    echo "[FORGE] Génération config.h pour $OS/$ARCH..."
    
    if [ "$OS" = "Darwin" ]; then
        if [ "$ARCH" = "arm64" ]; then
            cat > "$VENDOR_DIR/tcc/config.h" <<'EOF'
#define TCC_TARGET_MACHO 1
#define TCC_TARGET_ARM64 1
#define CONFIG_TCC_MACHO 1
#define CONFIG_ARM64 1
#define CONFIG_TCC_ASM 1
#define CONFIG_TCC_LINKER 1
#define CONFIG_USE_LIBTCC 1
#define TCC_IS_NATIVE 1
#define CONFIG_TCC_BACKTRACE 1
#define CONFIG_TCC_STATIC 1
#define CONFIG_TCC_BCHECK 1
#define TCC_VERSION "0.9.28"
#define HOST_ARM64 1
#define CONFIG_TCC_SEMANTIC 0
EOF
        else
            cat > "$VENDOR_DIR/tcc/config.h" <<'EOF'
#define TCC_TARGET_MACHO 1
#define TCC_TARGET_X86_64 1
#define CONFIG_TCC_MACHO 1
#define CONFIG_X86_64 1
#define CONFIG_TCC_ASM 1
#define CONFIG_TCC_LINKER 1
#define CONFIG_USE_LIBTCC 1
#define TCC_IS_NATIVE 1
#define TCC_VERSION "0.9.28"
#define HOST_X86_64 1
EOF
        fi
    elif [ "$OS" = "Linux" ]; then
        cat > "$VENDOR_DIR/tcc/config.h" <<'EOF'
#define TCC_TARGET_ELF 1
#define TCC_TARGET_X86_64 1
#define CONFIG_TCC_ELF 1
#define CONFIG_X86_64 1
#define CONFIG_TCC_ASM 1
#define CONFIG_TCC_LINKER 1
#define CONFIG_USE_LIBTCC 1
#define TCC_IS_NATIVE 1
#define TCC_VERSION "0.9.28"
#define HOST_X86_64 1
EOF
    else
        # Windows (déjà existant)
        cat > "$VENDOR_DIR/tcc/config.h" <<'EOF'
#define TCC_TARGET_PE 1
#define TCC_TARGET_X86_64 1
#define CONFIG_TCC_PE 1
#define CONFIG_X86_64 1
#define CONFIG_TCC_ASM 1
#define CONFIG_TCC_LINKER 1
#define CONFIG_USE_LIBTCC 1
#define TCC_IS_NATIVE 1
#define TCC_VERSION "0.9.28"
EOF
    fi
    echo "[FORGE] config.h créé."
fi

echo "[FORGE] TCC présent."

#─── QBE : backend natif (M3 — docs/BACKENDS.md) ───
# Amont : c9x.me/compile/release/qbe-<version>.tar.xz (release
# officielle). Le miroir github.com/andrewchambers/qbe est FIGE en
# 2021 (commit 4420727) et rejette la syntaxe SSA moderne
# (tabulations, etc.). Ne pas l'utiliser.
#
# Le tarball officiel est mis en cache dans vendor/cache/ pour
# éviter un re-téléchargement si vendor/qbe-<version>/ est supprimé.
QBE_VERSION="1.3"
QBE_SHA256="d587905d620dc5e1d2bfa7c2cc642b9b837aa89a3188c6e37b53d756cf66e320"
QBE_DIR="$VENDOR_DIR/qbe-$QBE_VERSION"
QBE_TARBALL_URL="https://c9x.me/compile/release/qbe-$QBE_VERSION.tar.xz"
# Fallback mirror (c9x.me was unreachable 2026-11-16, Debian/Ubuntu carries
# the identical orig.tar.xz since QBE is DFSG-compliant).
QBE_TARBALL_FALLBACK="https://web.archive.org/web/2/https://c9x.me/compile/release/qbe-$QBE_VERSION.tar.xz"
QBE_CACHE_DIR="$VENDOR_DIR/cache"
QBE_TARBALL_CACHE="$QBE_CACHE_DIR/qbe-$QBE_VERSION.tar.xz"

if [ ! -d "$QBE_DIR" ]; then
    echo "[FORGE] Installation QBE $QBE_VERSION..."
    mkdir -p "$QBE_CACHE_DIR"
    if [ ! -f "$QBE_TARBALL_CACHE" ]; then
        echo "[FORGE] Téléchargement $QBE_TARBALL_URL..."
        if ! curl -sL --max-time 60 --retry 2 --retry-delay 5 \
             -w "[FORGE] QBE primary: HTTP %{http_code}, %{time_total}s, %{size_download} bytes\n" \
             "$QBE_TARBALL_URL" -o "$QBE_TARBALL_CACHE"; then
            echo "[FORGE] Primary unreachable, trying fallback mirror..."
            rm -f "$QBE_TARBALL_CACHE"
            if ! curl -sL --max-time 60 --retry 2 --retry-delay 5 \
                 -w "[FORGE] QBE fallback: HTTP %{http_code}, %{time_total}s, %{size_download} bytes\n" \
                 "$QBE_TARBALL_FALLBACK" -o "$QBE_TARBALL_CACHE"; then
                echo "[FORGE] ERROR: both primary and fallback failed"
                echo "[FORGE] Primary: $QBE_TARBALL_URL"
                echo "[FORGE] Fallback: $QBE_TARBALL_FALLBACK"
                rm -f "$QBE_TARBALL_CACHE"
                exit 1
            fi
        fi
    fi
    # Verify both freshly downloaded and pre-existing cached archives.
    actual_qbe_sha=$(hash256 "$QBE_TARBALL_CACHE")
    if [ "$actual_qbe_sha" != "$QBE_SHA256" ]; then
        echo "[FORGE] ERROR: QBE SHA256 mismatch (expected $QBE_SHA256, got $actual_qbe_sha)" >&2
        rm -f "$QBE_TARBALL_CACHE"
        exit 1
    fi
    qbe_first_entry=$(tar -tJf "$QBE_TARBALL_CACHE" 2>/dev/null | awk 'NR == 1 { first = $0 } END { print first }')
    case "$qbe_first_entry" in
        "qbe-$QBE_VERSION/"*) ;;
        *)
            echo "[FORGE] ERROR: QBE archive has unexpected contents: $qbe_first_entry"
            rm -f "$QBE_TARBALL_CACHE"
            exit 1
            ;;
    esac
    # Verifier que c'est bien un tarball (et pas une page d'erreur).
    if ! file "$QBE_TARBALL_CACHE" | grep -q "XZ compressed"; then
        echo "[FORGE] ERREUR : $QBE_TARBALL_CACHE n'est pas une archive xz."
        exit 1
    fi
    mkdir -p "$QBE_DIR"
    tar -xf "$QBE_TARBALL_CACHE" -C "$QBE_DIR" --strip-components=1
fi

if [ ! -x "$QBE_DIR/qbe" ]; then
    echo "[FORGE] Build QBE $QBE_VERSION..."
    (cd "$QBE_DIR" && make)
fi

# Smoke test local : qbe → asm → cc → run. `export function` est
# requis pour l'export (sinon symbole local → link error).
cat > /tmp/qbe_smoke.ssa <<'SMOKE'
export function w $main() {
@start
    %r =l call $printf(l $fmt, l 42)
    %zero =w copy 0
    ret %zero
}
data $fmt = { b "smoke %ld\n", b 0 }
SMOKE
if ! "$QBE_DIR/qbe" -o /tmp/qbe_smoke.s /tmp/qbe_smoke.ssa; then
    echo "[FORGE] ERROR: QBE failed to emit the smoke assembly" >&2
    exit 1
fi
if ! cc /tmp/qbe_smoke.s -o /tmp/qbe_smoke; then
    echo "[FORGE] ERROR: system linker failed on QBE smoke assembly" >&2
    exit 1
fi
if qbe_smoke_output=$(/tmp/qbe_smoke); then
    :
else
    smoke_status=$?
    echo "[FORGE] ERROR: QBE smoke binary exited with status $smoke_status; output: $qbe_smoke_output" >&2
    exit "$smoke_status"
fi
case "$qbe_smoke_output" in
    *"smoke 42"*) ;;
    *)
        echo "[FORGE] ERROR: QBE smoke output mismatch: $qbe_smoke_output" >&2
        exit 1
        ;;
esac
echo "[FORGE] QBE OK $QBE_VERSION ($(uname -s)/$(uname -m))."

# Epinglage T3 : verification bruyante des revs des clones vendors presents.
verify_rev() {
    local dir=$1 label=$2 want=$3
    [ -d "$VENDOR_DIR/$dir/.git" ] || return 0
    local got; got=$(git -C "$VENDOR_DIR/$dir" rev-parse HEAD 2>/dev/null || echo "?")
    if [ "$got" != "$want" ]; then
        echo "[FORGE] ERROR: $label derive (attendu ${want:0:12}, obtenu ${got:0:12})." >&2
        echo "[FORGE]        git -C vendor/$dir fetch origin && git -C vendor/$dir checkout --detach $want" >&2
        exit 1
    fi
    echo "[FORGE] $label : rev T3 OK (${got:0:12})."
}
verify_rev tree-sitter "runtime tree-sitter" "$TS_COMMIT"
verify_rev tcc "TCC" "$TCC_COMMIT"


#─── Build via zig build ───
cp core/test_suite.hvn src/vessel/public/test_suite.hvn

# WASM : optionnel, desactive via HEAVEN_NO_WASM=1.
# Mis a jour 2026-11-17 : wasm32-freestanding COMPILE sans erreur, en
# Debug comme en ReleaseSmall (mesure Guix / Zig 0.15.2). L'ancien
# commentaire (std.posix / std.Thread bloquants, CI forcee a
# HEAVEN_NO_WASM=1) est perime. Le flag reste utile pour les builds
# rapides, mais n'est plus un contournement necessaire.
# Distinct (obsolète depuis REPL web) : `@puts` dans MIR→WAT trap,
# mais aucun .hvn ne l'utilise. Le REPL web passe par `heavenEval` (buffered).
if [ "${HEAVEN_NO_WASM:-0}" = "1" ]; then
    echo "[FORGE] WASM desactive (HEAVEN_NO_WASM=1)."
else
    echo "[FORGE] Building wasm (nécessaire pour @embedFile)..."
    zig build "${BUILD_ARGS[@]}" -Dtarget=wasm32-freestanding -Doptimize=ReleaseSmall
    cp zig-out/bin/heaven-freestanding.wasm src/vessel/public/heaven.wasm
    mkdir -p site/repl
    cp zig-out/bin/heaven-freestanding.wasm site/repl/heaven.wasm
fi

echo "[FORGE] Compilation native..."
# D20 : ReleaseFast par defaut pour la recursion profonde.
# Debug limitait f a ~130 niveaux (a cause des frames Debug non
# optimisees). ReleaseFast monte a ~500-1000.
zig build "${BUILD_ARGS[@]}" -Doptimize=ReleaseFast

if [ -n "${DOCGEN_ZIG_TEST_LOG:-}" ]; then
    echo "[FORGE] Tests (résultats capturés pour docgen)..."
    zig build "${BUILD_ARGS[@]}" test --summary all 2>&1 | tee "$DOCGEN_ZIG_TEST_LOG"
else
    echo "[FORGE] Tests..."
    zig build "${BUILD_ARGS[@]}" test
fi

#─── Documentation factuelle ───
# En CI, la génération est remplacée par une vérification finale qui
# consomme les logs des suites déjà exécutées. Hors CI, le comportement
# historique de génération reste inchangé.
if [ "${HEAVEN_SKIP_DOCGEN:-0}" = "1" ]; then
    echo "[FORGE] Génération doc différée au contrôle CI."
elif command -v python3 >/dev/null 2>&1 && [ -f scripts/docgen.py ]; then
    echo "[FORGE] Mise a jour doc (docgen)..."
    python3 scripts/docgen.py || echo "[FORGE] docgen echoue (non bloquant)"
    python3 scripts/status_gen.py || echo "[FORGE] status_gen echoue (non bloquant)"
fi

echo "[FORGE] Terminé. Lancer avec: zig build run -- <port>"
