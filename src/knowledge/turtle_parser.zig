// ═══════════════════════════════════════════════════════════════════════════════
// Heaven Knowledge — Turtle Parser (MVP)
// ═══════════════════════════════════════════════════════════════════════════════
// 
// Format Turtle supporté (subset RDF) :
//   @prefix foaf: <http://xmlns.com/foaf/0.1/> .
//   ex:alice foaf:name "Alice" .
//   ex:alice foaf:knows ex:bob .
//
// ═══════════════════════════════════════════════════════════════════════════════

const std = @import("std");

// ─── Types de données RDF ──────────────────────────────────────────────────────

pub const Term = union(enum) {
    iri: []const u8,              // URI complète ou préfixée
    literal: Literal,             // Chaîne, nombre, booléen
    blank_node: []const u8,       // _:label
    
    pub const Literal = struct {
        value: []const u8,
        datatype: Datatype,
        lang: ?[]const u8 = null, // @en, @fr, etc.
        datatype_iri: ?[]const u8 = null,
        
        pub const Datatype = enum {
            string,
            integer,
            decimal,
            boolean,
            custom,
        };
    };
    
    pub fn deinit(self: Term, allocator: std.mem.Allocator) void {
        switch (self) {
            .iri => |iri| allocator.free(iri),
            .blank_node => |bn| allocator.free(bn),
            .literal => |lit| {
                allocator.free(lit.value);
                if (lit.lang) |l| allocator.free(l);
                if (lit.datatype_iri) |iri| allocator.free(iri);
            },
        }
    }
};

pub const Triple = struct {
    subject: Term,
    predicate: Term,
    object: Term,
    
    pub fn deinit(self: Triple, allocator: std.mem.Allocator) void {
        self.subject.deinit(allocator);
        self.predicate.deinit(allocator);
        self.object.deinit(allocator);
    }
};

pub const PrefixMap = std.StringHashMap([]const u8);

// ─── Erreurs de parsing ────────────────────────────────────────────────────────

pub const ParseError = error{
    InvalidSyntax,
    MissingPrefix,
    UnterminatedString,
    UnterminatedIri,
    InvalidTerm,
    MissingDot,
    UnexpectedToken,
    UnsupportedDirective,
    RelativeIriUnsupported,
    UnsupportedEscape,
    OutOfMemory,
};

// ─── Parser principal ──────────────────────────────────────────────────────────

const RDF_FIRST = "http://www.w3.org/1999/02/22-rdf-syntax-ns#first";
const RDF_REST = "http://www.w3.org/1999/02/22-rdf-syntax-ns#rest";
const RDF_NIL = "http://www.w3.org/1999/02/22-rdf-syntax-ns#nil";

