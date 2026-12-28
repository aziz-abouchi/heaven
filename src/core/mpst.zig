const std = @import("std");
const Allocator = std.mem.Allocator;
const expr = @import("expr");
const Store = expr.Store;
const Id = expr.Id;

/// A projected session owns its linked continuation nodes, but borrows
/// endpoint/label byte slices and Core type IDs from the source protocol/store.
/// The backing strings and Store must outlive the projected SessionType.
/// deinit must use the allocator used by project/projectBounded.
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
            tail.* = .end;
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

    fn hasCycle(start: ?*SessionType) bool {
        var slow = start;
        var fast = start;
        while (fast) |node| {
            const one = nextNode(node) orelse return false;
            const two = nextNode(one) orelse return false;
            slow = nextNode(slow.?);
            fast = two;
            if (slow.? == fast) return true;
        }
        return false;
    }

    fn firstNext(value: SessionType) ?*SessionType {
        return switch (value) {
            .send => |message| message.next,
            .receive => |message| message.next,
            .end => null,
        };
    }

    /// Checks duality iteratively. Malformed cyclic continuations are rejected;
    /// explicit recursive session types require a future mu/var representation.
    pub fn isDual(self: SessionType, self_role: []const u8, other: SessionType, other_role: []const u8, _store: *Store) bool {
        _ = _store; // Retained for API compatibility; structural duality needs no Store lookup.
        if (hasCycle(firstNext(self)) or hasCycle(firstNext(other))) return false;

        var left = self;
        var right = other;
        while (true) {
            switch (left) {
                .send => |send| {
                    if (right != .receive) return false;
                    const receive = right.receive;
                    if (!std.mem.eql(u8, send.dest, other_role) or
                        !std.mem.eql(u8, receive.src, self_role) or
                        !std.mem.eql(u8, send.label, receive.label) or
                        send.ty != receive.ty) return false;
                    left = send.next.*;
                    right = receive.next.*;
                },
                .receive => |receive| {
                    if (right != .send) return false;
                    const send = right.send;
                    if (!std.mem.eql(u8, receive.src, other_role) or
                        !std.mem.eql(u8, send.dest, self_role) or
                        !std.mem.eql(u8, receive.label, send.label) or
                        receive.ty != send.ty) return false;
                    left = receive.next.*;
                    right = send.next.*;
                },
                .end => return right == .end,
            }
        }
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
    /// The default budget bounds input work and output allocation.
    pub fn project(self: *const GlobalProtocol, role: []const u8, allocator: Allocator) (ProjectError || Allocator.Error)!SessionType {
        return self.projectBounded(role, allocator, max_projection_steps);
    }

    /// Iterative projection with a caller-selected protocol-step budget.
    /// No call-stack growth depends on protocol length. The budget counts all
    /// global interactions, including those that do not involve this role.
    pub fn projectBounded(
        self: *const GlobalProtocol,
        role: []const u8,
        allocator: Allocator,
        max_steps: usize,
    ) (ProjectError || Allocator.Error)!SessionType {
        try self.validateAcyclic();
        if (!self.containsRole(role)) return ProjectError.RoleNotInProtocol;

        var actions: std.ArrayListUnmanaged(*const GlobalProtocol) = .{};
        defer actions.deinit(allocator);

        var current: ?*const GlobalProtocol = self;
        var steps: usize = 0;
        while (current) |node| : (current = node.next) {
            if (steps >= max_steps) return error.ProtocolTooDeep;
            steps += 1;
            if (std.mem.eql(u8, node.from, role) or std.mem.eql(u8, node.to, role)) {
                try actions.append(allocator, node);
            }
        }

        var result = SessionType.end;
        errdefer result.deinit(allocator);
        var index = actions.items.len;
        while (index > 0) {
            index -= 1;
            const action = actions.items[index];
            const next = try allocator.create(SessionType);
            next.* = result;
            if (std.mem.eql(u8, action.from, role)) {
                result = .{ .send = .{
                    .dest = action.to,
                    .label = action.label,
                    .ty = action.ty,
                    .next = next,
                } };
            } else {
                result = .{ .receive = .{
                    .src = action.from,
                    .label = action.label,
                    .ty = action.ty,
                    .next = next,
                } };
            }
        }
        return result;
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
    tail.?.* = .end;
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


test "MPST isDual handles deep continuations iteratively" {
    const allocator = std.testing.allocator;
    var left = SessionType.end;
    var right = SessionType.end;
    var left_tail: ?*SessionType = null;
    var right_tail: ?*SessionType = null;

    for (0..10_000) |_| {
        const left_node = try allocator.create(SessionType);
        left_node.* = .{ .send = .{
            .dest = "B",
            .label = "Next",
            .ty = 0,
            .next = undefined,
        } };
        const right_node = try allocator.create(SessionType);
        right_node.* = .{ .receive = .{
            .src = "A",
            .label = "Next",
            .ty = 0,
            .next = undefined,
        } };

        if (left == .end) {
            left = .{ .send = .{
                .dest = "B",
                .label = "Next",
                .ty = 0,
                .next = left_node,
            } };
            right = .{ .receive = .{
                .src = "A",
                .label = "Next",
                .ty = 0,
                .next = right_node,
            } };
        } else {
            left_tail.?.send.next = left_node;
            right_tail.?.receive.next = right_node;
        }
        left_tail = left_node;
        right_tail = right_node;
    }
    left_tail.?.* = .end;
    right_tail.?.* = .end;
    defer left.deinit(allocator);
    defer right.deinit(allocator);

    var store = Store.init(allocator);
    defer store.deinit();
    try std.testing.expect(left.isDual("A", right, "B", &store));
}

test "MPST isDual rejects cyclic malformed continuations" {
    const allocator = std.testing.allocator;
    const left_a = try allocator.create(SessionType);
    const left_b = try allocator.create(SessionType);
    left_a.* = .{ .send = .{ .dest = "B", .label = "Loop", .ty = 0, .next = left_b } };
    left_b.* = .{ .send = .{ .dest = "B", .label = "Loop", .ty = 0, .next = left_a } };

    const right_a = try allocator.create(SessionType);
    const right_b = try allocator.create(SessionType);
    right_a.* = .{ .receive = .{ .src = "A", .label = "Loop", .ty = 0, .next = right_b } };
    right_b.* = .{ .receive = .{ .src = "A", .label = "Loop", .ty = 0, .next = right_a } };

    var left = SessionType{ .send = .{ .dest = "B", .label = "Root", .ty = 0, .next = left_a } };
    var right = SessionType{ .receive = .{ .src = "A", .label = "Root", .ty = 0, .next = right_a } };
    defer left.deinit(allocator);
    defer right.deinit(allocator);

    var store = Store.init(allocator);
    defer store.deinit();
    try std.testing.expect(!left.isDual("A", right, "B", &store));
}


test "MPST bounded iterative projection handles long protocols within budget" {
    const allocator = std.testing.allocator;
    var root = GlobalProtocol{
        .from = "A",
        .to = "B",
        .label = "Start",
        .ty = 0,
        .next = null,
    };
    var tail: *GlobalProtocol = &root;
    for (0..10_000) |_| {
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

    var projected = try root.projectBounded("A", allocator, 10_001);
    defer projected.deinit(allocator);
    try std.testing.expect(projected == .send);
    try std.testing.expectEqualStrings("Start", projected.send.label);
    try std.testing.expect(projected.send.next.* == .end);
}
