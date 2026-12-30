import assert from 'node:assert/strict';
import fs from 'node:fs';

const source = fs.readFileSync('src/vessel/wasm_entry.zig', 'utf8');

assert.match(source, /fn checkedInputRange\(offset: u32, length: u32\) \?\[\]const u8/);
assert.match(source, /if \(start > input_buf\.len or count > input_buf\.len - start\) return null;/);
assert.match(source, /fn checkedInput\(length: u32\) \?\[\]const u8/);

const exports = [
  'heavenEval', 'heavenEvalRaw', 'heavenSimplify', 'heavenTypeOf',
  'heavenExplain', 'heavenLatex', 'heavenQuote', 'heavenToC',
  'heavenDerive', 'heavenSolve', 'heavenIntegrate', 'heavenExpand',
  'heavenFnDef', 'heavenTheorem', 'heavenAxiom', 'heavenProof'
];
for (const name of exports) {
  const start = source.indexOf(`export fn ${name}(len: u32) u32 {`);
  assert.notEqual(start, -1, `missing export ${name}`);
  const end = source.indexOf('\nexport fn ', start + 10);
  const body = source.slice(start, end < 0 ? source.length : end);
  assert.match(body, /checkedInput\(len\) orelse/, `${name} must validate its input length`);
}

assert.match(source, /checkedInput\(name_len\) orelse/);
assert.match(source, /checkedInputRange\(val_offset, val_len\) orelse/);
assert.match(source, /checkedInput\(lhs_len\) orelse/);
assert.match(source, /checkedInputRange\(rhs_offset, rhs_len\) orelse/);
assert.match(source, /checkedInputRange\(cmd_len, arg_len\) orelse/);
assert.doesNotMatch(source, /input_buf\[0\.\.len\]/);
assert.doesNotMatch(source, /input_buf\[val_offset \.\. val_offset \+ val_len\]/);
assert.doesNotMatch(source, /input_buf\[rhs_offset \.\. rhs_offset \+ rhs_len\]/);
assert.doesNotMatch(source, /input_buf\[0 \.\. cmd_len \+ arg_len\]/);


