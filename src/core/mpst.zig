const std = @import("std");
const Allocator = std.mem.Allocator;
const expr = @import("expr");
const Store = expr.Store;
const Id = expr.Id;

pub const SessionType = union(enum) {
    send: struct { dest: []const u8, label: []const u8, ty: Id, next: *SessionType },
    receive: struct { src: []const u8, label: []const u8, ty: Id, next: *SessionType },
    end: void,
    
    pub fn deinit(self: *SessionType, allocator: Allocator) void {
        switch (self.*) {
            .send => |message| {
                message.next.deinit(allocator);
                allocator.destroy(message.next);
            },
            .receive => |message| {
                message.next.deinit(allocator);
                allocator.destroy(message.next);
            },
            .end => {},
        }
        self.* = .end;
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

    pub fn deinit(self: *GlobalProtocol, allocator: Allocator) void {
        const next = self.next orelse return;
        // Clear ownership before recursing so repeated deinit is harmless and
        // a nested cleanup cannot leave this node pointing at freed storage.
        self.next = null;
        next.deinit(allocator);
        allocator.destroy(next);
    }

    pub const ProjectError = error{RoleNotInProtocol};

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
        if (!self.containsRole(role)) return ProjectError.RoleNotInProtocol;
        return self.projectKnownRole(role, allocator);
    }

    fn projectKnownRole(self: *const GlobalProtocol, role: []const u8, allocator: Allocator) Allocator.Error!SessionType {
        if (std.mem.eql(u8, self.from, role)) {
            var next_st = if (self.next) |n|
                try n.projectKnownRole(role, allocator)
            else
                SessionType.end;
            errdefer next_st.deinit(allocator);
            const ptr = try allocator.create(SessionType);
            ptr.* = next_st;
            return .{ .send = .{ .dest = self.to, .label = self.label, .ty = self.ty, .next = ptr } };
        } else if (std.mem.eql(u8, self.to, role)) {
            var next_st = if (self.next) |n|
                try n.projectKnownRole(role, allocator)
            else
                SessionType.end;
            errdefer next_st.deinit(allocator);
            const ptr = try allocator.create(SessionType);
            ptr.* = next_st;
            return .{ .receive = .{ .src = self.from, .label = self.label, .ty = self.ty, .next = ptr } };
        } else if (self.next) |n| {
            return n.projectKnownRole(role, allocator);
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
