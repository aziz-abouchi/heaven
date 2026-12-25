// ═══════════════════════════════════════════════════════════════════════════════
// Heaven Knowledge — TripleStore (Global RDF Storage)
// ═══════════════════════════════════════════════════════════════════════════════
// 
// Stocke les triplets RDF parsés depuis les fichiers .ttl
// Accessible globalement via le runtime Heaven.
//
// ═══════════════════════════════════════════════════════════════════════════════

const std = @import("std");
const turtle = @import("turtle_parser");

pub const TripleStore = struct {
    allocator: std.mem.Allocator,
    triples: std.ArrayListUnmanaged(turtle.Triple),
    prefixes: std.StringHashMap([]const u8),
    next_document_id: u64 = 0,
    
    pub fn init(allocator: std.mem.Allocator) TripleStore {
        return .{
            .allocator = allocator,
            .triples = std.ArrayListUnmanaged(turtle.Triple){},
            .prefixes = std.StringHashMap([]const u8).init(allocator),
        };
    }
    
    pub fn deinit(self: *TripleStore) void {
        // Libérer tous les triplets
        for (self.triples.items) |triple| {
            triple.deinit(self.allocator);
        }
        self.triples.deinit(self.allocator);
        
        // Libérer les préfixes
        var it = self.prefixes.iterator();
        while (it.next()) |entry| {
            self.allocator.free(entry.key_ptr.*);
            self.allocator.free(entry.value_ptr.*);
        }
        self.prefixes.deinit();
    }
    
    /// Ajoute des triplets parsés depuis un document Turtle
    pub fn addTurtle(self: *TripleStore, input: []const u8) !usize {
        const new_triples = try turtle.parseTurtle(self.allocator, input);
        errdefer {
            for (new_triples) |item| item.deinit(self.allocator);
            self.allocator.free(new_triples);
        }

        // Blank-node labels are local to one parsed document. Namespace them
        // before storing so independently loaded documents cannot alias.
        if (self.next_document_id == std.math.maxInt(u64)) return error.DocumentIdOverflow;
        for (new_triples) |*item| {
            try scopeBlankNodeTerm(self.allocator, &item.subject, self.next_document_id);
            try scopeBlankNodeTerm(self.allocator, &item.predicate, self.next_document_id);
            try scopeBlankNodeTerm(self.allocator, &item.object, self.next_document_id);
        }

        // Reserve before transferring ownership. After this succeeds, appends
        // cannot fail, so the import is all-or-nothing on allocation failure.
        try self.triples.ensureTotalCapacity(self.allocator, self.triples.items.len + new_triples.len);
        const added = new_triples.len;
        for (new_triples) |item| {
            self.triples.appendAssumeCapacity(item);
        }
        self.allocator.free(new_triples);
        self.next_document_id += 1;
        return added;
    }
    
    /// Requête simple : trouver tous les triplets avec un sujet donné
    pub fn queryBySubject(self: *TripleStore, subject_iri: []const u8) ![]turtle.Triple {
        var results = std.ArrayListUnmanaged(turtle.Triple){};
        errdefer results.deinit(self.allocator);
        
        for (self.triples.items) |triple| {
            switch (triple.subject) {
                .iri => |iri| {
                    if (std.mem.eql(u8, iri, subject_iri)) {
                        try results.append(self.allocator, triple);
                    }
                },
                else => {},
            }
        }
        
        return results.toOwnedSlice(self.allocator);
    }
    
    /// Requête simple : trouver tous les triplets avec un prédicat donné
    pub fn queryByPredicate(self: *TripleStore, predicate_iri: []const u8) ![]turtle.Triple {
        var results = std.ArrayListUnmanaged(turtle.Triple){};
        errdefer results.deinit(self.allocator);
        
        for (self.triples.items) |triple| {
            switch (triple.predicate) {
                .iri => |iri| {
                    if (std.mem.eql(u8, iri, predicate_iri)) {
                        try results.append(self.allocator, triple);
                    }
                },
                else => {},
            }
        }
        
        return results.toOwnedSlice(self.allocator);
    }
    
    /// Retourne le nombre total de triplets
    pub fn count(self: *TripleStore) usize {
        return self.triples.items.len;
    }
    
    /// Retourne tous les triplets (pour itération)
    pub fn getAll(self: *TripleStore) []const turtle.Triple {
        return self.triples.items;
    }
};

test "Turtle import transfers ownership and appends complete batches" {
    const allocator = std.testing.allocator;
    var store = TripleStore.init(allocator);
    defer store.deinit();

    const document =
        \\@prefix ex: <https://example.test/> .
        \\ex:alice ex:name "Alice" .
        \\ex:alice ex:age "42" .
    ;
    try std.testing.expectEqual(@as(usize, 2), try store.addTurtle(document));
    try std.testing.expectEqual(@as(usize, 2), store.count());
    try std.testing.expectEqual(@as(usize, 2), try store.addTurtle(document));
    try std.testing.expectEqual(@as(usize, 4), store.count());
}


fn scopeBlankNodeTerm(
    allocator: std.mem.Allocator,
    term: *turtle.Term,
    document_id: u64,
) !void {
    switch (term.*) {
        .blank_node => |label| {
            const scoped = try std.fmt.allocPrint(allocator, "store{d}__{s}", .{ document_id, label });
            allocator.free(label);
            term.* = .{ .blank_node = scoped };
        },
        else => {},
    }
}

test "TripleStore scopes blank nodes independently for each document import" {
    const allocator = std.testing.allocator;
    var store = TripleStore.init(allocator);
    defer store.deinit();

    const document =
        \\@prefix ex: <https://example.test/> .
        \\_:person ex:name "Anonymous" .
        \\_:person ex:age "42" .
    ;
    try std.testing.expectEqual(@as(usize, 2), try store.addTurtle(document));
    try std.testing.expectEqual(@as(usize, 2), try store.addTurtle(document));

    const triples = store.getAll();
    const first_scope = triples[0].subject.blank_node;
    try std.testing.expectEqualStrings(first_scope, triples[1].subject.blank_node);
    const second_scope = triples[2].subject.blank_node;
    try std.testing.expectEqualStrings(second_scope, triples[3].subject.blank_node);
    try std.testing.expect(!std.mem.eql(u8, first_scope, second_scope));
}
