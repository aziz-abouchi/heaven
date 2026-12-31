const std = @import("std");
const expr = @import("expr");
const build_options = @import("build_options");

fn mkString(store: *expr.Store, value: []const u8) !expr.Id {
    const symbol = try store.interner.intern(value);
    return try store.lit(.{ .str = symbol });
}

pub fn mkReg(store: *expr.Store, name: []const u8) !expr.Id {
    return try store.apply(try store.sym("Reg"), &.{try mkString(store, name)});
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

pub fn mkConst(store: *expr.Store, dst: []const u8, value: i64) !expr.Id {
    const dst_reg = try mkReg(store, dst);
    const instr = try store.apply(try store.sym("ConstInstr"), &.{ dst_reg, try store.int(value) });
    return try store.apply(try store.sym("MkConst"), &.{instr});
}

pub fn mkBinop(store: *expr.Store, op: []const u8, dst: []const u8, lhs: []const u8, rhs: []const u8) !expr.Id {
    const instr = try store.apply(try store.sym("BinopInstr"), &.{
        try store.sym(op),
        try mkReg(store, dst),
        try mkReg(store, lhs),
        try mkReg(store, rhs),
    });
    return try store.apply(try store.sym("MkBinop"), &.{instr});
}

pub fn mkCmp(store: *expr.Store, op: []const u8, dst: []const u8, lhs: []const u8, rhs: []const u8) !expr.Id {
    const instr = try store.apply(try store.sym("CmpInstr"), &.{ try store.sym(op), try mkReg(store, dst), try mkReg(store, lhs), try mkReg(store, rhs) });
    return try store.apply(try store.sym("MkCmp"), &.{instr});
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

pub fn mkBlockId(store: *expr.Store, id: u32) !expr.Id {
    return try store.apply(try store.sym("BlockId"), &.{try store.int(@as(i64, @intCast(id)))});
}

pub fn mkPhiIncoming(store: *expr.Store, block: u32, value: []const u8) !expr.Id {
    return try store.apply(try store.sym("PhiIncoming"), &.{ try mkBlockId(store, block), try mkReg(store, value) });
}

pub fn mkPhi(store: *expr.Store, dst: []const u8, incoming: []const expr.Id) !expr.Id {
    var list = try store.sym("PNil");
    var i = incoming.len;
    while (i > 0) {
        i -= 1;
        list = try store.apply(try store.sym("PCons"), &.{ incoming[i], list });
    }
    const phi = try store.apply(try store.sym("PhiInstr"), &.{ try mkReg(store, dst), list });
    return try store.apply(try store.sym("CfgPhi"), &.{phi});
}

pub fn mkCfgInstrList(store: *expr.Store, instrs: []const expr.Id) !expr.Id {
    var list = try store.sym("CNil");
    var i = instrs.len;
    while (i > 0) {
        i -= 1;
        list = try store.apply(try store.sym("CCons"), &.{ instrs[i], list });
    }
    return list;
}

pub fn mkCfgBlock(store: *expr.Store, id: u32, instrs: expr.Id, terminator: expr.Id) !expr.Id {
    return try store.apply(try store.sym("CfgBlock"), &.{ try mkBlockId(store, id), instrs, terminator });
}

pub fn mkCfgBlockList(store: *expr.Store, blocks: []const expr.Id) !expr.Id {
    var list = try store.sym("BNil");
    var i = blocks.len;
    while (i > 0) {
        i -= 1;
        list = try store.apply(try store.sym("BCons"), &.{ blocks[i], list });
    }
    return list;
}

pub fn mkMirFn(store: *expr.Store, name: []const u8, params: []const []const u8, body: expr.Id) !expr.Id {
    var param_list = try store.sym("SNil");
    var i: usize = params.len;
    while (i > 0) {
        i -= 1;
        const param_name = try mkString(store, params[i]);
        param_list = try store.apply(try store.sym("SCons"), &.{ param_name, param_list });
    }
    const fn_name = try mkString(store, name);
    return try store.apply(try store.sym("MirFn"), &.{ fn_name, param_list, body });
}


fn validateQbe(allocator: std.mem.Allocator, source: []const u8) !void {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(.{ .sub_path = "program.ssa", .data = source });

    const qbe_path = build_options.qbe_path;
    std.fs.accessAbsolute(qbe_path, .{}) catch {
        const strict = std.process.hasEnvVar(std.testing.allocator, "HEAVEN_STRICT_QBE") catch false;
        if (strict) @panic("HEAVEN_STRICT_QBE=1 but QBE is missing");
        return error.SkipZigTest;
    };

    var child = std.process.Child.init(
        &.{ qbe_path, "-o", "program.s", "program.ssa" },
        allocator,
    );
    child.cwd_dir = tmp.dir;
    child.stdout_behavior = .Pipe;
    child.stderr_behavior = .Pipe;
    child.spawn() catch |err| return if (err == error.FileNotFound) error.SkipZigTest else err;

    const stdout_data = try child.stdout.?.readToEndAlloc(allocator, 64 * 1024);
    defer allocator.free(stdout_data);
    const stderr_data = try child.stderr.?.readToEndAlloc(allocator, 64 * 1024);
    defer allocator.free(stderr_data);
    const term = try child.wait();
    if (term.Exited != 0) {
        std.debug.print("QBE rejected Heaven output:\n{s}\n", .{stderr_data});
        return error.QbeRejectedHeavenOutput;
    }
}

fn astEqual(store: *expr.Store, a: expr.Id, b: expr.Id) bool {
    // Utilise l'égalité structurelle du Store : elle compare aussi les
    // littéraux String, contrairement à une comparaison via getInt.
    return expr.structuralEql(store, a, b);
}

test "Thin Bridge: mkAlloc AST fidelity" {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();
    
    var store = expr.Store.init(allocator);
    defer store.deinit();

    const generated = try mkAlloc(&store, "ptr", 8);

    const ptr_reg = try mkReg(&store, "ptr");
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

    const val_reg = try mkReg(&store, "val");
    const ptr_reg = try mkReg(&store, "ptr");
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

    const clos_reg = try mkReg(&store, "clos");
    const env_reg = try mkReg(&store, "env");
    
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
    
    const param_list = try store.apply(try store.sym("SCons"), &.{ try mkString(&store, "env"), try store.sym("SNil") });
    const expected_fn = try store.apply(try store.sym("MirFn"), &.{ try mkString(&store, "make_closure"), param_list, cons1 });

    try std.testing.expect(astEqual(&store, expected_fn, generated_fn));
}

// ============================================================
// TEST E2E : Thin Bridge + Émetteur Heaven (B3.3)
// ============================================================
const heaven_expr = @import("heaven_expr");

test "Thin Bridge E2E C04: SSA MIR arithmetic, bit and comparison corpus to QBE via Heaven emitter" {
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


    // 3. Charger le même corpus SSA C04 que le backend Zig.
    var corpus_instrs: std.ArrayListUnmanaged(expr.Id) = .{};
    defer corpus_instrs.deinit(allocator);
    const corpus = @embedFile("../../../tests/backend/mir_qbe_common.tsv");
    var expected: ?i64 = null;
    var lines = std.mem.splitScalar(u8, corpus, '\n');
    while (lines.next()) |line| {
        const trimmed = std.mem.trim(u8, line, " \t\r");
        if (trimmed.len == 0 or trimmed[0] == '#') continue;
        var fields = std.mem.tokenizeScalar(u8, trimmed, '|');
        const op = fields.next() orelse continue;
        if (std.mem.eql(u8, op, "const_int")) {
            const dst = fields.next() orelse return error.InvalidCorpus;
            const value = try std.fmt.parseInt(i64, fields.next() orelse return error.InvalidCorpus, 10);
            try corpus_instrs.append(allocator, try mkConst(heaven.store, dst, value));
        } else if (std.mem.eql(u8, op, "add")) {
            const dst = fields.next() orelse return error.InvalidCorpus;
            const lhs = fields.next() orelse return error.InvalidCorpus;
            const rhs = fields.next() orelse return error.InvalidCorpus;
            try corpus_instrs.append(allocator, try mkBinop(heaven.store, "Add", dst, lhs, rhs));
        } else if (std.mem.eql(u8, op, "div") or std.mem.eql(u8, op, "sub") or std.mem.eql(u8, op, "mul") or std.mem.eql(u8, op, "rem")) {
            const dst = fields.next() orelse return error.InvalidCorpus;
            const lhs = fields.next() orelse return error.InvalidCorpus;
            const rhs = fields.next() orelse return error.InvalidCorpus;
            const binop = if (std.mem.eql(u8, op, "div")) "Div" else if (std.mem.eql(u8, op, "mul")) "Mul" else if (std.mem.eql(u8, op, "rem")) "Rem" else "Sub";
            try corpus_instrs.append(allocator, try mkBinop(heaven.store, binop, dst, lhs, rhs));
        } else if (std.mem.eql(u8, op, "band") or std.mem.eql(u8, op, "bor") or std.mem.eql(u8, op, "shl") or std.mem.eql(u8, op, "shr")) {
            const dst = fields.next() orelse return error.InvalidCorpus;
            const lhs = fields.next() orelse return error.InvalidCorpus;
            const rhs = fields.next() orelse return error.InvalidCorpus;
            const binop = if (std.mem.eql(u8, op, "band")) "And" else if (std.mem.eql(u8, op, "bor")) "Or" else if (std.mem.eql(u8, op, "shl")) "Shl" else "Shr";
            try corpus_instrs.append(allocator, try mkBinop(heaven.store, binop, dst, lhs, rhs));
        } else if (std.mem.eql(u8, op, "cmp_lt") or std.mem.eql(u8, op, "cmp_eq")) {
            const dst = fields.next() orelse return error.InvalidCorpus;
            const lhs = fields.next() orelse return error.InvalidCorpus;
            const rhs = fields.next() orelse return error.InvalidCorpus;
            const cmpop = if (std.mem.eql(u8, op, "cmp_lt")) "Lt" else "Eq";
            try corpus_instrs.append(allocator, try mkCmp(heaven.store, cmpop, dst, lhs, rhs));
        } else if (std.mem.eql(u8, op, "ret")) {
            const reg = fields.next() orelse return error.InvalidCorpus;
            try corpus_instrs.append(allocator, try mkRet(heaven.store, reg));
        } else if (std.mem.eql(u8, op, "expected")) {
            expected = try std.fmt.parseInt(i64, fields.next() orelse return error.InvalidCorpus, 10);
        } else {
            return error.UnsupportedCorpusOpcode;
        }
    }
    try std.testing.expectEqual(@as(?i64, 1), expected);
    const body_list = try mkInstrList(heaven.store, corpus_instrs.items);
    const mir_fn = try mkMirFn(heaven.store, "test_fn", &.{}, body_list);

    // 4. Construire l'application : (emit_fn <mir_fn>)
    const emit_fn_sym = try heaven.store.sym("emit_fn");
    const app_id = try heaven.store.apply(emit_fn_sym, &.{mir_fn});

    // 5. Évaluer l'application
    const result_id = try heaven.evaluateExpr(app_id);

    // 6. Convertir le résultat en chaîne de caractères
    const qbe_output = try heaven.store.toString(result_id, allocator);
    defer allocator.free(qbe_output);

    // Validation par le parseur QBE réel, pas seulement par snapshots texte.
    try validateQbe(allocator, qbe_output);

    // 7. Vérifier le sous-ensemble commun QBE i64.
    try std.testing.expect(std.mem.indexOf(u8, qbe_output, "export function l $test_fn()") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe_output, "%x =l copy 100") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe_output, "%y =l copy 2") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe_output, "%v_div =l div %x, %y") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe_output, "%v_mul =l mul %v_div, %y") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe_output, "%v_rem =l rem %x, %z") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe_output, "%v_sub =l sub %v_mul, %v_rem") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe_output, "%v_and =l and %v_sub, %z") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe_output, "%v_or =l or %v_and, %y") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe_output, "%v_shl =l shl %v_or, %y") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe_output, "%v_shr =l sar %v_shl, %y") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe_output, "%t_cmp_v_lt =w csltl %z, %y") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe_output, "%v_lt =l extsw %t_cmp_v_lt") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe_output, "%t_cmp_v_eq =w ceql %y, %y") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe_output, "%v_eq =l extsw %t_cmp_v_eq") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe_output, "%result =l and %v_lt, %v_eq") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe_output, "ret %result") != null);

    // 8. Build an actual four-block Heaven CFG with a two-input phi.
    const cond_const = try mkConst(heaven.store, "cond", 1);
    const cond_op = try heaven.store.apply(try heaven.store.sym("CfgOp"), &.{cond_const});
    const b0_instrs = try mkCfgInstrList(heaven.store, &.{cond_op});
    const branch = try heaven.store.apply(try heaven.store.sym("TermBranch"), &.{
        try mkReg(heaven.store, "cond"), try mkBlockId(heaven.store, 1), try mkBlockId(heaven.store, 2),
    });
    const b0 = try mkCfgBlock(heaven.store, 0, b0_instrs, branch);

    const left_const = try mkConst(heaven.store, "left", 11);
    const left_op = try heaven.store.apply(try heaven.store.sym("CfgOp"), &.{left_const});
    const b1_instrs = try mkCfgInstrList(heaven.store, &.{left_op});
    const jump_b3 = try heaven.store.apply(try heaven.store.sym("TermJump"), &.{try mkBlockId(heaven.store, 3)});
    const b1 = try mkCfgBlock(heaven.store, 1, b1_instrs, jump_b3);

    const right_const = try mkConst(heaven.store, "right", 22);
    const right_op = try heaven.store.apply(try heaven.store.sym("CfgOp"), &.{right_const});
    const b2_instrs = try mkCfgInstrList(heaven.store, &.{right_op});
    const b2 = try mkCfgBlock(heaven.store, 2, b2_instrs, jump_b3);

    const incoming = [_]expr.Id{
        try mkPhiIncoming(heaven.store, 1, "left"),
        try mkPhiIncoming(heaven.store, 2, "right"),
    };
    const phi_op = try mkPhi(heaven.store, "merged", &incoming);
    const b3_instrs = try mkCfgInstrList(heaven.store, &.{phi_op});
    const ret_merged = try heaven.store.apply(try heaven.store.sym("TermRet"), &.{try mkReg(heaven.store, "merged")});
    const b3 = try mkCfgBlock(heaven.store, 3, b3_instrs, ret_merged);

    const cfg_blocks = try mkCfgBlockList(heaven.store, &.{ b0, b1, b2, b3 });
    const cfg_fn = try heaven.store.apply(try heaven.store.sym("CfgMirFn"), &.{
        try mkString(heaven.store, "cfg_phi"), try heaven.store.sym("SNil"),
        try heaven.store.sym("SNil"), cfg_blocks,
    });
    const emit_cfg_sym = try heaven.store.sym("emit_cfg_fn");
    const cfg_app = try heaven.store.apply(emit_cfg_sym, &.{cfg_fn});
    const cfg_result = try heaven.evaluateExpr(cfg_app);
    const cfg_qbe = try heaven.store.toString(cfg_result, allocator);
    defer allocator.free(cfg_qbe);
    try validateQbe(allocator, cfg_qbe);
    try std.testing.expect(std.mem.indexOf(u8, cfg_qbe, "jnz %cond, @b1, @b2") != null);
    try std.testing.expect(std.mem.indexOf(u8, cfg_qbe, "%merged =l phi @b1 %left, @b2 %right") != null);
    try std.testing.expect(std.mem.indexOf(u8, cfg_qbe, "ret %merged") != null);
}
