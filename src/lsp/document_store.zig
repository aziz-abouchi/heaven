const std = @import("std");

pub const MAX_DOCUMENT_COUNT: usize = 256;
pub const MAX_DOCUMENT_URI_BYTES: usize = 4096;
pub const MAX_DOCUMENT_BYTES: usize = 8 * 1024 * 1024;
pub const MAX_TOTAL_DOCUMENT_BYTES: usize = 32 * 1024 * 1024;
pub const MAX_CHANGE_BATCH_WORK_BYTES: usize = 64 * 1024 * 1024;

pub const Document = struct {
    text: []u8,
    version: i32,
};

pub const Position = struct {
    line: u32,
    character: u32,
};

pub const Range = struct {
    start: Position,
    end: Position,
};

fn utf8SequenceLength(byte: u8) usize {
    if (byte < 0x80) return 1;
    if (byte >= 0xC2 and byte <= 0xDF) return 2;
    if (byte >= 0xE0 and byte <= 0xEF) return 3;
    if (byte >= 0xF0 and byte <= 0xF4) return 4;
    return 1;
}

fn validUtf8Sequence(text: []const u8, index: usize, length: usize) bool {
    if (length == 1) return true;
    if (length > text.len - index) return false;
    var i: usize = 1;
    while (i < length) : (i += 1) {
        if ((text[index + i] & 0xC0) != 0x80) return false;
    }
    const first = text[index];
    const second = text[index + 1];
    if (first == 0xE0 and second < 0xA0) return false;
    if (first == 0xED and second >= 0xA0) return false;
    if (first == 0xF0 and second < 0x90) return false;
    if (first == 0xF4 and second >= 0x90) return false;
    return true;
}

/// Convert an LSP UTF-16 position to a UTF-8 byte offset.
/// Positions inside a surrogate pair or beyond a line are rejected.
pub fn byteOffsetAtPosition(text: []const u8, position: Position) !usize {
    var line: u32 = 0;
    var start: usize = 0;
    while (line < position.line) {
        const newline = std.mem.indexOfScalarPos(u8, text, start, '\n') orelse return error.InvalidPosition;
        start = newline + 1;
        line += 1;
    }

    var end = start;
    while (end < text.len and text[end] != '\n') : (end += 1) {}
    if (end > start and text[end - 1] == '\r') end -= 1;

    var index = start;
    var units: u32 = 0;
    while (index < end) {
        if (units == position.character) return index;
        const length = utf8SequenceLength(text[index]);
        const actual_length = if (validUtf8Sequence(text, index, length)) length else 1;
        const width: u32 = if (actual_length == 4) 2 else 1;
        if (position.character > units and position.character < units + width) return error.InvalidPosition;
        units += width;
        index += actual_length;
    }
    if (units == position.character) return end;
    return error.InvalidPosition;
}

pub const ContentChange = struct {
    range: ?Range,
    text: []const u8,
};

fn checkDocumentSize(size: usize) !void {
    if (size > MAX_DOCUMENT_BYTES) return error.DocumentTooLarge;
}

fn checkTotalSize(current_total: usize, old_size: usize, new_size: usize) !void {
    if (old_size > current_total) return error.InternalAccountingInvariant;
    const retained = current_total - old_size;
    if (retained > MAX_TOTAL_DOCUMENT_BYTES or new_size > MAX_TOTAL_DOCUMENT_BYTES - retained)
        return error.TotalDocumentBudgetExceeded;
}

const RangeEditPlan = struct {
    start: usize,
    end: usize,
    result_len: usize,
};

/// Resolve UTF-16 positions once, before allocating the replacement buffer.
/// Reusing this plan avoids rescanning the document for the same range.
fn planRangeEdit(source: []const u8, range: Range, replacement_text: []const u8) !RangeEditPlan {
    const start = try byteOffsetAtPosition(source, range.start);
    const end = try byteOffsetAtPosition(source, range.end);
    if (end < start) return error.InvalidRange;
    const retained = source.len - (end - start);
    if (replacement_text.len > std.math.maxInt(usize) - retained) return error.DocumentTooLarge;
    const result_len = retained + replacement_text.len;
    try checkDocumentSize(result_len);
    return .{ .start = start, .end = end, .result_len = result_len };
}

