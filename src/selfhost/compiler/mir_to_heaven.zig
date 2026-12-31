const std = @import("std");
const expr = @import("expr");

pub fn mkReg(store: *expr.Store, name: []const u8) !expr.Id {
    return try store.apply(try store.sym("Reg"), &.{try store.sym(name)});
}

pub fn mkAlloc(store: *expr.Store, dst: []const u8, size: usize) !expr.Id {
    const dst_reg = try mkReg(store, dst);
    const alloc_instr = try store.apply(
        try store.sym("AllocInstr"),
        &.{ dst_reg, try store.int(@as(i64, @intCast(size))) }
    );
    return try store.apply(try store.sym("MkAlloc"), &.{alloc_instr});
}

pub fn mkStore(store: *expr.Store, val: []const u8, ptr: []const u8, offset: usize) !expr.Id {
    const val_reg = try mkReg(store, val);
    const ptr_reg = try mkReg(store, ptr);
    const store_instr = try store.apply(
        try store.sym("StoreInstr"),
        &.{ val_reg, ptr_reg, try store.int(@as(i64, @intCast(offset))) }
    );
    return try store.apply(try store.sym("MkStore"), &.{store_instr});
}

pub fn mkRet(store: *expr.Store, r: []const u8) !expr.Id {
    const r_reg = try mkReg(store, r);
    const ret_instr = try store.apply(try store.sym("RetInstr"), &.{r_reg});
    return try store.apply(try store.sym("MkRet"), &.{ret_instr});
}

pub fn mkInstrList(store: *expr.Store, instrs: []const expr.Id) !expr.Id {
    var list = try store.sym("INil");
    var i: usize = instrs.len;
    while (i > 0) {
        i -= 1;
        list = try store.apply(try store.sym("ICons"), &.{ instrs[i], list });
    }
    return list;
}

pub fn mkMirFn(store: *expr.Store, name: []const u8, params: []const []const u8, body: expr.Id) !expr.Id {
    var param_list = try store.sym("SNil");
    var i: usize = params.len;
    while (i > 0) {
        i -= 1;
        param_list = try store.apply(try store.sym("SCons"), &.{ try store.sym(params[i]), param_list });
    }
    const mir_fn_inner = try store.apply(try store.sym(name), &.{ param_list, body });
    return try store.apply(try store.sym("MirFn"), &.{ mir_fn_inner });
}

fn astEqual(store: *expr.Store, a: expr.Id, b: expr.Id) bool {
    const node_a = store.get(a);
    const node_b = store.get(b);
    
    if (node_a.tag != node_b.tag) {
        std.debug.print("\n[astEqual] Tag mismatch: {any} != {any}\n", .{ node_a.tag, node_b.tag });
        return false;
    }
    
    return switch (node_a.tag) {
        .sym => {
            if (node_a.payload != node_b.payload) {
                std.debug.print("\n[astEqual] Sym mismatch: {d} != {d}\n", .{ node_a.payload, node_b.payload });
            }
            return node_a.payload == node_b.payload;
        },
        .lit, .int => {
            const val_a = store.getInt(a);
            const val_b = store.getInt(b);
            if (val_a != val_b) {
                std.debug.print("\n[astEqual] Lit/Int mismatch: {d} != {d}\n", .{ val_a, val_b });
            }
            return val_a == val_b;
        },
        .apply => blk: {
            const args_a = store.applyArgs(node_a);
            const args_b = store.applyArgs(node_b);
            if (args_a.len != args_b.len) {
                std.debug.print("\n[astEqual] Apply args len mismatch: {d} != {d}\n", .{ args_a.len, args_b.len });
                break :blk false;
            }
            
            const fn_a: expr.Id = @intCast(node_a.payload);
            const fn_b: expr.Id = @intCast(node_b.payload);
            if (!astEqual(store, fn_a, fn_b)) {
                std.debug.print("\n[astEqual] Apply fn mismatch\n", .{});
                break :blk false;
            }
            
            for (args_a, args_b, 0..) |arg_a, arg_b, i| {
                if (!astEqual(store, arg_a, arg_b)) {
                    std.debug.print("\n[astEqual] Apply arg {d} mismatch\n", .{i});
                    break :blk false;
                }
            }
            break :blk true;
        },
        else => {
            std.debug.print("\n[astEqual] Unhandled tag: {any}\n", .{node_a.tag});
            return false;
        },
    };
}

test "Thin Bridge: mkAlloc AST fidelity" {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();
    
    var store = expr.Store.init(allocator);
    defer store.deinit();

    const generated = try mkAlloc(&store, "ptr", 8);

    const ptr_reg = try store.apply(try store.sym("Reg"), &.{try store.sym("ptr")});
    const alloc_instr = try store.apply(try store.sym("AllocInstr"), &.{ ptr_reg, try store.int(8) });
    const expected = try store.apply(try store.sym("MkAlloc"), &.{alloc_instr});

    try std.testing.expect(astEqual(&store, expected, generated));
}

test "Thin Bridge: mkStore AST fidelity" {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();
    
    var store = expr.Store.init(allocator);
    defer store.deinit();

    const generated = try mkStore(&store, "val", "ptr", 4);

    const val_reg = try store.apply(try store.sym("Reg"), &.{try store.sym("val")});
    const ptr_reg = try store.apply(try store.sym("Reg"), &.{try store.sym("ptr")});
    const store_instr = try store.apply(try store.sym("StoreInstr"), &.{ val_reg, ptr_reg, try store.int(4) });
    const expected = try store.apply(try store.sym("MkStore"), &.{store_instr});

    try std.testing.expect(astEqual(&store, expected, generated));
}

