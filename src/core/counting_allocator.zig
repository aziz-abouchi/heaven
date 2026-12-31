//! Opt-in allocator accounting wrapper.
//!
//! Counts successful allocator requests and current/peak requested live bytes.
//! It deliberately does not infer copy volume or OS-resident memory.
const std = @import("std");

const Allocator = std.mem.Allocator;
const AtomicUsize = std.atomic.Value(usize);

pub const Snapshot = struct {
    allocation_count: usize,
    allocated_bytes: usize,
    live_bytes: usize,
    peak_live_bytes: usize,
    allocation_failures: usize,
};

pub const CountingAllocator = struct {
    child: Allocator,
    allocation_count: AtomicUsize = AtomicUsize.init(0),
    allocated_bytes: AtomicUsize = AtomicUsize.init(0),
    live_bytes: AtomicUsize = AtomicUsize.init(0),
    peak_live_bytes: AtomicUsize = AtomicUsize.init(0),
    allocation_failures: AtomicUsize = AtomicUsize.init(0),

    const Self = @This();

    const vtable = Allocator.VTable{
        .alloc = alloc,
        .resize = resize,
        .remap = remap,
        .free = free,
    };

    pub fn init(child: Allocator) Self {
        return .{ .child = child };
    }

    pub fn allocator(self: *Self) Allocator {
        return .{ .ptr = self, .vtable = &vtable };
    }

    pub fn snapshot(self: *const Self) Snapshot {
        return .{
            .allocation_count = self.allocation_count.load(.monotonic),
            .allocated_bytes = self.allocated_bytes.load(.monotonic),
            .live_bytes = self.live_bytes.load(.monotonic),
            .peak_live_bytes = self.peak_live_bytes.load(.monotonic),
            .allocation_failures = self.allocation_failures.load(.monotonic),
        };
    }

    fn saturatingAdd(counter: *AtomicUsize, amount: usize) usize {
        var current = counter.load(.monotonic);
        while (true) {
            const next = std.math.add(usize, current, amount) catch std.math.maxInt(usize);
            if (counter.cmpxchgWeak(current, next, .monotonic, .monotonic)) |observed| {
                current = observed;
            } else {
                return next;
            }
        }
    }

    fn saturatingSub(counter: *AtomicUsize, amount: usize) usize {
        var current = counter.load(.monotonic);
        while (true) {
            const next = if (amount > current) 0 else current - amount;
            if (counter.cmpxchgWeak(current, next, .monotonic, .monotonic)) |observed| {
                current = observed;
            } else {
                return next;
            }
        }
    }

    fn updatePeak(self: *Self, live: usize) void {
        var peak = self.peak_live_bytes.load(.monotonic);
        while (live > peak) {
            if (self.peak_live_bytes.cmpxchgWeak(peak, live, .monotonic, .monotonic)) |observed| {
                peak = observed;
            } else {
                return;
            }
        }
    }

    fn adjustLive(self: *Self, old_len: usize, new_len: usize) void {
        const live = if (new_len >= old_len)
            saturatingAdd(&self.live_bytes, new_len - old_len)
        else
            saturatingSub(&self.live_bytes, old_len - new_len);
        // Use the value returned by the atomic update. A concurrent free may
        // happen before this thread runs again; reloading live_bytes could miss
        // the transient high-water mark created by this allocation.
        self.updatePeak(live);
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
        const self: *Self = @ptrCast(@alignCast(ctx));
        const result = self.child.rawAlloc(len, alignment, ret_addr);
        if (result) |_| {
            _ = saturatingAdd(&self.allocation_count, 1);
            _ = saturatingAdd(&self.allocated_bytes, len);
            self.adjustLive(0, len);
        } else {
            _ = saturatingAdd(&self.allocation_failures, 1);
        }
        return result;
    }

    fn resize(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) bool {
        const self: *Self = @ptrCast(@alignCast(ctx));
        const ok = self.child.rawResize(memory, alignment, new_len, ret_addr);
        if (ok) self.adjustLive(memory.len, new_len);
        return ok;
    }

    fn remap(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
        const self: *Self = @ptrCast(@alignCast(ctx));
        const result = self.child.rawRemap(memory, alignment, new_len, ret_addr);
        if (result != null) self.adjustLive(memory.len, new_len);
        return result;
    }

    fn free(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
        const self: *Self = @ptrCast(@alignCast(ctx));
        self.child.rawFree(memory, alignment, ret_addr);
        _ = saturatingSub(&self.live_bytes, memory.len);
    }
};

