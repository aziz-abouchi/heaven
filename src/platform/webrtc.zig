// src/platform/webrtc.zig
// Pont WebRTC — déclarations externes directes (pattern tcc.zig).
// Les symboles sont fournis soit par webrtc_impl.cpp (-Dnetwork=true),
// soit par webrtc_stub.c (-Dnetwork=false).

const std = @import("std");

pub const RTCMessageCallback = *const fn ([*c]const u8, [*c]const u8, usize) callconv(.c) void;

extern fn rtc_init(on_message: RTCMessageCallback) c_int;
extern fn rtc_send(remote_peer_id: [*c]const u8, data: [*c]const u8, len: usize) c_int;
extern fn rtc_poll() void;
extern fn rtc_get_local_sdp() [*c]const u8;
extern fn rtc_set_remote_sdp(sdp: [*c]const u8) void;

pub const WebRTC = struct {
    pub fn init(on_message: RTCMessageCallback) !void {
        if (rtc_init(on_message) != 0) {
            return error.WebRTCInitFailed;
        }
    }

    pub fn tick() void {
        rtc_poll();
    }

    pub fn send(peer_id: []const u8, data: []const u8) !void {
        if (rtc_send(peer_id.ptr, data.ptr, data.len) != 0) {
            return error.SendFailed;
        }
    }

    pub fn getLocalSdp() []const u8 {
        const sdp = rtc_get_local_sdp();
        return if (sdp) |s| std.mem.span(s) else "";
    }

    pub fn setRemoteSdp(sdp: []const u8) void {
        rtc_set_remote_sdp(sdp.ptr);
    }
};


// ─── Heaven native RTC API ───
// ABI versionnée. Les buffers reçus dans les callbacks sont empruntés :
// ils doivent être copiés avant le retour du callback.

pub const PeerId = [16]u8;

pub const Role = enum(c_int) {
    initiator = 1,
    receiver = 2,
};

pub const State = enum(c_int) {
    new = 0,
    connecting = 1,
    connected = 2,
    disconnected = 3,
    failed = 4,
    closed = 5,
};

pub const DescriptionCallback = *const fn (
    [*c]const u8,
    [*c]const u8,
    usize,
    [*c]const u8,
    usize,
) callconv(.c) void;

pub const CandidateCallback = *const fn (
    [*c]const u8,
    [*c]const u8,
    usize,
    [*c]const u8,
    usize,
) callconv(.c) void;

pub const StateCallback = *const fn (
    [*c]const u8,
    c_int,
) callconv(.c) void;

pub const MessageCallback = *const fn (
    [*c]const u8,
    [*c]const u8,
    usize,
) callconv(.c) void;

pub const ErrorCallback = *const fn (
    [*c]const u8,
    [*c]const u8,
    usize,
) callconv(.c) void;

extern fn heaven_rtc_init(
    DescriptionCallback,
    CandidateCallback,
    StateCallback,
    MessageCallback,
    ErrorCallback,
) c_int;

extern fn heaven_rtc_peer_create([*]const u8, c_int) c_int;

extern fn heaven_rtc_set_remote_description(
    [*]const u8,
    [*]const u8,
    usize,
    [*]const u8,
    usize,
) c_int;

extern fn heaven_rtc_add_remote_candidate(
    [*]const u8,
    [*]const u8,
    usize,
    [*]const u8,
    usize,
) c_int;

extern fn heaven_rtc_send([*]const u8, [*]const u8, usize) c_int;
extern fn heaven_rtc_peer_close([*]const u8) c_int;
extern fn heaven_rtc_deinit() void;

pub const NativeWebRTC = struct {
    fn check(result: c_int) !void {
        if (result != 0) return error.WebRTCOperationFailed;
    }

    pub fn init(
        on_description: DescriptionCallback,
        on_candidate: CandidateCallback,
        on_state: StateCallback,
        on_message: MessageCallback,
        on_error: ErrorCallback,
    ) !void {
        try check(heaven_rtc_init(
            on_description,
            on_candidate,
            on_state,
            on_message,
            on_error,
        ));
    }

    pub fn createPeer(peer_id: *const PeerId, role: Role) !void {
        try check(heaven_rtc_peer_create(peer_id, @intFromEnum(role)));
    }

    pub fn setRemoteDescription(
        peer_id: *const PeerId,
        sdp: []const u8,
        description_type: []const u8,
    ) !void {
        try check(heaven_rtc_set_remote_description(
            peer_id,
            sdp.ptr,
            sdp.len,
            description_type.ptr,
            description_type.len,
        ));
    }

    pub fn addRemoteCandidate(
        peer_id: *const PeerId,
        candidate: []const u8,
        mid: []const u8,
    ) !void {
        try check(heaven_rtc_add_remote_candidate(
            peer_id,
            candidate.ptr,
            candidate.len,
            mid.ptr,
            mid.len,
        ));
    }

    pub fn send(peer_id: *const PeerId, data: []const u8) !void {
        try check(heaven_rtc_send(peer_id, data.ptr, data.len));
    }

    pub fn closePeer(peer_id: *const PeerId) !void {
        try check(heaven_rtc_peer_close(peer_id));
    }

    pub fn deinit() void {
        heaven_rtc_deinit();
    }
};
