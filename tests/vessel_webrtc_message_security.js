'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const repl = fs.readFileSync('src/vessel/public/repl-frame.html', 'utf8');
const bridge = fs.readFileSync('src/runtime/webrtc_bridge.zig', 'utf8');
const queue = fs.readFileSync('src/core/network/queue.zig', 'utf8');

assert.match(repl, /view\.byteLength < 25 \|\| view\.byteLength > MAX_RTC_PACKET_BYTES/);\nassert.match(repl, /if \(peerIdLen !== 32 \|\| dataLen < 25 \|\| dataLen > MAX_RTC_PACKET_BYTES\) return/);\nassert.match(repl, /rtcSendImpl\(peerId, view\.slice\(\)\)/);
assert.match(repl, /view\[i\] !== expectedPeer\[i\]/);
assert.match(repl, /MAX_PENDING_RTC_BYTES/);
assert.match(repl, /pendingMessageCount >= MAX_PENDING_RTC_MESSAGES/);
assert.match(repl, /pendingMessageCount\+\+/);
assert.match(repl, /pendingMessageCount--/);
assert.match(repl, /msg_type < 1 \|\| msg_type > 6/);
assert.match(bridge, /peerIdMatches\(remote_peer_id\[0\.\.16\], decoded\.peer_id\)/);
assert.match(bridge, /MAX_RTC_PACKET_BYTES/);
assert.match(queue, /max_bytes: usize/);
assert.match(queue, /queued_bytes > self\.max_bytes - msg\.payload\.len/);
console.log('OK: RTC ingress validates session peer-ID coherence and bounds packet/queue memory');
