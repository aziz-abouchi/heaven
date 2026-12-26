const std = @import("std");
const swarm_runtime = @import("runtime/swarm/runtime.zig");
const proto = @import("scut/swarm/protocol_swarm.zig");

const SwarmRuntime = swarm_runtime.SwarmRuntime;

const SwarmTestHeaven = struct {
    allocator: std.mem.Allocator,

    pub fn eval(self: *SwarmTestHeaven, input: []const u8) ![]u8 {
        return self.allocator.dupe(u8, input);
    }

    pub fn simplify(self: *SwarmTestHeaven, input: []const u8) ![]u8 {
        return self.allocator.dupe(u8, input);
    }

    // Keep the fake aligned with every operation dispatched by tryResolve.
    // These branches are not exercised by the ownership tests below, but Zig
    // still type-checks the complete switch when the generic method is used.
    pub fn solve(self: *SwarmTestHeaven, input: []const u8, _: []const u8) ![]u8 {
        return self.allocator.dupe(u8, input);
    }

    pub fn derive(self: *SwarmTestHeaven, input: []const u8, _: []const u8) ![]u8 {
        return self.allocator.dupe(u8, input);
    }

    pub fn integrate(self: *SwarmTestHeaven, input: []const u8, _: []const u8) ![]u8 {
        return self.allocator.dupe(u8, input);
    }
};

test "tryResolve releases allocated result and task log buffers" {
    const allocator = std.testing.allocator;
    var swarm = SwarmRuntime.init(allocator, 9000);
    defer swarm.deinit();
    var heaven = SwarmTestHeaven{ .allocator = allocator };

    const task = try proto.SwarmTask.initChecked(.custom, 8000, "x + 1");
    const result = swarm.tryResolve(task, &heaven).?;
    try std.testing.expectEqualStrings("x + 1", result.getResult());
    try std.testing.expectEqual(@as(usize, 1), swarm.task_log.items.len);
}

test "tryResolve releases prove simplification intermediates" {
    const allocator = std.testing.allocator;
    var swarm = SwarmRuntime.init(allocator, 9000);
    defer swarm.deinit();
    var heaven = SwarmTestHeaven{ .allocator = allocator };

    const task = try proto.SwarmTask.initChecked(.prove, 8000, "x = x");
    const result = swarm.tryResolve(task, &heaven).?;
    try std.testing.expectEqualStrings(
        "✓ equality established by simplification (not kernel-certified)",
        result.getResult(),
    );
    try std.testing.expectEqual(@as(usize, 1), swarm.task_log.items.len);
    try std.testing.expectEqualStrings(result.getResult(), swarm.task_log.items[0].result.?);
}
