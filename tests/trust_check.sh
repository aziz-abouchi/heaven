#!/usr/bin/env bash
# Structural consistency checks for the documented Heaven trust boundary.
# This script does not prove the soundness of the kernel or the truth of claims.
set -euo pipefail
cd "$(dirname "$0")/.."

python3 - <<'PY'
from pathlib import Path
import re
import sys

errors = []

def read(path):
    p = Path(path)
    if not p.is_file():
        errors.append(f"missing required file: {path}")
        return ""
    return p.read_text(encoding="utf-8")

trust = read("docs/spec/_trust_base.md")
status = read("src/core/proof_status.zig")
session = read("src/runtime/session.zig")
proof_core = read("src/core/proof_core.zig")
commands = read("src/core/commands/proofs.zig")
mcp_server = read("src/runtime/mcp_server.zig")
heaven_expr = read("src/core/heaven_expr.zig")
wasm_entry = read("src/vessel/wasm_entry.zig")
bridge = read("src/core/kernel_bridge.zig")
peano = read("src/kernel/peano.zig")
kernel_facade = read("src/kernel/kernel.zig")
build = read("build.zig")
ci = read(".github/workflows/ci.yml")

expected = [
    "proposed", "solved", "axiom", "canonically_equivalent",
    "trusted", "kernel_certified", "legacy_unclassified",
]
enum_match = re.search(r"pub const Status = enum\s*\{([^}]*)\}", status, re.S)
if not enum_match:
    errors.append("proof_status.Status enum not found")
else:
    actual = re.findall(r"^\s*([a-z_]+)\s*,?\s*$", enum_match.group(1), re.M)
    if actual != expected:
        errors.append(f"proof status set/order differs: {actual}")

for proof_status in expected:
    if proof_status not in trust:
        errors.append(f"trust base does not document proof status: {proof_status}")

if "statusFromSession" not in status or "proof_status.statusFromSession" not in session:
    errors.append("session loading must downgrade positive statuses without a persisted certificate")
if "fn resetAttemptStatus(thm: *Theorem) void" not in proof_core or proof_core.count("resetAttemptStatus(thm);") < 3:
    errors.append("new proof attempts must clear stale positive statuses")
if "canonical equivalence via" not in commands or "proved (" in commands:
    errors.append("CLI proof output must not call canonical equality a proof")
if 'kernel_proved = accepted and std.mem.startsWith(u8, trimmed, "✓ [PROOF_STATUS:kernel_certified]")' not in mcp_server:
    errors.append("MCP proved=true must require the explicit [PROVED] kernel status")
if '"✓ [PROOF_STATUS:solved] [{s}] tactics completed' not in heaven_expr:
    errors.append("tactics-block success must carry a non-certified machine status before the user theorem name")
if r'\"accepted\":{s}' not in mcp_server or r'\"certificate\":null' not in mcp_server:
    errors.append("MCP must distinguish operational acceptance and must not fabricate certificates")
if r'\"proved\":false' not in mcp_server:
    errors.append("semantic equality must never be reported as a kernel proof")
wasm_proof_start = wasm_entry.find("export fn heavenProof")
wasm_proof_end = wasm_entry.find("// DEAD CODE:", wasm_proof_start)
wasm_proof = wasm_entry[wasm_proof_start:wasm_proof_end]
if wasm_proof_start < 0 or wasm_proof_end < 0 or "proved" in wasm_proof:
    errors.append("WASM finite checks must not be labelled proved")
if "11 finite samples passed; this is not a proof" not in wasm_proof:
    errors.append("WASM induction mode must disclose its finite sample limit")
if "proof_list[idx].status = .proposed;" not in wasm_proof:
    errors.append("WASM proof attempts must clear stale status before checking")
if "session cannot restore kernel_certified without a certificate" not in session:
    errors.append("session must test forged kernel_certified metadata")

for fn in ("isCertified", "isProved"):
    match = re.search(rf"pub fn {fn}\(s: Status\) bool\s*\{{([^}}]*)\}}", status, re.S)
    if not match or not re.search(r"return\s+s\s*==\s*\.kernel_certified\s*;", match.group(1)):
        errors.append(f"{fn} must be true only for kernel_certified")
