// ─── process / thread / misc ───────────────────────────────────
pub const ProcessResult = struct { exit_code: u32 };
pub fn spawnProcess(_: std.mem.Allocator, _: []const []const u8) !ProcessResult {
    return error.Unsupported;
}
pub const process = struct {
    pub const ProcessResult = @This().ProcessResult;
    pub const spawnProcess = @This().spawnProcess;
};