pub const TurtleParser = struct {
    allocator: std.mem.Allocator,
    prefixes: PrefixMap,
    triples: std.ArrayListUnmanaged(Triple),
    next_blank_id: u32 = 0,
    
    pub fn init(allocator: std.mem.Allocator) TurtleParser {
        return .{
            .allocator = allocator,
            .prefixes = PrefixMap.init(allocator),
            .triples = std.ArrayListUnmanaged(Triple){},
            .next_blank_id = 0,
        };
    }
    
    pub fn deinit(self: *TurtleParser) void {
        // Libérer les préfixes (clés et valeurs)
        var it = self.prefixes.iterator();
        while (it.next()) |entry| {
            self.allocator.free(entry.key_ptr.*);
            self.allocator.free(entry.value_ptr.*);
        }
        self.prefixes.deinit();
        
        // Libérer les triplets
        for (self.triples.items) |triple| {
            triple.deinit(self.allocator);
        }
        self.triples.deinit(self.allocator);
    }
    
    /// Parse un document Turtle complet
    pub fn parse(self: *TurtleParser, input: []const u8) ParseError!void {
        var pos: usize = 0;
        
        while (pos < input.len) {
            // Skip whitespace et commentaires
            pos = self.skipWhitespaceAndComments(input, pos);
            if (pos >= input.len) break;
            
            // Directives are recognized only as complete tokens. Never skip
            // an unsupported directive: doing so could silently discard data.
            if (isDirective(input, pos, "@prefix")) {
                pos = try self.parsePrefix(input, pos);
            } else if (isDirective(input, pos, "@base")) {
                return ParseError.UnsupportedDirective;
            }
            // Triplet
            else {
                pos = try self.parseTriple(input, pos);
            }
        }
    }
    
    fn hasAbsoluteIriScheme(iri: []const u8) bool {
    const colon = std.mem.indexOfScalar(u8, iri, ':') orelse return false;
    if (colon == 0 or !std.ascii.isAlphabetic(iri[0])) return false;
    for (iri[1..colon]) |byte| {
        if (!std.ascii.isAlphanumeric(byte) and byte != '+' and byte != '-' and byte != '.') return false;
    }
    return true;
}

fn isDirective(input: []const u8, pos: usize, directive: []const u8) bool {
    if (pos > input.len or !std.mem.startsWith(u8, input[pos..], directive)) return false;
    const end = pos + directive.len;
    return end < input.len and isWhitespace(input[end]);
}

// ─── Parsing des directives ────────────────────────────────────────────────
    
    fn parsePrefix(self: *TurtleParser, input: []const u8, pos: usize) ParseError!usize {
        var p = pos + "@prefix".len;
        
        // Skip whitespace
        p = self.skipWhitespace(input, p);
        if (p >= input.len) return ParseError.InvalidSyntax;
        
        // Lire le préfixe (ex: "foaf:")
        const prefix_start = p;
        while (p < input.len and input[p] != ':') p += 1;
        if (p >= input.len) return ParseError.InvalidSyntax;
        
        const prefix = input[prefix_start..p];
        if (!isValidPrefixLabel(prefix)) return ParseError.InvalidSyntax;
        p += 1; // skip ':'
        
        // Skip whitespace
        p = self.skipWhitespace(input, p);
        
        // Lire l'URI <...>
        if (p >= input.len or input[p] != '<') return ParseError.InvalidSyntax;
        p += 1;
        
        const uri_start = p;
        while (p < input.len and input[p] != '>') p += 1;
        if (p >= input.len) return ParseError.UnterminatedIri;
        
        const uri = input[uri_start..p];
        if (!hasAbsoluteIriScheme(uri)) return ParseError.RelativeIriUnsupported;
        p += 1; // skip '>'
        
        // Skip whitespace et '.'
        p = self.skipWhitespace(input, p);
        if (p >= input.len or input[p] != '.') return ParseError.MissingDot;
        p += 1;
        
        // A re-declared prefix replaces only its namespace value. Avoid
        // leaking the previous value or an unused duplicate key.
        if (self.prefixes.getEntry(prefix)) |entry| {
            const uri_owned = try self.allocator.dupe(u8, uri);
            self.allocator.free(entry.value_ptr.*);
            entry.value_ptr.* = uri_owned;
        } else {
            const prefix_owned = try self.allocator.dupe(u8, prefix);
            errdefer self.allocator.free(prefix_owned);
            const uri_owned = try self.allocator.dupe(u8, uri);
            errdefer self.allocator.free(uri_owned);
            try self.prefixes.put(prefix_owned, uri_owned);
        }
        
        return p;
    }
    
    // ─── Parsing des triplets ──────────────────────────────────────────────────
    
    fn parseTriple(self: *TurtleParser, input: []const u8, pos: usize) ParseError!usize {
        var p = pos;
        
        // Sujet
        const subject = try self.parseTerm(input, &p);
        defer subject.deinit(self.allocator);
        p = self.skipWhitespace(input, p);
        
        // Boucle sur les predicats (;)
        while (true) {
            const predicate = try self.parseTerm(input, &p);
            defer predicate.deinit(self.allocator);
            p = self.skipWhitespace(input, p);
            
            // Boucle sur les objets (,)
            while (true) {
                const object = try self.parseTerm(input, &p);
                p = self.skipWhitespace(input, p);
                
                // Clone subject et predicate pour ce triple
                const subj_copy = try self.cloneTerm(subject);
                errdefer subj_copy.deinit(self.allocator);
                const pred_copy = try self.cloneTerm(predicate);
                errdefer pred_copy.deinit(self.allocator);
                
                try self.triples.append(self.allocator, .{
                    .subject = subj_copy,
                    .predicate = pred_copy,
                    .object = object,
                });
                
                if (p < input.len and input[p] == ',') {
                    p += 1;
                    p = self.skipWhitespace(input, p);
                    continue;
                }
                break;
            }
            
            if (p < input.len and input[p] == ';') {
                p += 1;
                p = self.skipWhitespace(input, p);
                // `;` suivi de `.` = fin de triple (predicat optionnel)
                if (p < input.len and input[p] == '.') break;
                continue;
            }
            break;
        }
        
        // Point final
        if (p >= input.len or input[p] != '.') return ParseError.MissingDot;
        p += 1;
        
        return p;
    }
    
    /// Genere un blank node frais `genidN`. Le nom n'inclut pas le
    /// prefixe `_:` (convention interne).
    fn allocBlankTerm(self: *TurtleParser, id: u32) ParseError!Term {
        const name = try std.fmt.allocPrint(self.allocator, "genid{d}", .{id});
        return Term{ .blank_node = name };
    }

    fn allocIriTerm(self: *TurtleParser, iri: []const u8) ParseError!Term {
        return Term{ .iri = try self.allocator.dupe(u8, iri) };
    }

    /// Parse une collection RDF `( i1 i2 i3 )`. Produit la chaine
    /// standard rdf:first/rdf:rest avec des blank nodes `_:genidN`.
    /// Retourne le blank node de tete (ou rdf:nil si vide).
    fn parseCollection(self: *TurtleParser, input: []const u8, pos: *usize) ParseError!Term {
        var p = pos.* + 1; // skip '('
        p = self.skipWhitespace(input, p);
        
        // Collection vide = rdf:nil
        if (p < input.len and input[p] == ')') {
            pos.* = p + 1;
            return self.allocIriTerm(RDF_NIL);
        }
        
        // Parser tous les items
        var items = std.ArrayListUnmanaged(Term){};
        defer {
            for (items.items) |it| it.deinit(self.allocator);
            items.deinit(self.allocator);
        }
        
        while (true) {
            const item = try self.parseTerm(input, &p);
            try items.append(self.allocator, item);
            p = self.skipWhitespace(input, p);
            if (p >= input.len) return ParseError.InvalidSyntax;
            if (input[p] == ')') {
                p += 1;
                break;
            }
        }
        
        const first_id = self.next_blank_id;
        self.next_blank_id += @intCast(items.items.len);
        
        for (items.items, 0..) |item, i| {
            const cur_id = first_id + @as(u32, @intCast(i));
            
            // Triple : _:curId rdf:first item
            {
                const subj = try self.allocBlankTerm(cur_id);
                errdefer subj.deinit(self.allocator);
                const pred = try self.allocIriTerm(RDF_FIRST);
                errdefer pred.deinit(self.allocator);
                const obj = try self.cloneTerm(item);
                errdefer obj.deinit(self.allocator);
                try self.triples.append(self.allocator, .{
                    .subject = subj,
                    .predicate = pred,
                    .object = obj,
                });
            }
            
            // Triple : _:curId rdf:rest (next | rdf:nil)
            {
                const subj = try self.allocBlankTerm(cur_id);
                errdefer subj.deinit(self.allocator);
                const pred = try self.allocIriTerm(RDF_REST);
                errdefer pred.deinit(self.allocator);
                const obj = if (i + 1 < items.items.len)
                    try self.allocBlankTerm(cur_id + 1)
                else
                    try self.allocIriTerm(RDF_NIL);
                errdefer obj.deinit(self.allocator);
                try self.triples.append(self.allocator, .{
                    .subject = subj,
                    .predicate = pred,
                    .object = obj,
                });
            }
        }
        
        pos.* = p;
        return self.allocBlankTerm(first_id);
    }

    /// Duplique un Term (chaque triple possede ses propres slices).
    fn cloneTerm(self: *TurtleParser, t: Term) ParseError!Term {
        switch (t) {
            .iri => |iri| return Term{ .iri = try self.allocator.dupe(u8, iri) },
            .blank_node => |bn| return Term{ .blank_node = try self.allocator.dupe(u8, bn) },
            .literal => |lit| {
                const val = try self.allocator.dupe(u8, lit.value);
                errdefer self.allocator.free(val);
                const lang = if (lit.lang) |l| try self.allocator.dupe(u8, l) else null;
                errdefer if (lang) |l| self.allocator.free(l);
                const datatype_iri = if (lit.datatype_iri) |iri| try self.allocator.dupe(u8, iri) else null;
                return Term{ .literal = .{
                    .value = val,
                    .datatype = lit.datatype,
                    .lang = lang,
                    .datatype_iri = datatype_iri,
                } };
            },
        }
    }

    fn parseTerm(self: *TurtleParser, input: []const u8, pos: *usize) ParseError!Term {
        var p = pos.*;
        if (p >= input.len) return ParseError.InvalidTerm;
        
        // Collection RDF : ( item1 item2 ... ) -> blank nodes chaines
        if (p < input.len and input[p] == '(') {
            return self.parseCollection(input, pos);
        }
        
        // IRI complète <...>
        if (input[p] == '<') {
            p += 1;
            const start = p;
            while (p < input.len and input[p] != '>') p += 1;
            if (p >= input.len) return ParseError.UnterminatedIri;
            
            const iri_text = input[start..p];
            if (!hasAbsoluteIriScheme(iri_text)) return ParseError.RelativeIriUnsupported;
            const iri = try self.allocator.dupe(u8, iri_text);
            p += 1;
            pos.* = p;
            return Term{ .iri = iri };
        }
        
        // Littéral "..."
        if (input[p] == '"') {
            return self.parseLiteral(input, pos);
        }
        
        // Blank node _:label
        if (p + 1 < input.len and input[p] == '_' and input[p + 1] == ':') {
            p += 2;
            const start = p;
            while (p < input.len and !isWhitespace(input[p])
                   and input[p] != '.' and input[p] != ';'
                   and input[p] != ',' and input[p] != ')') p += 1;
            
            if (p == start) return ParseError.InvalidTerm;
            const label = try self.allocator.dupe(u8, input[start..p]);
            pos.* = p;
            return Term{ .blank_node = label };
        }
        
        // Préfixe ou IRI sans préfixe (ex: foaf:name ou <http://...>)
        const start = p;
        while (p < input.len and !isWhitespace(input[p])
               and input[p] != '.' and input[p] != ';'
               and input[p] != ',' and input[p] != ')') p += 1;
        
        const token = input[start..p];
        if (token.len == 0) return ParseError.InvalidTerm;
        if (token[0] == '@') return ParseError.UnexpectedToken;
        
        // Raccourci 'a' = rdf:type
        if (std.mem.eql(u8, token, "a")) {
            pos.* = p;
            return Term{ .iri = try self.allocator.dupe(u8,
                "http://www.w3.org/1999/02/22-rdf-syntax-ns#type") };
        }
        
        // Résoudre le préfixe si présent
        if (std.mem.indexOfScalar(u8, token, ':')) |colon_pos| {
            const prefix = token[0..colon_pos];
            const local = token[colon_pos + 1 ..];
            
            if (self.prefixes.get(prefix)) |base| {
                var full_iri = std.ArrayListUnmanaged(u8){};
                defer full_iri.deinit(self.allocator);
                
                try full_iri.appendSlice(self.allocator, base);
                try full_iri.appendSlice(self.allocator, local);
                
                pos.* = p;
                return Term{ .iri = try full_iri.toOwnedSlice(self.allocator) };
            } else {
                return ParseError.MissingPrefix;
            }
        }
        
        // A bare token without a declared prefix is a relative IRI.
        // This parser has no document base, so accepting it would change its
        // identity depending on an unavailable external context.
        return ParseError.RelativeIriUnsupported;
    }
    
    fn parseLiteral(self: *TurtleParser, input: []const u8, pos: *usize) ParseError!Term {
        var p = pos.* + 1; // skip '"'
        const start = p;
        
        // Lire jusqu'au guillemet fermant (gérer les échappements simples)
        while (p < input.len) {
            if (input[p] == '\\') return ParseError.UnsupportedEscape;
            if (input[p] == '"') break;
            p += 1;
        }
        
        if (p >= input.len) return ParseError.UnterminatedString;
        
        const value = try self.allocator.dupe(u8, input[start..p]);
        errdefer self.allocator.free(value);
        p += 1; // skip '"'
        
        // Vérifier datatype ou langue
        var datatype = Term.Literal.Datatype.string;
        var lang: ?[]const u8 = null;
        
        var datatype_iri: ?[]const u8 = null;
        if (p + 1 < input.len and input[p] == '^' and input[p + 1] == '^') {
            p += 2;
            if (p >= input.len) return ParseError.InvalidTerm;
            const iri_start: usize = if (input[p] == '<') p + 1 else p;
            if (input[p] == '<') {
                p += 1;
                while (p < input.len and input[p] != '>') p += 1;
                if (p >= input.len) return ParseError.UnterminatedIri;
                const iri_text = input[iri_start..p];
                if (!hasAbsoluteIriScheme(iri_text)) return ParseError.RelativeIriUnsupported;
                datatype_iri = try self.allocator.dupe(u8, iri_text);
                p += 1;
            } else {
                while (p < input.len and !isWhitespace(input[p]) and input[p] != '.' and input[p] != ';' and input[p] != ',') p += 1;
                const token = input[iri_start..p];
                if (std.mem.indexOfScalar(u8, token, ':')) |colon| {
                    const prefix = token[0..colon];
                    const local = token[colon + 1 ..];
                    const base = self.prefixes.get(prefix) orelse return ParseError.MissingPrefix;
                    datatype_iri = try std.mem.concat(self.allocator, u8, &.{ base, local });
                } else {
                    return ParseError.RelativeIriUnsupported;
                }
            }
            datatype = detectDatatypeIri(datatype_iri.?);
        } else if (p < input.len and input[p] == '@') {
            // @lang
            p += 1;
            const lang_start = p;
            while (p < input.len and !isWhitespace(input[p]) and
                input[p] != '.' and input[p] != ';' and input[p] != ',' and input[p] != ')') p += 1;
            const language_tag = input[lang_start..p];
            if (!isValidLanguageTag(language_tag)) return ParseError.InvalidTerm;
            lang = try self.allocator.dupe(u8, language_tag);
        } else {
            // Détecter le type automatiquement
            datatype = detectDatatype(value);
        }
        
        pos.* = p;
        return Term{ .literal = .{
            .value = value,
            .datatype = datatype,
            .lang = lang,
            .datatype_iri = datatype_iri,
        } };
    }
    
    // ─── Utilitaires ───────────────────────────────────────────────────────────
    
    fn skipWhitespace(self: TurtleParser, input: []const u8, pos: usize) usize {
        _ = self;
        var p = pos;
        while (p < input.len and isWhitespace(input[p])) p += 1;
        return p;
    }
    
    fn skipWhitespaceAndComments(self: TurtleParser, input: []const u8, pos: usize) usize {
        var p = self.skipWhitespace(input, pos);
        
        // Commentaires # jusqu'à la fin de ligne
        while (p < input.len and input[p] == '#') {
            p = self.skipLine(input, p);
            p = self.skipWhitespace(input, p);
        }
        
        return p;
    }
    
    fn skipLine(self: TurtleParser, input: []const u8, pos: usize) usize {
        _ = self;
        var p = pos;
        while (p < input.len and input[p] != '\n') p += 1;
        return if (p < input.len) p + 1 else p;
    }
};