fn applyRangeToText(
    allocator: std.mem.Allocator,
    source: []const u8,
    plan: RangeEditPlan,
    replacement_text: []const u8,
) ![]u8 {
    const updated = try allocator.alloc(u8, plan.result_len);
    @memcpy(updated[0..plan.start], source[0..plan.start]);
    @memcpy(updated[plan.start .. plan.start + replacement_text.len], replacement_text);
    @memcpy(updated[plan.start + replacement_text.len ..], source[plan.end..]);
    return updated;
}

pub const DocumentStore = struct {
    allocator: std.mem.Allocator,
    documents: std.StringHashMapUnmanaged(Document) = .{},
    total_bytes: usize = 0,

    pub fn init(allocator: std.mem.Allocator) DocumentStore {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *DocumentStore) void {
        var it = self.documents.iterator();
        while (it.next()) |entry| {
            self.allocator.free(entry.key_ptr.*);
            self.allocator.free(entry.value_ptr.text);
        }
        self.documents.deinit(self.allocator);
    }

    pub fn open(self: *DocumentStore, uri: []const u8, text: []const u8, version: i32) !void {
        if (uri.len == 0 or uri.len > MAX_DOCUMENT_URI_BYTES) return error.InvalidDocumentUri;
        try checkDocumentSize(text.len);

        if (self.documents.contains(uri)) return error.DocumentAlreadyOpen;

        if (self.documents.count() >= MAX_DOCUMENT_COUNT) return error.TooManyDocuments;
        try checkTotalSize(self.total_bytes, 0, text.len);
        const owned_uri = try self.allocator.dupe(u8, uri);
        errdefer self.allocator.free(owned_uri);
        const owned_text = try self.allocator.dupe(u8, text);
        errdefer self.allocator.free(owned_text);
        try self.documents.put(self.allocator, owned_uri, .{
            .text = owned_text,
            .version = version,
        });
        self.total_bytes += owned_text.len;
    }

    pub fn change(self: *DocumentStore, uri: []const u8, text: []const u8, version: i32) !void {
        const document = self.documents.getPtr(uri) orelse return error.UnknownDocument;
        if (version <= document.version) return error.StaleVersion;
        try checkDocumentSize(text.len);
        try checkTotalSize(self.total_bytes, document.text.len, text.len);

        const replacement = try self.allocator.dupe(u8, text);
        self.total_bytes = self.total_bytes - document.text.len + replacement.len;
        self.allocator.free(document.text);
        document.text = replacement;
        document.version = version;
    }

    /// Apply an entire LSP contentChanges array atomically. Each change is
    /// interpreted against the result of the preceding change, as required by
    /// the LSP. A failure leaves both text and version untouched.
    pub fn changeMany(self: *DocumentStore, uri: []const u8, changes: []const ContentChange, version: i32) !void {
        return self.changeManyWithBudget(uri, changes, version, MAX_CHANGE_BATCH_WORK_BYTES);
    }

    /// The work budget bounds cumulative bytes copied while applying a batch.
    /// The initial snapshot and every intermediate result count toward it.
    fn changeManyWithBudget(
        self: *DocumentStore,
        uri: []const u8,
        changes: []const ContentChange,
        version: i32,
        work_budget: usize,
    ) !void {
        const document = self.documents.getPtr(uri) orelse return error.UnknownDocument;
        if (version <= document.version) return error.StaleVersion;
        if (changes.len == 0) return error.EmptyChanges;
        if (document.text.len > work_budget) return error.ChangeBatchWorkBudgetExceeded;

        var work_used = document.text.len;
        var working = try self.allocator.dupe(u8, document.text);
        errdefer self.allocator.free(working);
        for (changes) |change_item| {
            const edit_plan: ?RangeEditPlan = if (change_item.range) |range|
                try planRangeEdit(working, range, change_item.text)
            else
                null;
            const next_len = if (edit_plan) |plan| plan.result_len else blk: {
                try checkDocumentSize(change_item.text.len);
                break :blk change_item.text.len;
            };
            if (next_len > work_budget - work_used) return error.ChangeBatchWorkBudgetExceeded;
            work_used += next_len;

            const next = if (edit_plan) |plan|
                try applyRangeToText(self.allocator, working, plan, change_item.text)
            else
                try self.allocator.dupe(u8, change_item.text);
            self.allocator.free(working);
            working = next;
        }

        try checkTotalSize(self.total_bytes, document.text.len, working.len);
        self.total_bytes = self.total_bytes - document.text.len + working.len;
        self.allocator.free(document.text);
        document.text = working;
        document.version = version;
    }

    /// Apply one LSP range edit. The document is changed only after both
    /// positions and the replacement allocation have been validated.
    pub fn changeRange(self: *DocumentStore, uri: []const u8, range: Range, replacement_text: []const u8, version: i32) !void {
        const document = self.documents.getPtr(uri) orelse return error.UnknownDocument;
        if (version <= document.version) return error.StaleVersion;

        const start = try byteOffsetAtPosition(document.text, range.start);
        const end = try byteOffsetAtPosition(document.text, range.end);
        if (end < start) return error.InvalidRange;

        const removed = end - start;
        const retained = document.text.len - removed;
        if (replacement_text.len > std.math.maxInt(usize) - retained) return error.DocumentTooLarge;
        const new_len = retained + replacement_text.len;
        try checkDocumentSize(new_len);
        try checkTotalSize(self.total_bytes, document.text.len, new_len);
        const updated = try self.allocator.alloc(u8, new_len);
        @memcpy(updated[0..start], document.text[0..start]);
        @memcpy(updated[start .. start + replacement_text.len], replacement_text);
        @memcpy(updated[start + replacement_text.len ..], document.text[end..]);

        self.total_bytes = self.total_bytes - document.text.len + updated.len;
        self.allocator.free(document.text);
        document.text = updated;
        document.version = version;
    }

    pub fn get(self: *const DocumentStore, uri: []const u8) ?*const Document {
        return self.documents.getPtr(uri);
    }

    pub fn close(self: *DocumentStore, uri: []const u8) bool {
        const removed = self.documents.fetchRemove(uri) orelse return false;
        self.total_bytes -= removed.value.text.len;
        self.allocator.free(removed.key);
        self.allocator.free(removed.value.text);
        return true;
    }

    pub fn count(self: *const DocumentStore) usize {
        return self.documents.count();
    }
};

