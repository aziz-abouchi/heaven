const std = @import("std");
const turtle = @import("turtle_parser");
const triple = @import("triple");

/// Conversion volontairement sans allocation : les slices du résultat
/// empruntent la mémoire des termes Turtle source. Le document source doit
/// rester vivant tant que le Triple converti est utilisé.
pub const ConvertError = error{
    BlankNodeScopeNotRepresentable,
    BlankNodeAsPredicate,
    CustomDatatypeNotPreserved,
    InvalidSourceId,
    LiteralAsPredicate,
};

const XSD = "http://www.w3.org/2001/XMLSchema#";

const assertion = @import("assertion");
const knowledge_store = @import("knowledge_store");

/// Parse and import one Turtle document into the owning KnowledgeStore.
/// Blank-node labels are scoped by source_id and revision; the Store takes
/// ownership of every resulting string during the atomic batch insertion.
pub fn importTurtle(
    allocator: std.mem.Allocator,
    destination: *knowledge_store.Store,
    document: []const u8,
    source_id: []const u8,
    revision: ?[]const u8,
) ![]usize {
    const parsed = try turtle.parseTurtle(allocator, document);
    defer {
        for (parsed) |item| item.deinit(allocator);
        allocator.free(parsed);
    }

    const assertions = try allocator.alloc(assertion.Assertion, parsed.len);
    defer allocator.free(assertions);

    for (parsed, 0..) |item, index| {
        assertions[index] = .{
            .triple = try convertInDocument(item, source_id, revision),
            .status = .imported,
            .provenance = .{
                .source = .rdf,
                .source_id = source_id,
                .revision = revision,
            },
        };
    }

    return destination.addOwnedBatch(assertions);
}

test "Turtle document imports as owned assertions with RDF provenance" {
    const allocator = std.testing.allocator;
    var destination = knowledge_store.Store.init(allocator);
    defer destination.deinit();

    const document =
        \\@prefix ex: <https://example.test/> .
        \\ex:alice ex:name "Alice" .
        \\ex:alice ex:age "42"^^<https://example.test/types/Age> .
    ;
    const indices = try importTurtle(allocator, &destination, document, "people.ttl", "rev-2");
    defer allocator.free(indices);

    try std.testing.expectEqual(@as(usize, 2), destination.count());
    const first = destination.get(indices[0]) orelse return error.TestExpectedEqual;
    try std.testing.expectEqual(assertion.Status.imported, first.status);
    try std.testing.expectEqual(assertion.SourceKind.rdf, first.provenance.source);
    try std.testing.expectEqualStrings("people.ttl", first.provenance.source_id.?);
    try std.testing.expectEqualStrings("rev-2", first.provenance.revision.?);
    const second = destination.get(indices[1]) orelse return error.TestExpectedEqual;
    try std.testing.expectEqualStrings(
        "https://example.test/types/Age",
        second.triple.object.literal.datatype.?,
    );
}


fn convertTerm(term: turtle.Term, position: enum { subject, predicate, object }) ConvertError!triple.Node {
    return switch (term) {
        .iri => |iri| .{ .resource = .{ .uri = iri } },
        .blank_node => error.BlankNodeScopeNotRepresentable,
        .literal => |lit| blk: {
            if (position != .object) return error.LiteralAsPredicate;
            const datatype: ?[]const u8 = if (lit.lang != null)
                "http://www.w3.org/1999/02/22-rdf-syntax-ns#langString"
            else if (lit.datatype_iri) |iri|
                iri
            else switch (lit.datatype) {
                .string => XSD ++ "string",
                .integer => XSD ++ "integer",
                .decimal => XSD ++ "decimal",
                .boolean => XSD ++ "boolean",
                .custom => return error.CustomDatatypeNotPreserved,
            };
            break :blk .{ .literal = .{
                .lexical = lit.value,
                .datatype = datatype,
                .language = lit.lang,
            } };
        },
    };
}

