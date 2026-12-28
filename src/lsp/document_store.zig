const std = @import("std");

pub const Document = struct {
    text: []u8,
    version: i32,
};

pub const DocumentStore = struct {
    allocator: std.mem.Allocator,
    documents: std.StringHashMapUnmanaged(Document) = .{},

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
        const owned_uri = try self.allocator.dupe(u8, uri);
        errdefer self.allocator.free(owned_uri);
        const owned_text = try self.allocator.dupe(u8, text);
        errdefer self.allocator.free(owned_text);

        if (self.documents.getPtr(uri)) |existing| {
            self.allocator.free(existing.text);
            existing.text = owned_text;
            existing.version = version;
            self.allocator.free(owned_uri);
            return;
        }
        try self.documents.put(self.allocator, owned_uri, .{
            .text = owned_text,
            .version = version,
        });
    }

    pub fn change(self: *DocumentStore, uri: []const u8, text: []const u8, version: i32) !void {
        const document = self.documents.getPtr(uri) orelse return error.UnknownDocument;
        if (version <= document.version) return error.StaleVersion;

        const replacement = try self.allocator.dupe(u8, text);
        self.allocator.free(document.text);
        document.text = replacement;
        document.version = version;
    }

    pub fn get(self: *const DocumentStore, uri: []const u8) ?*const Document {
        return self.documents.getPtr(uri);
    }

    pub fn close(self: *DocumentStore, uri: []const u8) bool {
        const removed = self.documents.fetchRemove(uri) orelse return false;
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