test "counting allocator records allocations, resize and frees" {
    var tracker = CountingAllocator.init(std.testing.allocator);
    const alloc = tracker.allocator();

    var bytes = try alloc.alloc(u8, 16);
    try std.testing.expectEqual(@as(usize, 1), tracker.snapshot().allocation_count);
    try std.testing.expectEqual(@as(usize, 16), tracker.snapshot().allocated_bytes);
    try std.testing.expectEqual(@as(usize, 16), tracker.snapshot().live_bytes);
    try std.testing.expectEqual(@as(usize, 16), tracker.snapshot().peak_live_bytes);

    try std.testing.expect(alloc.rawResize(bytes, .fromByteUnits(1), 15, @returnAddress()));
    bytes.len = 15;
    try std.testing.expectEqual(@as(usize, 15), tracker.snapshot().live_bytes);
    try std.testing.expectEqual(@as(usize, 16), tracker.snapshot().peak_live_bytes);

    alloc.free(bytes);
    const after = tracker.snapshot();
    try std.testing.expectEqual(@as(usize, 0), after.live_bytes);
    try std.testing.expectEqual(@as(usize, 1), after.allocation_count);
    try std.testing.expectEqual(@as(usize, 16), after.allocated_bytes);
}

test "counting allocator saturating counters do not wrap" {
    var counter = AtomicUsize.init(std.math.maxInt(usize) - 1);
    _ = CountingAllocator.saturatingAdd(&counter, 4);
    try std.testing.expectEqual(std.math.maxInt(usize), counter.load(.monotonic));
    _ = CountingAllocator.saturatingSub(&counter, std.math.maxInt(usize));
    try std.testing.expectEqual(@as(usize, 0), counter.load(.monotonic));
}

fn allocateMany(allocator: Allocator) void {
    for (0..256) |index| {
        const size = index % 31 + 1;
        const bytes = allocator.alloc(u8, size) catch return;
        allocator.free(bytes);
    }
}

test "counting allocator counters are safe across concurrent callers" {
    var tracker = CountingAllocator.init(std.heap.page_allocator);
    const alloc = tracker.allocator();
    var threads: [4]std.Thread = undefined;
    for (&threads) |*thread| {
        thread.* = try std.Thread.spawn(.{}, allocateMany, .{alloc});
    }
    for (threads) |thread| thread.join();

    var expected_bytes: usize = 0;
    for (0..256) |index| expected_bytes += index % 31 + 1;
    const after = tracker.snapshot();
    try std.testing.expectEqual(@as(usize, 1024), after.allocation_count);
    try std.testing.expectEqual(expected_bytes * 4, after.allocated_bytes);
    try std.testing.expectEqual(@as(usize, 0), after.live_bytes);
    try std.testing.expectEqual(@as(usize, 0), after.allocation_failures);
}

test "counting allocator reports failed allocation requests" {
    var storage: [8]u8 = undefined;
    var fixed = std.heap.FixedBufferAllocator.init(&storage);
    var tracker = CountingAllocator.init(fixed.allocator());
    const alloc = tracker.allocator();
    try std.testing.expectError(error.OutOfMemory, alloc.alloc(u8, 64));
    try std.testing.expectEqual(@as(usize, 1), tracker.snapshot().allocation_failures);
    try std.testing.expectEqual(@as(usize, 0), tracker.snapshot().allocation_count);
    try std.testing.expectEqual(@as(usize, 0), tracker.snapshot().live_bytes);
}
