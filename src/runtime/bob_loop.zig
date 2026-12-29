const std = @import("std");
const platform = @import("platform");
const matrix_lib = @import("matrix_lib");
const egraph_mod = @import("egraph");
const codec = @import("codec");
const network_queue = @import("queue");
const react_lib = @import("../core/react.zig");
const network = if (@import("builtin").os.tag == .windows) @import("../scut/network_windows.zig") else @import("../scut/network.zig");

pub fn run(
    m: *matrix_lib.Matrix,
    re: *react_lib.ReactionEngine,
    a: std.mem.Allocator,
    lp_id: *matrix_lib.BobId,
    queue: *network_queue.MessageQueue,
    egraph: *egraph_mod.EGraph,
    ex: *const std.atomic.Value(bool),
) !void {

                var last_ping: i64 = 0;
                while (!ex.load(.acquire)) {
                    // 1. TRAITEMENT : Vidage de la file réseau (Consommateur)
                    while (queue.pop()) |msg| {
                        platform.dbg("[NET] Reçu {d} octets: {any}\n", .{ msg.payload.len, msg.payload[0..@min(msg.payload.len, 8)] });
                        // 1. Décodage du binaire vers le type attendu
                        const incoming = codec.decode(msg.payload) catch {
                            platform.dbg("[NET] Échec décodage message\n", .{});
                            a.free(msg.payload);
                            continue;
                        };
                        // Traitement métier du message
                        const addr = std.net.Address{ .in = std.net.Address.initIp4([4]u8{ 0, 0, 0, 0 }, 0).in };
                        network.handleIncoming(a, m, egraph, incoming, addr) catch |err| {
                            platform.dbg("[NET] Handle error: {any}\n", .{err});
                        };
                        // Libération de la mémoire allouée par le 'push'
                        a.free(msg.payload);
                    }

                    // UDP : listen() a déjà validé et décodé le paquet.
                    if (try network.listen(a)) |incoming| {
                        platform.dbg("[NET] Traitement UDP de {d} octets\n", .{incoming.len});
                        defer network.freeIncoming(a, incoming.data);
                        network.handleIncoming(a, m, egraph, incoming.data, incoming.sender) catch |err| {
                            platform.dbg("[NET] Handle UDP error: {s}\n", .{@errorName(err)});
                        };
                    }

                    // 3. TRAVAIL LOCAL : Inférence et maintien du système
                    const now = std.time.milliTimestamp();
                    if (now - last_ping > 15000) {
                        network.broadcastPresence() catch {};
                        last_ping = now;
                    }

                    m.saturate() catch |err| {
                        platform.dbg("[MATRIX] Saturation failed: {s}\\n", .{@errorName(err)});
                    };
                    while (lp_id.* < m.next_id) : (lp_id.* += 1) {
                        re.processNewFact(lp_id.*) catch {};
                    }

                    platform.Thread.sleep(10 * std.time.ns_per_ms);
                }
}