// ─── Fonctions globales ────────────────────────────────────────────────────────

fn isValidPrefixLabel(prefix: []const u8) bool {
    // ASCII subset of Turtle PN_PREFIX. The empty label is the default prefix.
    if (prefix.len == 0) return true;
    if (!std.ascii.isAlphabetic(prefix[0])) return false;
    if (prefix[prefix.len - 1] == '.') return false;
    for (prefix[1..]) |byte| {
        if (!std.ascii.isAlphanumeric(byte) and byte != '_' and byte != '-' and byte != '.') return false;
    }
    return true;
}

fn isValidLanguageTag(tag: []const u8) bool {
    // Turtle LANGTAG: one or more ASCII letters, followed by zero or more
    // hyphen-separated non-empty ASCII alphanumeric subtags.
    if (tag.len == 0) return false;
    var segment_start: usize = 0;
    var segment_index: usize = 0;
    for (tag, 0..) |byte, index| {
        if (byte == '-') {
            if (index == segment_start) return false;
            if (segment_index == 0) {
                for (tag[segment_start..index]) |first| {
                    if (!std.ascii.isAlphabetic(first)) return false;
                }
            } else {
                for (tag[segment_start..index]) |part| {
                    if (!std.ascii.isAlphanumeric(part)) return false;
                }
            }
            segment_start = index + 1;
            segment_index += 1;
        } else if (segment_index == 0) {
            if (!std.ascii.isAlphabetic(byte)) return false;
        } else if (!std.ascii.isAlphanumeric(byte)) {
            return false;
        }
    }
    if (segment_start == tag.len) return false;
    if (segment_index == 0) return true;
    for (tag[segment_start..]) |part| {
        if (!std.ascii.isAlphanumeric(part)) return false;
    }
    return true;
}

