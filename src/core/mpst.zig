const std = @import("std");
const Allocator = std.mem.Allocator;
const expr = @import("expr");
const Store = expr.Store;
const Id = expr.Id;

pub const SessionType = union(enum) {
    send: struct { dest: []const u8, label: []const u8, ty: Id, next: *SessionType },
    receive: struct { src: []const u8, label: []const u8, ty: Id, next: *SessionType },
    end: void,
    
    fn nextNode(node: *SessionType) ?*SessionType {
        return switch (node.*) {
            .send => |message| message.next,
            .receive => |message| message.next,
            .end => null,
        };
    }

    /// Releases the owned continuation iteratively. Cycles are malformed
    /// session values, but are cut before freeing so cleanup stays finite.
    /// The root value is borrowed and is never destroyed by this method.
    pub fn deinit(self: *SessionType, allocator: Allocator) void {
        var slow: ?*SessionType = self;
        var fast: ?*SessionType = self;
        var meeting: ?*SessionType = null;
        while (fast) |node| {
            const one = nextNode(node) orelse break;
            const two = nextNode(one) orelse break;
            slow = nextNode(slow.?);
            fast = two;
            if (slow.? == fast) {
                meeting = fast;
                break;
            }
        }

        if (meeting) |collision| {
            var entry = self;
            var cycle_node = collision;
            while (entry != cycle_node) {
                entry = nextNode(entry).?;
                cycle_node = nextNode(cycle_node).?;
            }
            var tail = entry;
            while (nextNode(tail).? != entry) tail = nextNode(tail).?;
            tail.?.* = .end;
        }

        var current = nextNode(self);
        self.* = .end;
        while (current) |owned_node| {
            const next = nextNode(owned_node);
            owned_node.* = .end;
            allocator.destroy(owned_node);
            current = next;
        }
    }

    pub fn isDual(self: SessionType, self_role: []const u8, other: SessionType, other_role: []const u8, store: *Store) bool {
        return switch (self) {
            .send => |s| if (other == .receive) {
                return std.mem.eql(u8, s.dest, other_role) and
                       std.mem.eql(u8, other.receive.src, self_role) and
                       std.mem.eql(u8, s.label, other.receive.label) and
                       s.ty == other.receive.ty and
                       s.next.isDual(self_role, other.receive.next.*, other_role, store);
            } else false,
            .receive => |r| if (other == .send) {
                return std.mem.eql(u8, r.src, other_role) and
                       std.mem.eql(u8, other.send.dest, self_role) and
                       std.mem.eql(u8, r.label, other.send.label) and
                       r.ty == other.send.ty and
                       r.next.isDual(self_role, other.send.next.*, other_role, store);
            } else false,
            .end => other == .end,
        };
    }
};

