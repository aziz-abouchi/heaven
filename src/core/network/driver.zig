const std = @import("std");
const queue_mod = @import("queue");
const MessageQueue = queue_mod.MessageQueue;

pub const NetworkDriver = struct {
    // Les fonctions que le noyau appelle
    send_fn: *const fn (ctx: *anyopaque, data: []const u8) void,

    // Le contexte permet de stocker les données spécifiques à l'implémentation
    // (ex: pointeur vers libdatachannel sur native, ou handle JS sur wasm)
    ctx: *anyopaque,
    queue: *MessageQueue,

    pub fn send(self: NetworkDriver, data: []const u8) void {
        self.send_fn(self.ctx, data);
    }

    pub fn push(self: NetworkDriver, peer_id: []const u8, data: []const u8) !void {
        // Le producteur conserve la propriété tant que push échoue.
        const payload = try self.queue.allocator.dupe(u8, data);
        errdefer self.queue.allocator.free(payload);

        var pid: [16]u8 = std.mem.zeroes([16]u8);
        const peer_len = @min(pid.len, peer_id.len);
        @memcpy(pid[0..peer_len], peer_id[0..peer_len]);

        try self.queue.push(.{
            .peer_id = pid,
            .payload = payload,
            .msg_type = .egraph_sync,
            .timestamp = @intCast(@max(0, std.time.milliTimestamp())),
        });
    }
};