fn isWhitespace(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\n' or c == '\r';
}

fn detectDatatypeIri(iri: []const u8) Term.Literal.Datatype {
    const xsd = "http://www.w3.org/2001/XMLSchema#";
    if (std.mem.eql(u8, iri, xsd ++ "string")) return .string;
    if (std.mem.eql(u8, iri, xsd ++ "integer") or std.mem.eql(u8, iri, xsd ++ "int") or std.mem.eql(u8, iri, xsd ++ "long")) return .integer;
    if (std.mem.eql(u8, iri, xsd ++ "decimal") or std.mem.eql(u8, iri, xsd ++ "double") or std.mem.eql(u8, iri, xsd ++ "float")) return .decimal;
    if (std.mem.eql(u8, iri, xsd ++ "boolean")) return .boolean;
    return .custom;
}

fn detectDatatype(value: []const u8) Term.Literal.Datatype {
    // Booléen
    if (std.mem.eql(u8, value, "true") or std.mem.eql(u8, value, "false")) {
        return .boolean;
    }
    
    // Entier
    var is_int = true;
    for (value, 0..) |c, i| {
        if (i == 0 and (c == '+' or c == '-')) continue;
        if (!std.ascii.isDigit(c)) {
            is_int = false;
            break;
        }
    }
    if (is_int and value.len > 0) return .integer;
    
    // Nombre décimal
    if (std.fmt.parseFloat(f64, value) catch null) |_| {
        return .decimal;
    }
    
    return .string;
}