if re.search(r"\.status\s*=\s*\.kernel_certified", proof_core):
    errors.append("ProofCore must not self-certify without a kernel-accepted source-bound term")

labels = re.findall(r"\.([a-z_]+)\s*=>\s*\"([^\"]+)\"", status)
proved_labels = [name for name, label in labels if label == "[PROVED]"]
if proved_labels != ["kernel_certified"]:
    errors.append(f"only kernel_certified may display [PROVED], found {proved_labels}")

start = proof_core.find("pub fn verifyByInduction")
end = proof_core.find("pub fn verifyByRewrite", start)
if start < 0 or end < 0:
    errors.append("verifyByInduction boundary not found")
else:
    induction = proof_core[start:end]
    if re.search(r"thm\.status\s*=.*\.kernel_certified", induction):
        errors.append("verifyByInduction must not certify a proof term not bound to its source theorem")
    if "resetAttemptStatus(thm);" not in induction:
        errors.append("verifyByInduction must clear stale status while preserving axioms/trust")
    if "heaven.env.put" in induction:
        errors.append("disabled verifyByInduction must not mutate the evaluator environment")
    if "return false;" not in induction:
        errors.append("verifyByInduction must not return an uncertified success")

if "error.UnsupportedExprTag" not in bridge:
    errors.append("kernel bridge must reject unsupported Core tags")
if "declareFreeSymbols" in bridge or "declareAxiom(name" in bridge:
    errors.append("kernel bridge must not invent axioms for free source symbols")
if "pool.mkRef(name)" not in bridge:
    errors.append("kernel bridge must preserve exact symbol names in references")
if "MAX_BRIDGE_DEPTH: u16 = 512" not in bridge or "MAX_BRIDGE_NODES: u32 = 100_000" not in bridge or "exprToTermBounded" not in bridge:
    errors.append("Core-to-kernel translation must have explicit depth and node budgets")
for guard in ("InvalidExprId", "InvalidLiteralId", "InvalidSymbolId", "InvalidExprSpan"):
    if guard not in bridge:
        errors.append(f"Core bridge must validate hostile Store input: {guard}")
for checked_access in (
    "getNodeChecked(store, id)",
    "getSymbolChecked(store, node.payload)",
    "spanSliceChecked(store, node.span_a)",
):
    if checked_access not in bridge:
        errors.append(f"Core bridge must route Store access through checked helpers: {checked_access}")
if "store.get(" in bridge or "span_a.slice(" in bridge:
    errors.append("Core bridge must not use unchecked Store accessors")
if 'test "Core bridge rejects invalid node, literal, symbol and span indices"' not in bridge:
    errors.append("Core bridge index validation must have negative regression tests")
if 'test "Core bridge rejects excessive recursion depth"' not in bridge or 'test "Core bridge fuel bounds node traversal and Peano literal expansion"' not in bridge:
    errors.append("Core bridge resource bounds must have negative regression tests")
if "peano." in bridge or "kernel.verify(pool," not in bridge:
    errors.append("Core bridge must use only the checked public kernel facade")
if "var pool = TermPool.init(" in peano or "var pool = TermPool.init(" in bridge:
    errors.append("fallible opaque TermPool allocation must be handled")

for axiom in ('"Nat"', '"zero"', '"succ"', '"add"', '"mul"', '"nat_ind"', '"eq_rect_nat"'):
    if f"declareAxiom({axiom}" not in peano:
        errors.append(f"Peano trust signature missing {axiom}")
if "second_arg_nf" in peano or "if (sa.tag == .nat_zero)" in peano:
    errors.append("Peano add-right-zero shortcut must remain absent")
if "const second_nf = try eval(pool, arg_idx);" in peano:
    errors.append("Peano mul-right-zero shortcut must remain absent")
if "No shortcut for add(n, zero)" not in peano or "No shortcut for mul(n, zero)" not in peano:
    errors.append("Peano add-right-zero non-computation invariant is undocumented")

