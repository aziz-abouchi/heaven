const std = @import("std");

/// A bounded, caller-backed data stack.
///
/// This module never grows storage and never calls an allocator. The owner
/// reserves the backing region once; allocations are stable until rewind/reset.
/// It is suitable for compiler/runtime regions whose lifetime is nested.
pub const DataStack = struct {
    storage: []u8,
    top: usize = 0,
    peak: usize = 0,

    pub const Mark = struct {
        top: usize,
    };

    pub const AllocError = error{
        OutOfMemory,
        InvalidAlignment,
        InvalidMark,
    };

    pub fn init(storage: []u8) DataStack {
        return .{ .storage = storage };
    }

    pub fn mark(self: *const DataStack) Mark {
        return .{ .top = self.top };
    }

    /// Allocate a stable byte range. Alignment must be a non-zero power of two.
    /// A zero-byte request reserves one byte, giving it a unique address.
    pub fn alloc(self: *DataStack, size: usize, alignment: usize) AllocError![]u8 {
        if (alignment == 0 or (alignment & (alignment - 1)) != 0)
            return error.InvalidAlignment;

        const base = @intFromPtr(self.storage.ptr);
        const current = std.math.add(usize, base, self.top) catch
            return error.OutOfMemory;
        const padded = std.math.add(usize, current, alignment - 1) catch
            return error.OutOfMemory;
        const aligned = padded & ~(alignment - 1);
        const offset = aligned - base;
        const actual_size = @max(size, 1);
        const end = std.math.add(usize, offset, actual_size) catch
            return error.OutOfMemory;
        if (end > self.storage.len) return error.OutOfMemory;

        self.top = end;
        self.peak = @max(self.peak, end);
        return self.storage[offset..end];
    }

    /// Rewind to a previously captured mark. Marks beyond the current top are
    /// rejected, preventing accidental forward movement of the stack pointer.
    pub fn rewind(self: *DataStack, saved: Mark) AllocError!void {
        if (saved.top > self.top) return error.InvalidMark;
        self.top = saved.top;
    }

    pub fn reset(self: *DataStack) void {
        self.top = 0;
    }

    pub fn used(self: *const DataStack) usize {
        return self.top;
    }

    pub fn capacity(self: *const DataStack) usize {
        return self.storage.len;
    }

    pub fn peakUsed(self: *const DataStack) usize {
        return self.peak;
    }
};

test "data stack preserves earlier addresses while later values are allocated" {
    var backing: [256]u8 align(64) = undefined;
    var stack = DataStack.init(&backing);

    const first = try stack.alloc(3, 1);
    @memcpy(first, "abc");
    const first_address = @intFromPtr(first.ptr);

    const second = try stack.alloc(17, 16);
    try std.testing.expectEqual(@as(usize, 0), @intFromPtr(second.ptr) % 16);
    @memset(second, 0x5a);

    try std.testing.expectEqual(first_address, @intFromPtr(first.ptr));
    try std.testing.expectEqualStrings("abc", first);
    try std.testing.expectEqual(@as(usize, 33), stack.used());
    try std.testing.expectEqual(stack.used(), stack.peakUsed());
}

test "data stack rewinds nested regions without moving surviving data" {
    var backing: [128]u8 align(16) = undefined;
    var stack = DataStack.init(&backing);

    const outer = try stack.alloc(8, 8);
    @memset(outer, 0x2a);
    const outer_mark = stack.mark();
    _ = try stack.alloc(32, 16);
    const inner_mark = stack.mark();
    _ = try stack.alloc(16, 8);

    try stack.rewind(inner_mark);
    try std.testing.expectEqual(inner_mark.top, stack.used());
    try stack.rewind(outer_mark);
    try std.testing.expectEqual(outer_mark.top, stack.used());
    try std.testing.expectEqual(@as(u8, 0x2a), outer[0]);
}

test "data stack rejects invalid alignment and capacity overflow" {
    var backing: [16]u8 align(8) = undefined;
    var stack = DataStack.init(&backing);

    try std.testing.expectError(error.InvalidAlignment, stack.alloc(1, 3));
    try std.testing.expectError(error.OutOfMemory, stack.alloc(17, 1));
    try std.testing.expectEqual(@as(usize, 0), stack.used());
}

test "data stack rejects a mark ahead of its current top" {
    var backing: [32]u8 align(8) = undefined;
    var stack = DataStack.init(&backing);
    const future = DataStack.Mark{ .top = 1 };
    try std.testing.expectError(error.InvalidMark, stack.rewind(future));
}

test "data stack reset retains the high-water mark" {
    var backing: [64]u8 align(8) = undefined;
    var stack = DataStack.init(&backing);
    _ = try stack.alloc(24, 8);
    stack.reset();
    try std.testing.expectEqual(@as(usize, 0), stack.used());
    try std.testing.expectEqual(@as(usize, 24), stack.peakUsed());
}