test "Thin Bridge: lower complete function" {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();
    
    var store = expr.Store.init(allocator);
    defer store.deinit();

    const instr1 = try mkAlloc(&store, "clos", 8);
    const instr2 = try mkStore(&store, "env", "clos", 4);
    const instr3 = try mkRet(&store, "clos");

    const body_list = try mkInstrList(&store, &.{ instr1, instr2, instr3 });
    const generated_fn = try mkMirFn(&store, "make_closure", &.{"env"}, body_list);

    const clos_reg = try store.apply(try store.sym("Reg"), &.{try store.sym("clos")});
    const env_reg = try store.apply(try store.sym("Reg"), &.{try store.sym("env")});
    
    const alloc_instr = try store.apply(try store.sym("AllocInstr"), &.{ clos_reg, try store.int(8) });
    const store_instr = try store.apply(try store.sym("StoreInstr"), &.{ env_reg, clos_reg, try store.int(4) });
    const ret_instr = try store.apply(try store.sym("RetInstr"), &.{clos_reg});
    
    const instr1_exp = try store.apply(try store.sym("MkAlloc"), &.{alloc_instr});
    const instr2_exp = try store.apply(try store.sym("MkStore"), &.{store_instr});
    const instr3_exp = try store.apply(try store.sym("MkRet"), &.{ret_instr});
    
    const nil = try store.sym("INil");
    const cons3 = try store.apply(try store.sym("ICons"), &.{ instr3_exp, nil });
    const cons2 = try store.apply(try store.sym("ICons"), &.{ instr2_exp, cons3 });
    const cons1 = try store.apply(try store.sym("ICons"), &.{ instr1_exp, cons2 });
    
    const param_list = try store.apply(try store.sym("SCons"), &.{ try store.sym("env"), try store.sym("SNil") });
    const mir_fn_inner = try store.apply(try store.sym("make_closure"), &.{ param_list, cons1 });
    const expected_fn = try store.apply(try store.sym("MirFn"), &.{mir_fn_inner});

    try std.testing.expect(astEqual(&store, expected_fn, generated_fn));
}

// ============================================================
// TEST E2E : Thin Bridge + Émetteur Heaven (B3.3)
// ============================================================
const heaven_expr = @import("heaven_expr");

test "Thin Bridge E2E: MIR to QBE via Heaven emitter" {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    // 1. Initialiser Heaven
    var heaven = try heaven_expr.Heaven.init(allocator);
    defer heaven.deinit();

    // 2. Charger le code de l'émetteur (mir_extended_v4.hvn)
    const emitter_code = @embedFile("mir_extended_v4.hvn");
    var buffer = std.ArrayListUnmanaged(u8){};
    defer buffer.deinit(allocator);

    var lines = std.mem.splitScalar(u8, emitter_code, '\n');
    while (lines.next()) |line| {
        const trimmed = std.mem.trim(u8, line, " \t\r");
        if (trimmed.len == 0) continue;
        if (trimmed[0] == '#' or
            std.mem.startsWith(u8, trimmed, "--") or
            std.mem.startsWith(u8, trimmed, "//") or
            std.mem.startsWith(u8, trimmed, ";;")) continue;

        const indented = line.len > 0 and
            (line[0] == ' ' or line[0] == '\t');

        if (buffer.items.len > 0 and !indented) {
            const result = try heaven.eval(buffer.items);
            defer allocator.free(result);
            if (std.mem.startsWith(u8, result, "✗")) {
                std.debug.print("[B3.3] {s}\n", .{result});
                return error.EmitterLoadFailed;
            }
            buffer.clearRetainingCapacity();
        }

        // Les tests du fichier embarque ne font pas partie du chargement.
        if (std.mem.startsWith(u8, trimmed, "test ")) continue;

        if (buffer.items.len > 0)
            try buffer.append(allocator, ' ');
        try buffer.appendSlice(allocator, trimmed);
    }

    if (buffer.items.len > 0) {
        const result = try heaven.eval(buffer.items);
        defer allocator.free(result);
        if (std.mem.startsWith(u8, result, "✗")) {
            std.debug.print("[B3.3] {s}\n", .{result});
            return error.EmitterLoadFailed;
        }
    }


    // 3. Construire un AST MirFn simple via le Thin Bridge
    // fn test_fn(x, y) { res = alloc4 4; ret res }
    const instr1 = try mkAlloc(heaven.store, "res", 4);
    const instr2 = try mkRet(heaven.store, "res");
    const body_list = try mkInstrList(heaven.store, &.{ instr1, instr2 });
    const mir_fn = try mkMirFn(heaven.store, "test_fn", &.{ "x", "y" }, body_list);

    // 4. Construire l'application : (emit_fn <mir_fn>)
    const emit_fn_sym = try heaven.store.sym("emit_fn");
    const app_id = try heaven.store.apply(emit_fn_sym, &.{mir_fn});

    // 5. Évaluer l'application
    const result_id = try heaven.evaluateExpr(app_id);

    // 6. Convertir le résultat en chaîne de caractères
    const qbe_output = try heaven.store.toString(result_id, allocator);
    defer allocator.free(qbe_output);

    // 7. Vérifier que la sortie QBE contient les éléments attendus
    try std.testing.expect(std.mem.indexOf(u8, qbe_output, "export function w $test_fn") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe_output, "%res = alloc4 4") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe_output, "ret w %res") != null);
}