kernel_tests = (
    "src/kernel/test_pi.zig",
    "src/kernel/test_proof_irrelevance.zig",
    "src/kernel/test_quotient.zig",
    "src/kernel/test_transform.zig",
)
for path in kernel_tests:
    read(path)
    target = Path(path).stem.replace("test_", "test_kernel_")
    if f"b.path(\"{path}\")" not in build:
        errors.append(f"build.zig does not define test target for {path}")
    if f"test_step.dependOn(&b.addRunArtifact({target}).step);" not in build:
        errors.append(f"build.zig test step does not run {target}")

for path, target in (
    ("src/kernel/peano.zig", "test_kernel_peano"),
    ("src/core/kernel_bridge.zig", "test_kernel_bridge"),
):
    read(path)
    if f"b.path(\"{path}\")" not in build:
        errors.append(f"build.zig does not define test target for {path}")
    if f"test_step.dependOn(&b.addRunArtifact({target}).step);" not in build:
        errors.append(f"build.zig test step does not run {target}")

if "fn validatePool(" not in peano or "validatePool(pool, proof_term, theorem_type)" not in peano:
    errors.append("kernel verify must validate term pool before unchecked traversal")
for unsafe_api in ("pub const peano =", "pub const eval = peano.eval", "pub const infer = peano.infer", "pub const check = peano.check", "pub const convertible = peano.convertible", "pub const verifyStructural = peano.verifyStructural"):
    if unsafe_api in kernel_facade:
        errors.append(f"unchecked kernel API leaked through façade: {unsafe_api}")
if "pub const verify = peano.verify" not in kernel_facade:
    errors.append("checked verify entry point missing from kernel façade")
for internal_api in ("pub fn eval(", "pub fn infer(", "pub fn check(", "pub fn convertible(", "pub fn verifyStructural(", "pub fn get(", "pub fn alloc("):
    if internal_api in peano:
        errors.append(f"unchecked kernel primitive must remain internal: {internal_api}")
if "validatePool(self, type_idx, type_idx)" not in peano or "checkIsType(self, &ctx, type_idx)" not in peano:
    errors.append("axiom declarations must reject ill-formed type terms")
if "const TermPoolState = struct" not in peano or "pub const AxiomEntry" in peano or "pub const DeltaScheme" in peano:
    errors.append("kernel signature and reduction state must remain opaque to callers")
if "pub const TermPool = opaque" not in peano or "pub fn init(allocator: Allocator) !*TermPool" not in peano:
    errors.append("TermPool must expose only an opaque, fallibly allocated state")
if "pub fn declareAxiom(" in peano or "pub fn registerDelta(" in peano:
    errors.append("callers must not be able to declare arbitrary axioms or reduction rules")
if "pub fn initNatAxioms(" not in peano:
    errors.append("the only public Peano signature initializer must remain explicit")
verify_start = peano.find("pub fn verify(")
verify_end = peano.find("\\ntest ", verify_start)
verify_fn = peano[verify_start:verify_end] if verify_start >= 0 and verify_end > verify_start else ""
if "for (pool.inner().axioms.items) |axiom|" not in verify_fn or "checkIsType(pool, &ctx, axiom.type_idx)" not in verify_fn:
    errors.append("verify must revalidate the declared axiom signature before checking the proof")
if "InvalidDeltaBinding" not in peano or "binding_ok" not in peano:
    errors.append("delta reductions must be bound to their designated constants")
if "@panic(\"TermPool size cap exceeded" in peano:
    errors.append("TermPool exhaustion must be a recoverable error, not a panic")
axiom_decl_start = peano.find("const AxiomEntry")
axiom_decl_end = peano.find("const DeltaScheme")
axiom_decl = peano[axiom_decl_start:axiom_decl_end] if axiom_decl_start >= 0 and axiom_decl_end > axiom_decl_start else ""
if "symbol_id: u32" not in axiom_decl or "name_hash: u64" in axiom_decl:
    errors.append("axiom identity must use exact interned symbol IDs, not hashes")
if 'test "axiom identities use exact interned names, not hashes"' not in peano:
    errors.append("kernel must test exact symbol identity")