const payloadStart = source.indexOf('export fn get_payload_buffer(size: usize) u32 {');
assert.notEqual(payloadStart, -1, 'missing payload allocator');
const payloadEnd = source.indexOf('\n}', payloadStart);
const payloadBody = source.slice(payloadStart, payloadEnd < 0 ? source.length : payloadEnd);
assert.match(payloadBody, /if \(size == 0 or size > payload_buffer\.len\) return 0;/);
assert.match(payloadBody, /size > payload_buffer\.len - payload_offset/);
assert.doesNotMatch(payloadBody, /if\s*\(payload_offset\s*\+\s*size/);


const responseStart = source.indexOf('export fn send_work_steal_response(');
assert.notEqual(responseStart, -1, 'missing work-steal response export');
const responseEnd = source.indexOf('\n}', responseStart);
const responseBody = source.slice(responseStart, responseEnd < 0 ? source.length : responseEnd);
assert.match(responseBody, /peer_id_len < pending_peer_id\.len/);
assert.match(responseBody, /data_len > payload_buffer\.len/);
assert.match(responseBody, /if \(pending_response\) \|old\| alloc\.free\(old\)/);

const snapshotGuardStart = source.indexOf('fn isEgraphSnapshotV1Representable(');
const snapshotGuardEnd = source.indexOf('\n}', snapshotGuardStart);
const snapshotGuard = source.slice(snapshotGuardStart, snapshotGuardEnd < 0 ? source.length : snapshotGuardEnd);
assert.ok(snapshotGuardStart >= 0, 'v1 representability guard must exist');
for (const omitted of [
  'store.nodes.items.len != 0',
  'store.pool.items.len != 0',
  'store.lits.items.len != 0',
  'store.function_signatures.items.len != 0',
  'store.interner.list.items.len != 0',
  'store.interner.map.count() != 0',
  'graph.classes.items.len != 0',
  'graph.uf.parent.items.len != 0',
  'graph.uf.rank.items.len != 0',
  'graph.node_to_class.count() != 0',
  'graph.hashcons.count() != 0',
  'graph.proofs.items.len != 0'
]) assert.ok(snapshotGuard.includes(omitted), `v1 representability guard must reject omitted state: ${omitted}`);
assert.match(source, /if \(!isEgraphSnapshotV1Representable\(&global_store, &global_egraph\)\) return 0/);

const restoreStart = source.indexOf('export fn restore_egraph_state(');
const restoreEnd = source.indexOf('\n}', restoreStart);
const restoreBody = source.slice(restoreStart, restoreEnd < 0 ? source.length : restoreEnd);
assert.match(restoreBody, /data_len != 16/);

assert.match(source, /payload_len <= payload_buffer\.len/);
assert.equal(source.split('payload_len <= payload_buffer.len').length - 1, 2, 'both network processing loops must cap payload length');
assert.match(source, /if \(serialized_state\) \|old\| alloc\.free\(old\)/);


assert.match(source, /const EGRAPH_SNAPSHOT_MAGIC: u32 = 0x53474548/);
assert.match(source, /var total: usize = 16; \/\/ magic \+ version \+ flags \+ two counts/);
assert.match(source, /const EGRAPH_SNAPSHOT_VERSION: u16 = 1/);
assert.match(source, /writer\.writeInt\(u32, EGRAPH_SNAPSHOT_MAGIC, \.little\)/);
assert.match(source, /writer\.writeInt\(u16, EGRAPH_SNAPSHOT_VERSION, \.little\)/);
assert.match(source, /if \(magic != EGRAPH_SNAPSHOT_MAGIC\) return/);
assert.match(source, /if \(version != EGRAPH_SNAPSHOT_VERSION\) return/);
assert.match(source, /if \(flags != EGRAPH_SNAPSHOT_FLAGS\) return/);

const snapshotStart = source.indexOf('export fn get_egraph_state_ptr()');
const snapshotEnd = source.indexOf('\nexport fn get_egraph_state_len', snapshotStart);
const snapshotBody = source.slice(snapshotStart, snapshotEnd < 0 ? source.length : snapshotEnd);
assert.match(snapshotBody, /global_store\.nodes\.items\.len > std\.math\.maxInt\(u32\)/);
assert.match(snapshotBody, /global_egraph\.classes\.items\.len > std\.math\.maxInt\(u32\)/);
assert.match(snapshotBody, /eclass\.nodes\.items\.len > std\.math\.maxInt\(u32\)/);
assert.match(snapshotBody, /checkedEgraphSnapshotSize\(/);
assert.match(snapshotBody, /encoded_len > 65536/);
const sizeHelperStart = source.indexOf('fn checkedEgraphSnapshotSize(');
const sizeHelperEnd = source.indexOf('test "checkedEgraphSnapshotSize computes exact v1 framing"', sizeHelperStart);
const sizeHelper = source.slice(sizeHelperStart, sizeHelperEnd < 0 ? source.length : sizeHelperEnd);
assert.match(sizeHelper, /std\.math\.mul\(usize, node_count, 9\)/);
assert.match(sizeHelper, /checkedAddEgraphClassSize\(total, class\.nodes\.items\.len\)/);
assert.match(source, /test "checkedEgraphSnapshotSize computes exact v1 framing"/);
assert.match(source, /test "checkedEgraphSnapshotSize rejects arithmetic overflow"/);


const restoreValidatorStart = source.indexOf('fn isValidEmptyEgraphSnapshotV1(');
const restoreValidatorEnd = source.indexOf('test "EGraph v1 accepts only the exact empty snapshot"', restoreValidatorStart);
const restoreValidator = source.slice(restoreValidatorStart, restoreValidatorEnd);
assert.ok(restoreValidatorStart >= 0, 'v1 decoder must exist');
assert.match(restoreValidator, /data\.len != 16/);
assert.match(restoreValidator, /magic != EGRAPH_SNAPSHOT_MAGIC/);
assert.match(restoreValidator, /version != EGRAPH_SNAPSHOT_VERSION/);
assert.match(restoreValidator, /flags != EGRAPH_SNAPSHOT_FLAGS/);
assert.match(restoreValidator, /store_count != 0 or class_count != 0/);
assert.match(source, /test "EGraph v1 accepts only the exact empty snapshot"/);
assert.match(source, /bad_magic/);
assert.match(source, /bad_version/);
assert.match(source, /bad_flags/);
assert.match(source, /nonempty_store/);
assert.match(source, /nonempty_classes/);
assert.match(source, /valid\[0\.\.15\]/);
assert.match(source, /trailing\[0\.\.16\]/);
assert.match(restoreBody, /isValidEmptyEgraphSnapshotV1\(data\)/);
assert.doesNotMatch(restoreBody, /appendSliceAssumeCapacity/);
assert.doesNotMatch(restoreBody, /ensureTotalCapacity/);

assert.match(source, /if \(prefix_len > input_buf\.len\)/);
assert.match(source, /if \(len == 0 or len > input_buf\.len\) return;/);

console.log('OK: WASM exports reject out-of-range input slices');