/// Convert a term while assigning blank nodes an explicit document scope.
fn convertTermInDocument(
    term: turtle.Term,
    position: enum { subject, predicate, object },
    source_id: []const u8,
    revision: ?[]const u8,
) ConvertError!triple.Node {
    return switch (term) {
        .blank_node => |label| blk: {
            if (position == .predicate) return error.BlankNodeAsPredicate;
            break :blk .{ .resource = .{ .blank = .{
                .source_id = source_id,
                .revision = revision,
                .label = label,
            } } };
        },
        else => try convertTerm(term, position),
    };
}

/// Convert a complete Turtle triple with document-scoped blank-node identity.
/// The returned slices borrow from the document and scope arguments.
pub fn convertInDocument(
    value: turtle.Triple,
    source_id: []const u8,
    revision: ?[]const u8,
) ConvertError!triple.Triple {
    if (source_id.len == 0) return error.InvalidSourceId;
    return .{
        .subject = try convertTermInDocument(value.subject, .subject, source_id, revision),
        .predicate = try convertTermInDocument(value.predicate, .predicate, source_id, revision),
        .object = try convertTermInDocument(value.object, .object, source_id, revision),
    };
}

/// Convertit un triplet Turtle vers le modèle de connaissances typé.
/// Aucune donnée n'est copiée : voir la règle de durée de vie ci-dessus.
pub fn convert(value: turtle.Triple) ConvertError!triple.Triple {
    const subject = try convertTerm(value.subject, .subject);
    const predicate = try convertTerm(value.predicate, .predicate);
    const object = try convertTerm(value.object, .object);
    return .{
        .subject = subject,
        .predicate = predicate,
        .object = object,
    };
}

test "IRI and language literal conversion preserves lexical data" {
    const source = turtle.Triple{
        .subject = .{ .iri = "https://example.test/alice" },
        .predicate = .{ .iri = "https://example.test/name" },
        .object = .{ .literal = .{
            .value = "Alice",
            .datatype = .string,
            .lang = "fr",
        } },
    };
    const converted = try convert(source);
    try std.testing.expect(converted.subject.eql(.{ .resource = .{ .uri = "https://example.test/alice" } }));
    try std.testing.expect(converted.object.eql(.{ .literal = .{
        .lexical = "Alice",
        .datatype = "http://www.w3.org/1999/02/22-rdf-syntax-ns#langString",
        .language = "fr",
    } }));
}

test "blank node conversion is rejected rather than losing document scope" {
    const source = turtle.Triple{
        .subject = .{ .blank_node = "node1" },
        .predicate = .{ .iri = "https://example.test/name" },
        .object = .{ .literal = .{ .value = "Alice", .datatype = .string } },
    };
    try std.testing.expectError(error.BlankNodeScopeNotRepresentable, convert(source));
}

test "custom datatype IRI is preserved by conversion" {
    const source = turtle.Triple{
        .subject = .{ .iri = "https://example.test/alice" },
        .predicate = .{ .iri = "https://example.test/age" },
        .object = .{ .literal = .{
            .value = "42",
            .datatype = .custom,
            .datatype_iri = "https://example.test/types/age",
        } },
    };
    const converted = try convert(source);
    try std.testing.expect(converted.object.eql(.{ .literal = .{
        .lexical = "42",
        .datatype = "https://example.test/types/age",
    } }));
}

test "language literal maps to rdf langString" {
    const source = turtle.Triple{
        .subject = .{ .iri = "https://example.test/alice" },
        .predicate = .{ .iri = "https://example.test/name" },
        .object = .{ .literal = .{ .value = "Alice", .datatype = .string, .lang = "fr" } },
    };
    const converted = try convert(source);
    try std.testing.expect(converted.object.eql(.{ .literal = .{
        .lexical = "Alice",
        .datatype = "http://www.w3.org/1999/02/22-rdf-syntax-ns#langString",
        .language = "fr",
    } }));
}