if "if (term.payload >= pool.innerConst().symbols.items.len) return false;" not in peano:
    errors.append("kernel verifier must validate reference symbol IDs")
if "MAX_SYMBOL_NAME_BYTES: usize = 256" not in peano or "name.len > MAX_SYMBOL_NAME_BYTES" not in peano:
    errors.append("kernel symbol names must have a bounded length")
if "state.symbol_index.count() != state.symbols.items.len" not in peano or "state.symbol_index.get(name)" not in peano:
    errors.append("kernel verifier must validate the exact symbol index without quadratic scans")
if "try checkIsType(pool, ctx, expected_type);" not in peano:
    errors.append("kernel checker must reject ill-formed expected types")
if "MAX_UNIVERSE_LEVEL: u32 = 1024" not in peano or "UniverseLimitExceeded" not in peano:
    errors.append("kernel universe successor must be bounded")
if "term.payload > MAX_TERM_DEPTH" not in peano:
    errors.append("kernel must bound De Bruijn indices before shifting or lookup")
if "fn evalAtDepth(" not in peano or "error.ReductionDepthExceeded" not in peano:
    errors.append("kernel evaluator must have a reduction depth guard")
if "MAX_VERIFICATION_FUEL: u64 = 1_000_000" not in peano or "ReductionFuelExceeded" not in peano or peano.count("try consumeFuel(pool)") < 5:
    errors.append("kernel evaluation, substitution, conversion and inference must share a finite fuel budget")
if "if (err == KernelError.ReductionFuelExceeded or err == KernelError.OutOfMemory) return err;" not in peano:
    errors.append("verify must surface fuel exhaustion and OOM instead of disguising them as invalid proofs")
if "shifted < 0 or shifted > @as(i64, MAX_TERM_DEPTH)" not in peano or "InvalidShift" not in peano or 'test "shift rejects negative De Bruijn indices without trapping"' not in peano:
    errors.append("De Bruijn shifts must reject negative/out-of-range indices without integer traps")
if 'test "reduction evaluator fails closed when shared fuel is exhausted"' not in peano:
    errors.append("kernel fuel exhaustion must have a negative regression test")
if "mkAddZeroRightProof" not in peano or 'test "add(n, zero) is proved by nat_ind without a reduction shortcut"' not in peano or "mkMulZeroRightProof" not in peano or 'test "mul(n, zero) is proved by nat_ind without a reduction shortcut"' not in peano:
    errors.append("add right-zero must be derived and tested as a proof term")

if "zig build -Dnetwork=false test" not in ci:
    errors.append("CI does not run the Zig unit-test step")
if "b.path(\"src/runtime/session.zig\")" not in build or "test_step.dependOn(&b.addRunArtifact(test_session).step);" not in build:
    errors.append("build.zig test step must execute session migration/security tests")
for path in ("tests/proofs/false_theorems.sh", "tests/proofs/mcp_soundness.sh"):
    read(path)
    if f"bash {path}" not in ci:
        errors.append(f"CI does not execute {path}")
if "bash tests/trust_check.sh" not in ci:
    errors.append("CI does not execute its own trust-base consistency guard")

for phrase in ("G1.", "G2.", "G3.", "G4.", "kernel_certified", "TCB"):
    if phrase not in trust:
        errors.append(f"trust base document missing required section/term: {phrase}")
for phrase in ("Dette mémoire connue : Store/Core", "Store.init", "spanSliceConst", "snapshotArgs", "priorité S0"):
    if phrase not in trust:
        errors.append(f"trust base must disclose the unresolved Store memory-safety debt: {phrase}")
if "issues/38" not in trust:
    errors.append("S0 Store slice lifetime debt must have a tracked remediation issue")

if errors:
    for error in errors:
        print(f"FAIL: {error}", file=sys.stderr)
    sys.exit(1)

print("OK: trust-base paths, proof-status invariants, fail-closed induction,")
print("    kernel test wiring, CI proof gates and documented guarantees agree.")
print("NOTE: this is a consistency check, not a proof of kernel soundness.")
PY
