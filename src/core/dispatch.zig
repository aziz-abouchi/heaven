const std = @import("std");
const platform = @import("platform");

pub const Command = union(enum) {
    AddSymbol: []const u8,
    Unify: struct { a: u32, b: u32 },
    PostMail: struct { target: u32, msg: u32 },
    RequestSync: struct { peer_addr: std.net.Address, last_id: u32 },
    MatrixSync: []const u8,
};

pub const CommandNode = struct {
    data: Command,
    next: ?*CommandNode = null,
};

pub var command_queue = CommandQueue{};


pub const CommandQueue = struct {
    head: ?*CommandNode = null,
    mutex: platform.Thread.Mutex = .{},

    pub fn put(self: *CommandQueue, node: *CommandNode) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        node.next = self.head;
        self.head = node;
    }

    pub fn get(self: *CommandQueue) ?*CommandNode {
        self.mutex.lock();
        defer self.mutex.unlock();
        if (self.head) |node| {
            self.head = node.next;
            return node;
        }
        return null;
    }

    pub fn takeAll(self: *CommandQueue) ?*CommandNode {
        self.mutex.lock();
        defer self.mutex.unlock();

        const head = self.head;
        self.head = null;
        return head;
    }

    /// Libère toutes les commandes restantes après l'arrêt des producteurs.
    pub fn discardAll(self: *CommandQueue, allocator: std.mem.Allocator) void {
        var node = self.takeAll();

        while (node) |current| {
            node = current.next;

            switch (current.data) {
                .AddSymbol => |name| allocator.free(name),
                .MatrixSync => |data| allocator.free(data),
                else => {},
            }

            allocator.destroy(current);
        }
    }

    pub fn putBatch(self: *CommandQueue) ?*CommandNode {
        _ = self;
    }
};


test "discardAll libère les payloads et les nœuds" {
    var queue = CommandQueue{};

    const name = try std.testing.allocator.dupe(u8, "symbol");
    const name_node = try std.testing.allocator.create(CommandNode);
    name_node.* = .{ .data = .{ .AddSymbol = name } };
    queue.put(name_node);

    const data = try std.testing.allocator.dupe(u8, "matrix-delta");
    const data_node = try std.testing.allocator.create(CommandNode);
    data_node.* = .{ .data = .{ .MatrixSync = data } };
    queue.put(data_node);

    queue.discardAll(std.testing.allocator);
    try std.testing.expect(queue.get() == null);
}
