//! A netlink connection to the netfilter part of the kernel.
//!
//! Used by one caller at a time. Each send first discards replies left over
//! from an exchange that was abandoned.

const std = @import("std");
const linux = std.os.linux;
const uapi = @import("uapi");
const reader = @import("reader.zig");

const Socket = @This();

fd: linux.fd_t,

pub const Error = error{
    PermissionDenied,
    NotSupported,
    OutOfMemory,
    MessageTooLong,
    /// The kernel had more to say than the socket could hold.
    Overrun,
    /// A reply was larger than the buffer given for it.
    BufferTooSmall,
    Unexpected,
};

pub fn open() Error!Socket {
    const result = linux.socket(
        linux.AF.NETLINK,
        linux.SOCK.RAW | linux.SOCK.CLOEXEC,
        linux.NETLINK.NETFILTER,
    );
    const socket: Socket = .{ .fd = @intCast(try check(result)) };
    errdefer socket.close();
    // Errors then arrive without a copy of the message that caused them.
    const on: c_int = 1;
    _ = try check(linux.setsockopt(
        socket.fd,
        linux.SOL.NETLINK,
        uapi.NETLINK_CAP_ACK,
        std.mem.asBytes(&on),
        @sizeOf(c_int),
    ));
    return socket;
}

pub fn close(socket: Socket) void {
    _ = linux.close(socket.fd);
}

pub fn send(socket: Socket, bytes: []const u8) Error!void {
    var scrap: [1]u8 = undefined;
    while (true) {
        _ = socket.receive(&scrap, .poll) catch |err| switch (err) {
            error.BufferTooSmall, error.Overrun => continue,
            else => |e| return e,
        } orelse break;
    }
    const kernel: linux.sockaddr.nl = .{ .pid = 0, .groups = 0 };
    while (true) {
        const result = linux.sendto(socket.fd, bytes.ptr, bytes.len, 0, @ptrCast(&kernel), @sizeOf(linux.sockaddr.nl));
        if (linux.errno(result) == .INTR) continue;
        _ = try check(result);
        return;
    }
}

pub const Wait = enum { block, poll };

/// The next datagram from the kernel, or null when polling and there is none.
pub fn receive(socket: Socket, buffer: []u8, wait: Wait) Error!?[]const u8 {
    const flags: u32 = linux.MSG.TRUNC | @as(u32, if (wait == .poll) linux.MSG.DONTWAIT else 0);
    while (true) {
        var from: linux.sockaddr.nl = undefined;
        var from_len: linux.socklen_t = @sizeOf(linux.sockaddr.nl);
        const result = linux.recvfrom(socket.fd, buffer.ptr, buffer.len, flags, @ptrCast(&from), &from_len);
        switch (linux.errno(result)) {
            .INTR => continue,
            .AGAIN => return null,
            else => {},
        }
        const len = try check(result);
        // Other processes can write to a netlink socket too.
        if (from.pid != 0) continue;
        if (len > buffer.len) return error.BufferTooSmall;
        return buffer[0..len];
    }
}

/// Replies to a request, up to the kernel's end marker. The request must ask
/// for a dump or an acknowledgement, or there won't be one.
pub const Replies = struct {
    socket: Socket,
    buffer: []u8,
    pending: reader.Messages = .{},
    interrupted: bool = false,

    pub const Error = Socket.Error || reader.Error || error{
        NotFound,
        /// The data changed while it was being read, so it may be inconsistent.
        Interrupted,
    };

    /// The message is valid until the next call.
    pub fn next(replies: *Replies) Replies.Error!?reader.Message {
        while (true) {
            const message = try replies.pending.next() orelse {
                const bytes = try replies.socket.receive(replies.buffer, .block);
                replies.pending = .{ .bytes = bytes.? };
                continue;
            };
            if (message.flags & uapi.NLM_F_DUMP_INTR != 0) replies.interrupted = true;
            switch (message.kind) {
                uapi.NLMSG_ERROR, uapi.NLMSG_DONE => {
                    switch (try status(message)) {
                        .SUCCESS => {},
                        .NOENT => return error.NotFound,
                        else => |code| return fail(code),
                    }
                    return if (replies.interrupted) error.Interrupted else null;
                },
                else => return message,
            }
        }
    }
};

pub fn request(socket: Socket, bytes: []const u8, buffer: []u8) Error!Replies {
    try socket.send(bytes);
    return .{ .socket = socket, .buffer = buffer };
}

/// What an error, acknowledgement or end-of-dump message reports.
pub fn status(message: reader.Message) reader.Error!linux.E {
    if (message.body.len < 4) return error.Malformed;
    const code = reader.readNative(i32, message.body, 0);
    if (code > 0 or code <= -4096) return error.Malformed;
    return @fromBackingInt(@intCast(-code));
}

fn check(result: usize) Error!usize {
    const code = linux.errno(result);
    return if (code == .SUCCESS) result else fail(code);
}

fn fail(code: linux.E) Error {
    return switch (code) {
        .PERM, .ACCES => error.PermissionDenied,
        .PROTONOSUPPORT, .OPNOTSUPP, .AFNOSUPPORT => error.NotSupported,
        .NOMEM => error.OutOfMemory,
        .MSGSIZE => error.MessageTooLong,
        .NOBUFS => error.Overrun,
        else => error.Unexpected,
    };
}
