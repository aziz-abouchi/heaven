// TEMPORAIREMENT DÉSACTIVÉ : Dette technique reportée (voir _claims_vs_reality.md)
// Le dump S-expr canonique est validé au niveau du core (sexpr_dump.zig).
pub fn runDumpSexpr(allocator: anytype, file_path: []const u8, diag: bool) anyerror!void {
    _ = allocator; _ = file_path; _ = diag;
    @panic("dump-sexpr is temporarily disabled pending technical debt cleanup");
}