test "document store isolates documents by URI" {
    const allocator = std.testing.allocator;
    var store = DocumentStore.init(allocator);
    defer store.deinit();

    try store.open("file:///a.hvn", "a", 1);
    try store.open("file:///b.hvn", "b", 7);
    try std.testing.expectEqual(@as(usize, 2), store.count());
    try std.testing.expectEqualStrings("a", store.get("file:///a.hvn").?.text);
    try std.testing.expectEqualStrings("b", store.get("file:///b.hvn").?.text);
}

test "document store rejects duplicate opens without replacing document state" {
    const allocator = std.testing.allocator;
    var store = DocumentStore.init(allocator);
    defer store.deinit();

    try store.open("file:///duplicate.hvn", "original", 1);
    try std.testing.expectError(error.DocumentAlreadyOpen, store.open("file:///duplicate.hvn", "replacement", 2));
    try std.testing.expectEqualStrings("original", store.get("file:///duplicate.hvn").?.text);
    try std.testing.expectEqual(@as(i32, 1), store.get("file:///duplicate.hvn").?.version);
    try std.testing.expectEqual(@as(usize, 8), store.total_bytes);
}

test "document store rejects stale and unknown changes transactionally" {
    const allocator = std.testing.allocator;
    var store = DocumentStore.init(allocator);
    defer store.deinit();

    try store.open("file:///a.hvn", "initial", 3);
    try std.testing.expectError(error.StaleVersion, store.change("file:///a.hvn", "stale", 3));
    try std.testing.expectError(error.StaleVersion, store.change("file:///a.hvn", "older", 2));
    try std.testing.expectError(error.UnknownDocument, store.change("file:///missing.hvn", "x", 1));
    try std.testing.expectEqualStrings("initial", store.get("file:///a.hvn").?.text);
    try store.change("file:///a.hvn", "updated", 4);
    try std.testing.expectEqualStrings("updated", store.get("file:///a.hvn").?.text);
}

test "document store close releases one document and keeps others" {
    const allocator = std.testing.allocator;
    var store = DocumentStore.init(allocator);
    defer store.deinit();

    try store.open("file:///a.hvn", "a", 1);
    try store.open("file:///b.hvn", "b", 1);
    try std.testing.expect(store.close("file:///a.hvn"));
    try std.testing.expect(!store.close("file:///a.hvn"));
    try std.testing.expect(store.get("file:///a.hvn") == null);
    try std.testing.expectEqualStrings("b", store.get("file:///b.hvn").?.text);
    try std.testing.expectEqual(@as(usize, 1), store.count());
}