pub const GlobalProtocol = struct {
    from: []const u8,
    to: []const u8,
    label: []const u8,
    ty: Id,
    next: ?*GlobalProtocol,

    /// Releases the owned suffix iteratively. A malformed cycle is cut first,
    /// so cleanup remains finite and never attempts to destroy the root node.
    pub fn deinit(self: *GlobalProtocol, allocator: Allocator) void {
        var slow: ?*GlobalProtocol = self;
        var fast: ?*GlobalProtocol = self;
        var meeting: ?*GlobalProtocol = null;
        while (fast) |node| {
            const one = node.next orelse break;
            const two = one.next orelse break;
            slow = slow.?.next;
            fast = two;
            if (slow.? == fast) {
                meeting = fast;
                break;
            }
        }

        if (meeting) |collision| {
            var entry = self;
            var cycle_node = collision;
            while (entry != cycle_node) {
                entry = entry.next.?;
                cycle_node = cycle_node.next.?;
            }
            var tail = entry;
            while (tail.next.? != entry) tail = tail.next.?;
            tail.next = null;
        }

        var current = self.next;
        self.next = null;
        while (current) |owned_node| {
            const next = owned_node.next;
            owned_node.next = null;
            allocator.destroy(owned_node);
            current = next;
        }
    }

    /// Defensive recursion budget for this linear prototype. Explicit MPST
    /// recursion must use a separate mu/var representation, not deeper chains.
    pub const max_projection_steps: usize = 512;
    pub const ProjectError = error{ RoleNotInProtocol, CyclicProtocol, ProtocolTooDeep };

    fn validateAcyclic(self: *const GlobalProtocol) ProjectError!void {
        var slow: ?*const GlobalProtocol = self;
        var fast: ?*const GlobalProtocol = self;
        while (fast) |node| {
            const one = node.next orelse return;
            const two = one.next orelse return;
            slow = slow.?.next;
            fast = two;
            if (slow.? == fast) return error.CyclicProtocol;
        }
    }

    fn containsRole(self: *const GlobalProtocol, role: []const u8) bool {
        var current: ?*const GlobalProtocol = self;
        while (current) |node| : (current = node.next) {
            if (std.mem.eql(u8, node.from, role) or std.mem.eql(u8, node.to, role)) {
                return true;
            }
        }
        return false;
    }

    /// Project only a role that occurs somewhere in the complete protocol.
    /// Absence is an error, never silently interpreted as an empty session.
    pub fn project(self: *const GlobalProtocol, role: []const u8, allocator: Allocator) (ProjectError || Allocator.Error)!SessionType {
        try self.validateAcyclic();
        if (!self.containsRole(role)) return ProjectError.RoleNotInProtocol;
        return self.projectKnownRole(role, allocator, 0);
    }

    fn projectKnownRole(self: *const GlobalProtocol, role: []const u8, allocator: Allocator, depth: usize) (ProjectError || Allocator.Error)!SessionType {
        if (depth >= max_projection_steps) return error.ProtocolTooDeep;
        if (std.mem.eql(u8, self.from, role)) {
            var next_st = if (self.next) |n|
                try n.projectKnownRole(role, allocator, depth + 1)
            else
                SessionType.end;
            errdefer next_st.deinit(allocator);
            const ptr = try allocator.create(SessionType);
            ptr.* = next_st;
            return .{ .send = .{ .dest = self.to, .label = self.label, .ty = self.ty, .next = ptr } };
        } else if (std.mem.eql(u8, self.to, role)) {
            var next_st = if (self.next) |n|
                try n.projectKnownRole(role, allocator, depth + 1)
            else
                SessionType.end;
            errdefer next_st.deinit(allocator);
            const ptr = try allocator.create(SessionType);
            ptr.* = next_st;
            return .{ .receive = .{ .src = self.from, .label = self.label, .ty = self.ty, .next = ptr } };
        } else if (self.next) |n| {
            return n.projectKnownRole(role, allocator, depth + 1);
        } else {
            return SessionType.end;
        }
    }
};


test "MPST projection rejects roles absent from the complete protocol" {
    const allocator = std.testing.allocator;
    const second = try allocator.create(GlobalProtocol);
    second.* = .{
        .from = "B",
        .to = "C",
        .label = "Next",
        .ty = 0,
        .next = null,
    };
    defer {
        second.deinit(allocator);
        allocator.destroy(second);
    }

    const first = GlobalProtocol{
        .from = "A",
        .to = "B",
        .label = "Start",
        .ty = 0,
        .next = second,
    };

    try std.testing.expectError(
        GlobalProtocol.ProjectError.RoleNotInProtocol,
        first.project("D", allocator),
    );

    var projected = try first.project("A", allocator);
    defer projected.deinit(allocator);
    try std.testing.expect(projected == .send);
    try std.testing.expectEqualStrings("B", projected.send.dest);
    try std.testing.expectEqualStrings("Start", projected.send.label);
    try std.testing.expect(projected.send.next.* == .end);
}

test "MPST projection keeps a role across later uninvolved protocol steps" {
    const allocator = std.testing.allocator;
    const second = try allocator.create(GlobalProtocol);
    second.* = .{
        .from = "B",
        .to = "C",
        .label = "Next",
        .ty = 0,
        .next = null,
    };
    defer {
        second.deinit(allocator);
        allocator.destroy(second);
    }

    const first = GlobalProtocol{
        .from = "A",
        .to = "B",
        .label = "Start",
        .ty = 0,
        .next = second,
    };

    var projected = try first.project("A", allocator);
    defer projected.deinit(allocator);
    try std.testing.expect(projected == .send);
    try std.testing.expect(projected.send.next.* == .end);
}