/// Parse un document Turtle et retourne les triplets.
/// Le caller est responsable de libérer chaque Triple via `triple.deinit(allocator)`
/// puis le slice via `allocator.free(triples)`.
pub fn parseTurtle(allocator: std.mem.Allocator, input: []const u8) ParseError![]Triple {
    var parser = TurtleParser.init(allocator);
    errdefer parser.deinit();
    
    try parser.parse(input);
    
    // Transférer la propriété des triplets vers le caller (on les "vole" au parser)
    // Les slices internes (IRIs, strings) restent valides.
    const result = try parser.triples.toOwnedSlice(allocator);
    
    // Maintenant le parser est vide de triplets, on peut le deinit proprement
    // (seuls les préfixes de la HashMap seront libérés)
    parser.deinit();
    
    return result;
}

// ─── Tests unitaires ──────────────────────────────────────────────────────────

test "Turtle parser rejects unsupported literal escapes instead of preserving encoded syntax" {
    try std.testing.expectError(
        ParseError.UnsupportedEscape,
        parseTurtle(std.testing.allocator, "@prefix ex: <https://example.test/> . ex:s ex:p \"line\\nnext\" ."),
    );
}

test "Turtle parser rejects relative datatype IRIs" {
    try std.testing.expectError(
        ParseError.RelativeIriUnsupported,
        parseTurtle(std.testing.allocator, "@prefix ex: <https://example.test/> . ex:s ex:p \"value\"^^<relative> ."),
    );
}

