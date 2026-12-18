const std = @import("std");
const queue_mod = @import("outbound_queue.zig");

/// La fonction doit transmettre tous les octets ou retourner une erreur.
pub const WriteAllFn = *const fn (
    context: ?*anyopaque,
    bytes: []const u8,
) anyerror!void;

/// Consomme les trames jusqu'à fermeture et drainage de la file.
/// Chaque trame est libérée, même si l'écriture échoue.
pub fn run(
    queue: *queue_mod.OutboundQueue,
    context: ?*anyopaque,
    write_all: WriteAllFn,
) anyerror!void {
    while (queue.pop()) |frame| {
        defer queue.allocator.free(frame);
        try write_all(context, frame);
    }
}

const TestSink = struct {
    allocator: std.mem.Allocator,
    bytes: std.ArrayListUnmanaged(u8) = .{},

    fn write(context: ?*anyopaque, data: []const u8) anyerror!void {
        const self: *TestSink = @ptrCast(@alignCast(context.?));
        try self.bytes.appendSlice(self.allocator, data);
    }
};

test "le writer transmet les trames dans l'ordre et les libère" {
    var queue = queue_mod.OutboundQueue.init(std.testing.allocator);
    defer queue.deinit();

    var sink = TestSink{ .allocator = std.testing.allocator };
    defer sink.bytes.deinit(std.testing.allocator);

    try queue.push("premiere");
    try queue.push("deuxieme");
    queue.close();

    try run(&queue, @ptrCast(&sink), TestSink.write);

    try std.testing.expectEqualStrings("premieredeuxieme", sink.bytes.items);
    try std.testing.expectEqual(@as(usize, 0), queue.bytesLen());
    try std.testing.expect(queue.pop() == null);
}

test "le writer propage une erreur d'écriture" {
    const FailingSink = struct {
        fn write(_: ?*anyopaque, _: []const u8) anyerror!void {
            return error.WriteFailed;
        }
    };

    var queue = queue_mod.OutboundQueue.init(std.testing.allocator);
    defer queue.deinit();

    try queue.push("trame");
    queue.close();

    try std.testing.expectError(
        error.WriteFailed,
        run(&queue, null, FailingSink.write),
    );

    // La trame retirée de la file a été libérée.
    try std.testing.expectEqual(@as(usize, 0), queue.bytesLen());
}

test "le writer accepte une file déjà fermée et vide" {
    var queue = queue_mod.OutboundQueue.init(std.testing.allocator);
    defer queue.deinit();

    queue.close();

    const Sink = struct {
        fn write(_: ?*anyopaque, _: []const u8) anyerror!void {
            return error.UnexpectedWrite;
        }
    };

    try run(&queue, null, Sink.write);
}
