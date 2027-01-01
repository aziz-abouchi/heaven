const std = @import("std");
const Allocator = std.mem.Allocator;
const platform = @import("platform");

pub const TaskState = enum { pending, running, done, failed };

pub const GreenTask = struct {
    id: u32,
    expression: []const u8,
    result: ?[]const u8,
    state: TaskState,
    thread: ?platform.Thread,
};

pub const Hook = struct {
    event: []const u8,
    agent_expr: []const u8,
};

pub const GreenScheduler = struct {
    allocator: Allocator,
    tasks: std.ArrayListUnmanaged(GreenTask),
    hooks: std.ArrayListUnmanaged(Hook),
    next_id: u32,
    ids_exhausted: bool,
    eval_fn: ?*const fn ([]const u8, Allocator) ?[]const u8,

    pub fn init(allocator: Allocator) GreenScheduler {
        return .{
            .allocator = allocator,
            .tasks = .{},
            .hooks = .{},
            .next_id = 1,
            .ids_exhausted = false,
            .eval_fn = null,
        };
    }

    pub fn deinit(self: *GreenScheduler) void {
        for (self.tasks.items) |*t| {
            if (t.result) |r| self.allocator.free(r);
            self.allocator.free(t.expression);
        }
        self.tasks.deinit(self.allocator);
        for (self.hooks.items) |h| {
            self.allocator.free(h.event);
            self.allocator.free(h.agent_expr);
        }
        self.hooks.deinit(self.allocator);
    }

    pub fn registerHook(self: *GreenScheduler, event: []const u8, agent_expr: []const u8) !void {
        const event_copy = try self.allocator.dupe(u8, event);
        errdefer self.allocator.free(event_copy);
        const agent_copy = try self.allocator.dupe(u8, agent_expr);
        errdefer self.allocator.free(agent_copy);
        try self.hooks.append(self.allocator, .{
            .event = event_copy,
            .agent_expr = agent_copy,
        });
    }

    pub fn fireEvent(self: *GreenScheduler, event: []const u8) !void {
        for (self.hooks.items) |h| {
            if (std.mem.eql(u8, h.event, event)) {
                // platform.dbg("[HOOK] Event '{s}' → spawning '{s}'\n", .{ event, h.agent_expr });
                _ = try self.spawn(h.agent_expr);
            }
        }
    }

    pub fn spawn(self: *GreenScheduler, expr: []const u8) !u32 {
        if (self.ids_exhausted or self.next_id == 0) return error.IdExhausted;
        const id = self.next_id;

        const expr_copy = try self.allocator.dupe(u8, expr);
        errdefer self.allocator.free(expr_copy);

        // Evaluate immediately (safe: sequential on main store)
        var result: ?[]const u8 = null;
        var state: TaskState = .failed;
        if (self.eval_fn) |ef| {
            if (ef(expr, self.allocator)) |res| {
                result = res;
                state = .done;
            }
        }
        errdefer if (result) |res| self.allocator.free(res);

        try self.tasks.append(self.allocator, .{
            .id = id,
            .expression = expr_copy,
            .result = result,
            .state = state,
            .thread = null,
        });

        // Publish the ID only after the task has been appended successfully.
        if (id == std.math.maxInt(u32)) {
            self.ids_exhausted = true;
        } else {
            self.next_id = id + 1;
        }
        return id;
    }

    pub fn getTask(self: *GreenScheduler, id: u32) ?*GreenTask {
        for (self.tasks.items) |*t| {
            if (t.id == id) return t;
        }
        return null;
    }

    pub fn await(self: *GreenScheduler, id: u32) ?[]const u8 {
        const task = self.getTask(id) orelse return null;
        if (task.thread) |t| {
            t.join();
            task.thread = null;
        }
        return task.result;
    }

    pub fn formatStatus(self: *GreenScheduler, allocator: Allocator) ![]u8 {
        var buf = std.ArrayListUnmanaged(u8){};
        const w = buf.writer(allocator);
        try w.writeAll("  \xe2\x95\x90\xe2\x95\x90\xe2\x95\x90 Green Threads \xe2\x95\x90\xe2\x95\x90\xe2\x95\x90\n");

        var running: u32 = 0;
        var done: u32 = 0;
        var failed: u32 = 0;

        for (self.tasks.items) |t| {
            const status_icon: []const u8 = switch (t.state) {
                .pending => "\xe2\x8f\xb3", // ⏳
                .running => "\xf0\x9f\x94\x84", // 🔄
                .done => "\xe2\x9c\x93", // ✓
                .failed => "\xe2\x9c\x97", // ✗
            };
            const result_str = t.result orelse "(...)";
            const short_expr = if (t.expression.len > 30) t.expression[0..30] else t.expression;
            try std.fmt.format(w, "  GT-{d} {s} {s}", .{ t.id, status_icon, short_expr });
            if (t.state == .done) {
                const short_result = if (result_str.len > 30) result_str[0..30] else result_str;
                try std.fmt.format(w, " \xe2\x86\x92 {s}", .{short_result});
            }
            try w.writeAll("\n");

            switch (t.state) {
                .running => running += 1,
                .done => done += 1,
                .failed => failed += 1,
                else => {},
            }
        }
        try std.fmt.format(w, "\n  Total: {d} | Running: {d} | Done: {d} | Failed: {d}\n", .{
            self.tasks.items.len, running, done, failed,
        });
        return buf.toOwnedSlice(allocator);
    }
};


test "green task IDs use the final value once then report exhaustion" {
    const allocator = std.testing.allocator;
    var scheduler = GreenScheduler.init(allocator);
    defer scheduler.deinit();

    scheduler.next_id = std.math.maxInt(u32);
    const final_id = try scheduler.spawn("last task");
    try std.testing.expectEqual(std.math.maxInt(u32), final_id);
    try std.testing.expect(scheduler.ids_exhausted);
    try std.testing.expectError(error.IdExhausted, scheduler.spawn("must not publish"));
    try std.testing.expectEqual(@as(usize, 1), scheduler.tasks.items.len);
    try std.testing.expectEqual(final_id, scheduler.tasks.items[0].id);
}