test "document store applies UTF-16 ranged edits with supplementary characters" {
    const allocator = std.testing.allocator;
    var store = DocumentStore.init(allocator);
    defer store.deinit();

    try store.open("file:///unicode.hvn", "a😀b", 1);
    try store.changeRange("file:///unicode.hvn", .{
        .start = .{ .line = 0, .character = 1 },
        .end = .{ .line = 0, .character = 3 },
    }, "x", 2);
    try std.testing.expectEqualStrings("axb", store.get("file:///unicode.hvn").?.text);
}

test "document store applies ranged edits across CRLF lines" {
    const allocator = std.testing.allocator;
    var store = DocumentStore.init(allocator);
    defer store.deinit();

    try store.open("file:///lines.hvn", "one\r\ntwo", 1);
    try store.changeRange("file:///lines.hvn", .{
        .start = .{ .line = 1, .character = 0 },
        .end = .{ .line = 1, .character = 3 },
    }, "second", 2);
    try std.testing.expectEqualStrings("one\r\nsecond", store.get("file:///lines.hvn").?.text);
}

test "document store rejects invalid ranges without changing document" {
    const allocator = std.testing.allocator;
    var store = DocumentStore.init(allocator);
    defer store.deinit();

    try store.open("file:///invalid.hvn", "a😀b", 1);
    try std.testing.expectError(error.InvalidPosition, store.changeRange("file:///invalid.hvn", .{
        .start = .{ .line = 0, .character = 2 },
        .end = .{ .line = 0, .character = 3 },
    }, "x", 2));
    try std.testing.expectError(error.InvalidRange, store.changeRange("file:///invalid.hvn", .{
        .start = .{ .line = 0, .character = 3 },
        .end = .{ .line = 0, .character = 1 },
    }, "x", 2));
    try std.testing.expectEqualStrings("a😀b", store.get("file:///invalid.hvn").?.text);
    try std.testing.expectEqual(@as(i32, 1), store.get("file:///invalid.hvn").?.version);
}

test "document store applies sequential content changes atomically" {
    const allocator = std.testing.allocator;
    var store = DocumentStore.init(allocator);
    defer store.deinit();

    try store.open("file:///batch.hvn", "abc", 1);
    const changes = [_]ContentChange{
        .{ .range = .{
            .start = .{ .line = 0, .character = 1 },
            .end = .{ .line = 0, .character = 2 },
        }, .text = "XY" },
        .{ .range = .{
            .start = .{ .line = 0, .character = 3 },
            .end = .{ .line = 0, .character = 4 },
        }, .text = "!" },
    };
    try store.changeMany("file:///batch.hvn", &changes, 2);
    try std.testing.expectEqualStrings("aXY!", store.get("file:///batch.hvn").?.text);
    try std.testing.expectEqual(@as(i32, 2), store.get("file:///batch.hvn").?.version);
}

test "document store rolls back a batch when a later content change is invalid" {
    const allocator = std.testing.allocator;
    var store = DocumentStore.init(allocator);
    defer store.deinit();

    try store.open("file:///rollback.hvn", "abc", 1);
    const changes = [_]ContentChange{
        .{ .range = .{
            .start = .{ .line = 0, .character = 1 },
            .end = .{ .line = 0, .character = 2 },
        }, .text = "X" },
        .{ .range = .{
            .start = .{ .line = 8, .character = 0 },
            .end = .{ .line = 8, .character = 0 },
        }, .text = "!" },
    };
    try std.testing.expectError(error.InvalidPosition, store.changeMany("file:///rollback.hvn", &changes, 2));
    try std.testing.expectEqualStrings("abc", store.get("file:///rollback.hvn").?.text);
    try std.testing.expectEqual(@as(i32, 1), store.get("file:///rollback.hvn").?.version);
}

test "range edit planning resolves UTF-16 offsets and final size once" {
    const source = "a😀bc";
    const range = Range{
        .start = .{ .line = 0, .character = 3 },
        .end = .{ .line = 0, .character = 4 },
    };
    const plan = try planRangeEdit(source, range, "XYZ");
    try std.testing.expectEqual(@as(usize, 5), plan.start);
    try std.testing.expectEqual(@as(usize, 6), plan.end);
    try std.testing.expectEqual(@as(usize, 9), plan.result_len);
    const updated = try applyRangeToText(std.testing.allocator, source, plan, "XYZ");
    defer std.testing.allocator.free(updated);
    try std.testing.expectEqualStrings("a😀XYZc", updated);
}

