// src/platform/tls.zig — TLS via OpenSSL FFI (2026-10-20)
// Minimal : extern fns manuelles (pas de @cImport, pas besoin des headers).
// Voir DECISIONS.md D-SH1.

const std = @import("std");

// Opaque pointers OpenSSL
pub const SSL_CTX = opaque {};
pub const SSL = opaque {};

// Methods
extern fn TLS_client_method() *const anyopaque;

// Context
extern fn SSL_CTX_new(method: *const anyopaque) ?*SSL_CTX;
extern fn SSL_CTX_free(ctx: ?*SSL_CTX) void;
extern fn SSL_CTX_set_default_verify_paths(ctx: *SSL_CTX) c_int;

// Connection
extern fn SSL_new(ctx: *SSL_CTX) ?*SSL;
extern fn SSL_set_fd(ssl: *SSL, fd: c_int) c_int;
extern fn SSL_connect(ssl: *SSL) c_int;
extern fn SSL_get_error(ssl: *const SSL, ret: c_int) c_int;
extern fn SSL_ctrl(ssl: *SSL, cmd: c_int, larg: c_long, parg: ?*anyopaque) c_long;
extern fn SSL_set1_host(ssl: *SSL, hostname: [*:0]const u8) c_int;
extern fn SSL_get_verify_result(ssl: *const SSL) c_long;

// I/O
extern fn SSL_read(ssl: *SSL, buf: [*]u8, num: c_int) c_int;
extern fn SSL_write(ssl: *SSL, buf: [*]const u8, num: c_int) c_int;

// Shutdown
extern fn SSL_shutdown(ssl: *SSL) c_int;
extern fn SSL_free(ssl: *SSL) void;

// SSL_get_error codes (OpenSSL)
pub const SSL_ERROR_WANT_READ: c_int = 2;
pub const SSL_ERROR_WANT_WRITE: c_int = 3;
pub const SSL_ERROR_ZERO_RETURN: c_int = 6;
pub const SSL_ERROR_SYSCALL: c_int = 5;

// SNI : SSL_ctrl(ssl, SSL_CTRL_SET_TLSEXT_HOSTNAME, TLSEXT_NAMETYPE_host_name, hostname)
pub const SSL_CTRL_SET_VERIFY: c_int = 9;
pub const SSL_VERIFY_PEER: c_long = 1;
pub const X509_V_OK: c_long = 0;
pub const SSL_CTRL_SET_TLSEXT_HOSTNAME: c_int = 55;
pub const TLSEXT_NAMETYPE_host_name: c_long = 0;

pub fn setSni(ssl: *SSL, hostname: [*:0]const u8) bool {
    return SSL_ctrl(ssl, SSL_CTRL_SET_TLSEXT_HOSTNAME, TLSEXT_NAMETYPE_host_name, @constCast(@ptrCast(hostname))) == 1;
}

// Test : TLS_client_method doit etre non-null. Linkage = OK.
test "openssl: TLS_client_method disponible" {
    const m = TLS_client_method();
    try std.testing.expect(@intFromPtr(m) != 0);
}

test "openssl: default trust paths and hostname verification APIs link" {
    const ctx = SSL_CTX_new(TLS_client_method()) orelse return error.TestUnexpectedResult;
    defer SSL_CTX_free(ctx);
    try std.testing.expectEqual(@as(c_int, 1), SSL_CTX_set_default_verify_paths(ctx));
    const ssl = SSL_new(ctx) orelse return error.TestUnexpectedResult;
    defer SSL_free(ssl);
    try std.testing.expectEqual(@as(c_long, 1), SSL_ctrl(ssl, SSL_CTRL_SET_VERIFY, SSL_VERIFY_PEER, null));
    try std.testing.expect(setSni(ssl, "example.org"));
    try std.testing.expectEqual(@as(c_int, 1), SSL_set1_host(ssl, "example.org"));
}

test "openssl: SSL_CTX_new + free" {
    const m = TLS_client_method();
    const ctx = SSL_CTX_new(m);
    try std.testing.expect(ctx != null);
    SSL_CTX_free(ctx);
}

// ═══ API haut niveau ═══

pub const TlsError = error{
    InitFailed,
    ConnectFailed,
    ReadFailed,
    WriteFailed,
};

pub const TlsConn = struct {
    ssl: *SSL,
    ctx: *SSL_CTX,
};

// Ouvre une connexion TLS sur un fd TCP deja connecte.
// hostname : SNI et verification stricte du certificat pour ce nom.
pub fn connect(fd: i64, hostname: [*:0]const u8) TlsError!TlsConn {
    const method = TLS_client_method();
    const ctx = SSL_CTX_new(method) orelse return error.InitFailed;
    errdefer SSL_CTX_free(ctx);
    if (SSL_CTX_set_default_verify_paths(ctx) != 1) return error.InitFailed;

    const ssl = SSL_new(ctx) orelse return error.InitFailed;
    errdefer SSL_free(ssl);

    // Require a trusted certificate chain and an exact hostname match.
    if (SSL_ctrl(ssl, SSL_CTRL_SET_VERIFY, SSL_VERIFY_PEER, null) != 1) return error.ConnectFailed;
    if (!setSni(ssl, hostname)) return error.ConnectFailed;
    if (SSL_set1_host(ssl, hostname) != 1) return error.ConnectFailed;

    if (SSL_set_fd(ssl, @intCast(fd)) != 1) return error.ConnectFailed;
    if (SSL_connect(ssl) != 1) return error.ConnectFailed;
    if (SSL_get_verify_result(ssl) != X509_V_OK) return error.ConnectFailed;

    return .{ .ssl = ssl, .ctx = ctx };
}

pub fn write(conn: *TlsConn, data: []const u8) TlsError!usize {
    if (data.len == 0) return 0;
    const n = SSL_write(conn.ssl, data.ptr, @intCast(@min(data.len, std.math.maxInt(c_int))));
    if (n <= 0) return error.WriteFailed;
    return @intCast(n);
}

pub fn read(conn: *TlsConn, buf: []u8) TlsError!usize {
    if (buf.len == 0) return 0;
    var spins: u32 = 0;
    while (spins < 1000) : (spins += 1) {
        const n = SSL_read(conn.ssl, buf.ptr, @intCast(@min(buf.len, std.math.maxInt(c_int))));
        if (n > 0) return @intCast(n);
        const err = SSL_get_error(conn.ssl, n);
        if (err == SSL_ERROR_WANT_READ or err == SSL_ERROR_WANT_WRITE) {
            std.Thread.sleep(1_000_000); // 1ms
            continue;
        }
        if (err == SSL_ERROR_ZERO_RETURN) return 0; // EOF propre
        if (err == SSL_ERROR_SYSCALL and n == 0) return 0; // EOF sur close
        return error.ReadFailed;
    }
    return error.ReadFailed;
}

pub fn close(conn: *TlsConn) void {
    _ = SSL_shutdown(conn.ssl);
    SSL_free(conn.ssl);
    SSL_CTX_free(conn.ctx);
}