test "Turtle parser validates prefix labels" {
    const allocator = std.testing.allocator;
    const valid = try parseTurtle(allocator, "@prefix : <https://example.test/> . @prefix ex-2.test: <https://example.test/ns/> . ex-2.test:s :p ex-2.test:o .");
    defer {
        for (valid) |item| item.deinit(allocator);
        allocator.free(valid);
    }
    try std.testing.expectEqual(@as(usize, 1), valid.len);

    const invalid = [_][]const u8{
        "@prefix 2ex: <https://example.test/> .",
        "@prefix ex name: <https://example.test/> .",
        "@prefix ex.: <https://example.test/> .",
        "@prefix ex@: <https://example.test/> .",
    };
    for (invalid) |input| {
        try std.testing.expectError(ParseError.InvalidSyntax, parseTurtle(allocator, input));
    }
}

test "Turtle parser validates language tag syntax" {
    const allocator = std.testing.allocator;
    const valid = try parseTurtle(allocator, "@prefix ex: <https://example.test/> . ex:s ex:p \"value\"@fr-CA .");
    defer {
        for (valid) |item| item.deinit(allocator);
        allocator.free(valid);
    }
    try std.testing.expectEqual(@as(usize, 1), valid.len);
    try std.testing.expectEqualStrings("fr-CA", valid[0].object.literal.lang.?);

    const invalid = [_][]const u8{
        "@prefix ex: <https://example.test/> . ex:s ex:p \"value\"@123 .",
        "@prefix ex: <https://example.test/> . ex:s ex:p \"value\"@en--US .",
        "@prefix ex: <https://example.test/> . ex:s ex:p \"value\"@en- .",
        "@prefix ex: <https://example.test/> . ex:s ex:p \"value\"@en_US .",
    };
    for (invalid) |input| {
        try std.testing.expectError(ParseError.InvalidTerm, parseTurtle(allocator, input));
    }
}

