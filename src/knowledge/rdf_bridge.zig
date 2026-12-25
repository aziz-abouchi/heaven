const std = @import("std");
const turtle = @import("turtle_parser");
const triple = @import("triple");

/// Conversion volontairement sans allocation : les slices du résultat
/// empruntent la mémoire des termes Turtle source. Le document source doit
/// rester vivant tant que le Triple converti est utilisé.
pub const ConvertError = error{
    BlankNodeScopeNotRepresentable,
    CustomDatatypeNotPreserved,
    LiteralAsPredicate,
};

const XSD = "http://www.w3.org/2001/XMLSchema#";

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
