const std = @import("std");
const platform = @import("platform");

pub const SignalingServer = struct {
    port: u16,
    peers: std.StringHashMap(PeerInfo),
    allocator: std.mem.Allocator,
    exiting: *const std.atomic.Value(bool),
    peers_mutex: std.Thread.Mutex = .{},
    active_clients: std.atomic.Value(usize) = std.atomic.Value(usize).init(0),

    pub const PeerInfo = struct {
        id: []const u8,
        connected_at: i64,
        last_seen: i64,
    };

    pub fn init(
        allocator: std.mem.Allocator,
        port: u16,
        exiting: *const std.atomic.Value(bool),
    ) SignalingServer {
        return .{
            .port = port,
            .peers = std.StringHashMap(PeerInfo).init(allocator),
            .allocator = allocator,
            .exiting = exiting,
        };
    }

    pub fn run(self: *SignalingServer) !void {
        const address = std.net.Address.parseIp4("0.0.0.0", self.port) catch return;
        var server = address.listen(.{ .reuse_address = true }) catch |err| {
            platform.io.print("[Signal] Listen error: {}\n", .{err});
            return;
        };
        defer server.deinit();

        try platform.setNonBlocking(server.stream.handle);

        platform.io.print("[Signal] Server listening on port {}\n", .{self.port});

        while (!self.exiting.load(.acquire)) {
            const conn = server.accept() catch |err| {
                if (err == error.WouldBlock) {
                    platform.Thread.sleep(10 * std.time.ns_per_ms);
                    continue;
                }
                if (self.exiting.load(.acquire)) break;
                platform.Thread.sleep(10 * std.time.ns_per_ms);
                continue;
            };

            platform.setNonBlocking(conn.stream.handle) catch {
                conn.stream.close();
                continue;
            };

            _ = self.active_clients.fetchAdd(1, .acq_rel);
            const thread = platform.Thread.spawn(
                .{},
                handleClient,
                .{ self, conn },
            ) catch {
                _ = self.active_clients.fetchSub(1, .acq_rel);
                conn.stream.close();
                continue;
            };
            thread.detach();
        }

        // Les clients non bloquants observent exiting et terminent.
        while (self.active_clients.load(.acquire) != 0) {
            platform.Thread.sleep(10 * std.time.ns_per_ms);
        }

        platform.io.print("[Signal] Server shutting down\n", .{});
    }

    fn registerPeer(self: *SignalingServer, peer_id: []const u8) void {
        const owned_id = self.allocator.dupe(u8, peer_id) catch return;
        const now = std.time.milliTimestamp();

        self.peers_mutex.lock();
        defer self.peers_mutex.unlock();

        if (self.peers.getEntry(peer_id)) |entry| {
            entry.value_ptr.last_seen = now;
            self.allocator.free(owned_id);
            return;
        }

        self.peers.put(owned_id, .{
            .id = owned_id,
            .connected_at = now,
            .last_seen = now,
        }) catch {
            self.allocator.free(owned_id);
        };
    }

    fn writeAllInterruptible(
        stream: std.net.Stream,
        bytes: []const u8,
        exiting: *const std.atomic.Value(bool),
    ) !void {
        var offset: usize = 0;
        while (offset < bytes.len) {
            if (exiting.load(.acquire)) return error.ShuttingDown;

            const n = stream.write(bytes[offset..]) catch |err| {
                if (err == error.WouldBlock) {
                    platform.Thread.sleep(std.time.ns_per_ms);
                    continue;
                }
                return err;
            };

            if (n == 0) return error.ConnectionClosed;
            offset += n;
        }
    }

    fn handleClient(self: *SignalingServer, conn: std.net.Server.Connection) void {
        defer {
            conn.stream.close();
            _ = self.active_clients.fetchSub(1, .acq_rel);
        }

        var buf: [4096]u8 = undefined;

        while (!self.exiting.load(.acquire)) {
            const n = conn.stream.read(&buf) catch |err| {
                if (err == error.WouldBlock) {
                    platform.Thread.sleep(10 * std.time.ns_per_ms);
                    continue;
                }
                break;
            };
            if (n == 0) break;

            const request = buf[0..n];

            if (std.mem.indexOf(u8, request, "\"type\":\"register\"") != null) {
                if (extractJsonField(request, "peer_id")) |peer_id| {
                    self.registerPeer(peer_id);

                    var response_buf: [2048]u8 = undefined;
                    const response = buildPeerList(self, &response_buf);
                    if (self.exiting.load(.acquire)) break;
                    writeAllInterruptible(conn.stream, response, self.exiting) catch {};
                }
            } else if (
                std.mem.indexOf(u8, request, "\"type\":\"offer\"") != null or
                std.mem.indexOf(u8, request, "\"type\":\"answer\"") != null or
                std.mem.indexOf(u8, request, "\"type\":\"ice\"") != null
            ) {
                if (extractJsonField(request, "target")) |target_id| {
                    // TODO : maintenir les connexions persistantes et
                    // implémenter le forwarding offer/answer/ICE.
                    platform.io.print("[Signal] Forward to {s}\n", .{target_id});
                }
            }
        }
    }

    pub fn deinit(self: *SignalingServer) void {
        // run() doit avoir terminé et son thread doit avoir été joint.
        self.peers_mutex.lock();
        defer self.peers_mutex.unlock();

        var it = self.peers.iterator();
        while (it.next()) |entry| {
            self.allocator.free(entry.value_ptr.id);
        }
        self.peers.deinit();
    }

    fn extractJsonField(json: []const u8, field: []const u8) ?[]const u8 {
        const key = std.fmt.allocPrint(
            std.heap.page_allocator,
            "\"{s}\":\"",
            .{field},
        ) catch return null;
        defer std.heap.page_allocator.free(key);

        const start = std.mem.indexOf(u8, json, key) orelse return null;
        const value_start = start + key.len;
        const end = std.mem.indexOfPos(u8, json, value_start, "\"") orelse return null;
        return json[value_start..end];
    }

    fn buildPeerList(self: *SignalingServer, buf: []u8) []const u8 {
        self.peers_mutex.lock();
        defer self.peers_mutex.unlock();

        var fbs = std.io.fixedBufferStream(buf);
        const writer = fbs.writer();

        writer.writeAll("{\"type\":\"peer_list\",\"peers\":[") catch {};
        var first = true;
        var it = self.peers.iterator();
        while (it.next()) |entry| {
            if (!first) writer.writeAll(",") catch {};
            first = false;
            writer.print("\"{s}\"", .{entry.value_ptr.id}) catch {};
        }
        writer.writeAll("]}") catch {};

        return fbs.getWritten();
    }
};