test "Turtle parser rejects empty blank-node labels" {
    try std.testing.expectError(
        ParseError.InvalidTerm,
        parseTurtle(std.testing.allocator, "@prefix ex: <https://example.test/> . _: ex:p ex:o ."),
    );
}

test "Turtle parser rejects empty language tags" {
    try std.testing.expectError(
        ParseError.InvalidTerm,
        parseTurtle(std.testing.allocator, "@prefix ex: <https://example.test/> . ex:s ex:p \"value\"@ ."),
    );
}

test "Turtle parser rejects relative IRIs without a document base" {
    const allocator = std.testing.allocator;
    const cases = [_][]const u8{
        "@prefix ex: <https://example.test/> .\n<relative> ex:name ex:alice .",
        "@prefix ex: <relative/> .\nex:alice ex:name ex:alice .",
        "@prefix ex: <https://example.test/> .\nrelative ex:name ex:alice .",
    };
    for (cases) |input| {
        try std.testing.expectError(ParseError.RelativeIriUnsupported, parseTurtle(allocator, input));
    }
}

test "unsupported Turtle base directive is rejected instead of silently skipped" {
    const allocator = std.testing.allocator;
    try std.testing.expectError(
        ParseError.UnsupportedDirective,
        parseTurtle(allocator, "@base <https://example.test/> .\n<relative> <https://example.test/p> \"value\" ."),
    );
}