test "document store rejects change batches exceeding cumulative copy budget transactionally" {
    const allocator = std.testing.allocator;
    var store = DocumentStore.init(allocator);
    defer store.deinit();

    try store.open("file:///budget.hvn", "abc", 1);
    const changes = [_]ContentChange{
        .{ .range = null, .text = "1234" },
        .{ .range = null, .text = "5678" },
    };
    try std.testing.expectError(
        error.ChangeBatchWorkBudgetExceeded,
        store.changeManyWithBudget("file:///budget.hvn", &changes, 2, 10),
    );
    try std.testing.expectEqualStrings("abc", store.get("file:///budget.hvn").?.text);
    try std.testing.expectEqual(@as(i32, 1), store.get("file:///budget.hvn").?.version);
    try std.testing.expectEqual(@as(usize, 3), store.total_bytes);
}

test "document store supports insertion and rejects positions beyond document" {
    const allocator = std.testing.allocator;
    var store = DocumentStore.init(allocator);
    defer store.deinit();

    try store.open("file:///insert.hvn", "ab\ncd", 1);
    try store.changeRange("file:///insert.hvn", .{
        .start = .{ .line = 1, .character = 1 },
        .end = .{ .line = 1, .character = 1 },
    }, "X", 2);
    try std.testing.expectEqualStrings("ab\ncXd", store.get("file:///insert.hvn").?.text);

    try std.testing.expectError(error.InvalidPosition, store.changeRange("file:///insert.hvn", .{
        .start = .{ .line = 9, .character = 0 },
        .end = .{ .line = 9, .character = 0 },
    }, "!", 3));
    try std.testing.expectEqualStrings("ab\ncXd", store.get("file:///insert.hvn").?.text);
    try std.testing.expectEqual(@as(i32, 2), store.get("file:///insert.hvn").?.version);
}

test "document store enforces document count URI and byte budgets" {
    const allocator = std.testing.allocator;
    var store = DocumentStore.init(allocator);
    defer store.deinit();

    const oversized_uri = try allocator.alloc(u8, MAX_DOCUMENT_URI_BYTES + 1);
    defer allocator.free(oversized_uri);
    @memset(oversized_uri, 'u');
    try std.testing.expectError(error.InvalidDocumentUri, store.open(oversized_uri, "", 1));

    const oversized_text = try allocator.alloc(u8, MAX_DOCUMENT_BYTES + 1);
    defer allocator.free(oversized_text);
    @memset(oversized_text, 'x');
    try std.testing.expectError(error.DocumentTooLarge, store.open("file:///large.hvn", oversized_text, 1));

    var i: usize = 0;
    while (i < MAX_DOCUMENT_COUNT) : (i += 1) {
        const uri = try std.fmt.allocPrint(allocator, "file:///{d}.hvn", .{i});
        defer allocator.free(uri);
        try store.open(uri, "", 1);
    }
    try std.testing.expectError(error.TooManyDocuments, store.open("file:///overflow.hvn", "", 1));
    try std.testing.expectEqual(MAX_DOCUMENT_COUNT, store.count());
    try std.testing.expectEqual(@as(usize, 0), store.total_bytes);
}

test "document store accounts replacements edits and closes against global byte budget" {
    const allocator = std.testing.allocator;
    var store = DocumentStore.init(allocator);
    defer store.deinit();

    const full = try allocator.alloc(u8, MAX_DOCUMENT_BYTES);
    defer allocator.free(full);
    @memset(full, 'x');
    try store.open("file:///a.hvn", full, 1);
    try store.open("file:///b.hvn", full, 1);
    try store.open("file:///c.hvn", full, 1);
    try store.open("file:///d.hvn", full, 1);
    try std.testing.expectEqual(MAX_TOTAL_DOCUMENT_BYTES, store.total_bytes);
    try std.testing.expectError(error.TotalDocumentBudgetExceeded, store.open("file:///e.hvn", "x", 1));
    try std.testing.expect(store.close("file:///b.hvn"));
    try std.testing.expectEqual(3 * MAX_DOCUMENT_BYTES, store.total_bytes);
    try store.change("file:///a.hvn", "xx", 2);
    try std.testing.expectEqual(2 * MAX_DOCUMENT_BYTES + 2, store.total_bytes);
    try store.change("file:///a.hvn", "updated", 3);
    try std.testing.expectEqual(2 * MAX_DOCUMENT_BYTES + 7, store.total_bytes);
}