test "blank nodes retain identity within a document and differ across scopes" {
    const allocator = std.testing.allocator;
    var destination = knowledge_store.Store.init(allocator);
    defer destination.deinit();

    const document =
        \\@prefix ex: <https://example.test/> .
        \\_:local ex:name "Anonymous" .
        \\_:local ex:age "42" .
    ;

    const first = try importTurtle(allocator, &destination, document, "people.ttl", "rev-1");
    defer allocator.free(first);
    const same_scope = destination.get(first[0]) orelse return error.TestExpectedEqual;
    const repeated_label = destination.get(first[1]) orelse return error.TestExpectedEqual;
    try std.testing.expect(same_scope.triple.subject.eql(repeated_label.triple.subject));

    const same_revision = try importTurtle(allocator, &destination, document, "people.ttl", "rev-1");
    defer allocator.free(same_revision);
    const same_source_again = destination.get(same_revision[0]) orelse return error.TestExpectedEqual;
    try std.testing.expect(same_scope.triple.subject.eql(same_source_again.triple.subject));

    const other_source = try importTurtle(allocator, &destination, document, "other.ttl", "rev-1");
    defer allocator.free(other_source);
    const other_document = destination.get(other_source[0]) orelse return error.TestExpectedEqual;
    try std.testing.expect(!same_scope.triple.subject.eql(other_document.triple.subject));

    const other_revision = try importTurtle(allocator, &destination, document, "people.ttl", "rev-2");
    defer allocator.free(other_revision);
    const revised_document = destination.get(other_revision[0]) orelse return error.TestExpectedEqual;
    try std.testing.expect(!same_scope.triple.subject.eql(revised_document.triple.subject));
}


test "document-scoped conversion rejects blank-node predicates" {
    const source = turtle.Triple{
        .subject = .{ .iri = "https://example.test/alice" },
        .predicate = .{ .blank_node = "not-an-iri" },
        .object = .{ .literal = .{ .value = "Alice", .datatype = .string } },
    };
    try std.testing.expectError(
        error.BlankNodeAsPredicate,
        convertInDocument(source, "people.ttl", "rev-1"),
    );
}

test "document-scoped conversion rejects an empty source identifier" {
    const source = turtle.Triple{
        .subject = .{ .blank_node = "node1" },
        .predicate = .{ .iri = "https://example.test/name" },
        .object = .{ .literal = .{ .value = "Alice", .datatype = .string } },
    };
    try std.testing.expectError(
        error.InvalidSourceId,
        convertInDocument(source, "", "rev-1"),
    );
}

test "failed Turtle import with empty source identifier leaves store unchanged" {
    const allocator = std.testing.allocator;
    var destination = knowledge_store.Store.init(allocator);
    defer destination.deinit();

    const document =
        \\@prefix ex: <https://example.test/> .
        \\ex:alice ex:name "Alice" .
    ;
    try std.testing.expectError(
        error.InvalidSourceId,
        importTurtle(allocator, &destination, document, "", "rev-1"),
    );
    try std.testing.expectEqual(@as(usize, 0), destination.count());
}


test "unsupported Turtle base directive cannot silently import an incomplete graph" {
    const allocator = std.testing.allocator;
    var destination = knowledge_store.Store.init(allocator);
    defer destination.deinit();

    const document =
        \\@prefix ex: <https://example.test/> .
        \\ex:alice ex:name "Alice" .
        \\@base <https://example.test/> .
        \\<relative> ex:name "Relative" .
    ;
    try std.testing.expectError(
        error.UnsupportedDirective,
        importTurtle(allocator, &destination, document, "people.ttl", "rev-1"),
    );
    try std.testing.expectEqual(@as(usize, 0), destination.count());
}

test "semantic conversion failure after a valid triple does not partially import" {
    const allocator = std.testing.allocator;
    var destination = knowledge_store.Store.init(allocator);
    defer destination.deinit();

    const document =
        \\@prefix ex: <https://example.test/> .
        \\ex:alice ex:name "Alice" .
        \\ex:alice _:not-a-predicate "invalid" .
    ;
    try std.testing.expectError(
        error.BlankNodeAsPredicate,
        importTurtle(allocator, &destination, document, "people.ttl", "rev-1"),
    );
    try std.testing.expectEqual(@as(usize, 0), destination.count());
}