test "Turtle directive names require a token boundary" {
    const allocator = std.testing.allocator;
    try std.testing.expectError(
        ParseError.UnexpectedToken,
        parseTurtle(allocator, "@prefixish"),
    );
}

test "truncated Turtle prefix and triple return errors without indexing past input" {
    const allocator = std.testing.allocator;
    try std.testing.expectError(ParseError.InvalidSyntax, parseTurtle(allocator, "@prefix ex:"));
    try std.testing.expectError(
        ParseError.InvalidTerm,
        parseTurtle(allocator, "@prefix ex: <https://example.test/> .\nex:subject"),
    );
}

test "redeclaring a Turtle prefix replaces its namespace without leaking" {
    const allocator = std.testing.allocator;
    const input =
        \\@prefix ex: <https://old.example/> .
        \\@prefix ex: <https://new.example/> .
        \\ex:alice ex:name "Alice" .
    ;
    const triples = try parseTurtle(allocator, input);
    defer {
        for (triples) |item| item.deinit(allocator);
        allocator.free(triples);
    }
    try std.testing.expectEqualStrings("https://new.example/alice", triples[0].subject.iri);
    try std.testing.expectEqualStrings("https://new.example/name", triples[0].predicate.iri);
}

test "parse simple prefix and triple" {
    const allocator = std.testing.allocator;
    
    const input =
        \\@prefix ex: <http://example.org/> .
        \\ex:alice ex:name "Alice" .
    ;
    
    const triples = try parseTurtle(allocator, input);
    defer {
        for (triples) |triple| {
            triple.deinit(allocator);
        }
        allocator.free(triples);
    }
    
    try std.testing.expectEqual(@as(usize, 1), triples.len);
    
    // Vérifier le sujet
    try std.testing.expectEqualStrings("http://example.org/alice", triples[0].subject.iri);
    
    // Vérifier le prédicat
    try std.testing.expectEqualStrings("http://example.org/name", triples[0].predicate.iri);
    
    // Vérifier l'objet
    try std.testing.expectEqualStrings("Alice", triples[0].object.literal.value);
}

test "custom datatype IRI is retained from prefixed Turtle syntax" {
    const allocator = std.testing.allocator;
    const input =
        \\@prefix ex: <https://example.test/> .
        \\@prefix xsd: <http://www.w3.org/2001/XMLSchema#> .
        \\ex:alice ex:age "42"^^ex:Age .
    ;
    const triples = try parseTurtle(allocator, input);
    defer {
        for (triples) |item| item.deinit(allocator);
        allocator.free(triples);
    }
    try std.testing.expectEqual(Term.Literal.Datatype.custom, triples[0].object.literal.datatype);
    try std.testing.expectEqualStrings("https://example.test/Age", triples[0].object.literal.datatype_iri.?);
}

test "cloning a literal preserves its explicit custom datatype IRI" {
    var parser = TurtleParser.init(std.testing.allocator);
    defer parser.deinit();

    const original = Term{ .literal = .{
        .value = "42",
        .datatype = .custom,
        .datatype_iri = "https://example.test/types/age",
    } };
    const cloned = try parser.cloneTerm(original);
    defer cloned.deinit(std.testing.allocator);

    try std.testing.expectEqualStrings(
        "https://example.test/types/age",
        cloned.literal.datatype_iri.?,
    );
}