test "MPST projected continuation owns and frees nested endpoint nodes" {
    const allocator = std.testing.allocator;
    const second = try allocator.create(GlobalProtocol);
    second.* = .{
        .from = "B",
        .to = "C",
        .label = "Next",
        .ty = 0,
        .next = null,
    };
    defer {
        second.deinit(allocator);
        allocator.destroy(second);
    }

    const first = GlobalProtocol{
        .from = "A",
        .to = "B",
        .label = "Start",
        .ty = 0,
        .next = second,
    };

    var projected = try first.project("B", allocator);
    defer projected.deinit(allocator);
    try std.testing.expect(projected == .receive);
    try std.testing.expect(projected.receive.next.* == .send);
    try std.testing.expectEqualStrings("C", projected.receive.next.send.dest);
}


test "MPST global protocol deinit is idempotent for owned suffixes" {
    const allocator = std.testing.allocator;
    const second = try allocator.create(GlobalProtocol);
    second.* = .{
        .from = "B",
        .to = "C",
        .label = "Next",
        .ty = 0,
        .next = null,
    };
    var first = GlobalProtocol{
        .from = "A",
        .to = "B",
        .label = "Start",
        .ty = 0,
        .next = second,
    };

    first.deinit(allocator);
    try std.testing.expect(first.next == null);
    first.deinit(allocator);
    try std.testing.expect(first.next == null);
}


test "MPST projection rejects cyclic global protocols and deinit cuts the cycle" {
    const allocator = std.testing.allocator;
    var first = GlobalProtocol{
        .from = "A",
        .to = "B",
        .label = "Start",
        .ty = 0,
        .next = null,
    };
    const second = try allocator.create(GlobalProtocol);
    second.* = .{
        .from = "B",
        .to = "C",
        .label = "Next",
        .ty = 0,
        .next = &first,
    };
    first.next = second;

    try std.testing.expectError(
        GlobalProtocol.ProjectError.CyclicProtocol,
        first.project("A", allocator),
    );

    first.deinit(allocator);
    try std.testing.expect(first.next == null);
    first.deinit(allocator);
    try std.testing.expect(first.next == null);
}


test "MPST SessionType deinit handles deep continuations without recursion" {
    const allocator = std.testing.allocator;
    var root = SessionType.end;
    var tail: ?*SessionType = null;
    for (0..10_000) |_| {
        const node = try allocator.create(SessionType);
        node.* = .{ .send = .{
            .dest = "B",
            .label = "Next",
            .ty = 0,
            .next = undefined,
        } };
        if (root == .end) {
            root = .{ .send = .{
                .dest = "B",
                .label = "Next",
                .ty = 0,
                .next = node,
            } };
        } else {
            tail.?.send.next = node;
        }
        tail = node;
    }
    tail.* = .end;
    root.deinit(allocator);
    try std.testing.expect(root == .end);
    root.deinit(allocator);
}

test "MPST SessionType deinit cuts malformed continuation cycles" {
    const allocator = std.testing.allocator;
    const first = try allocator.create(SessionType);
    const second = try allocator.create(SessionType);
    first.* = .{ .send = .{
        .dest = "B",
        .label = "A",
        .ty = 0,
        .next = second,
    } };
    second.* = .{ .receive = .{
        .src = "B",
        .label = "B",
        .ty = 0,
        .next = first,
    } };
    var root = SessionType{ .send = .{
        .dest = "B",
        .label = "Root",
        .ty = 0,
        .next = first,
    } };

    root.deinit(allocator);
    try std.testing.expect(root == .end);
    root.deinit(allocator);
}


test "MPST projection rejects excessive linear protocol depth explicitly" {
    const allocator = std.testing.allocator;
    var root = GlobalProtocol{
        .from = "A",
        .to = "B",
        .label = "Start",
        .ty = 0,
        .next = null,
    };
    var tail: *GlobalProtocol = &root;
    for (0..GlobalProtocol.max_projection_steps) |_| {
        const node = try allocator.create(GlobalProtocol);
        node.* = .{
            .from = "B",
            .to = "C",
            .label = "Continue",
            .ty = 0,
            .next = null,
        };
        tail.next = node;
        tail = node;
    }
    defer root.deinit(allocator);

    try std.testing.expectError(
        GlobalProtocol.ProjectError.ProtocolTooDeep,
        root.project("A", allocator),
    );
}
