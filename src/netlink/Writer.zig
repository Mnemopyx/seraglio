//! Encodes netlink messages into a buffer the caller owns.
//!
//! Lengths are filled in when a message or nested attribute is closed, so
//! nothing is allocated or copied twice.

const std = @import("std");
const uapi = @import("uapi");

const Writer = @This();

buffer: []u8,
len: usize = 0,

pub const Error = error{ BufferFull, AttributeTooLong };

/// The start of something whose length isn't known yet.
pub const Open = enum(usize) { _ };

pub fn written(w: *const Writer) []u8 {
    return w.buffer[0..w.len];
}

pub fn beginMessage(w: *Writer, kind: u16, flags: u16, sequence: u32) Error!Open {
    const start = w.len;
    try w.append(std.mem.asBytes(&uapi.struct_nlmsghdr{
        .nlmsg_len = 0,
        .nlmsg_type = kind,
        .nlmsg_flags = flags,
        .nlmsg_seq = sequence,
        .nlmsg_pid = 0,
    }));
    return @fromBackingInt(start);
}

pub fn endMessage(w: *Writer, open: Open) void {
    const start = @backingInt(open);
    std.mem.writeInt(u32, w.buffer[start..][0..4], @intCast(w.len - start), .native);
}

/// Appends bytes and pads to the alignment netlink requires.
pub fn append(w: *Writer, bytes: []const u8) Error!void {
    const padded = std.mem.alignForward(usize, bytes.len, uapi.NLMSG_ALIGNTO);
    if (w.buffer.len - w.len < padded) return error.BufferFull;
    @memcpy(w.buffer[w.len..][0..bytes.len], bytes);
    @memset(w.buffer[w.len + bytes.len ..][0 .. padded - bytes.len], 0);
    w.len += padded;
}

pub fn attribute(w: *Writer, kind: u16, parts: []const []const u8) Error!void {
    var len: usize = @sizeOf(uapi.struct_nlattr);
    for (parts) |part| len += part.len;
    const padded = std.mem.alignForward(usize, len, uapi.NLMSG_ALIGNTO);
    if (w.buffer.len - w.len < padded) return error.BufferFull;

    const out = w.buffer[w.len..][0..padded];
    writeAttributeHeader(out[0..4], kind, std.math.cast(u16, len) orelse return error.AttributeTooLong);
    var at: usize = 4;
    for (parts) |part| {
        @memcpy(out[at..][0..part.len], part);
        at += part.len;
    }
    @memset(out[at..], 0);
    w.len += padded;
}

/// Netfilter integers are big-endian on every machine.
pub fn attributeInt(w: *Writer, kind: u16, T: type, value: T) Error!void {
    var bytes: [@sizeOf(T)]u8 = undefined;
    std.mem.writeInt(T, &bytes, value, .big);
    try w.attribute(kind, &.{&bytes});
}

pub fn attributeString(w: *Writer, kind: u16, string: []const u8) Error!void {
    try w.attribute(kind, &.{ string, "\x00" });
}

pub fn beginNested(w: *Writer, kind: u16) Error!Open {
    const start = w.len;
    try w.attribute(kind | @as(u16, uapi.NLA_F_NESTED), &.{});
    return @fromBackingInt(start);
}

pub fn endNested(w: *Writer, open: Open) Error!void {
    const start = @backingInt(open);
    const len = std.math.cast(u16, w.len - start) orelse return error.AttributeTooLong;
    std.mem.writeInt(u16, w.buffer[start..][0..2], len, .native);
}

fn writeAttributeHeader(out: *[4]u8, kind: u16, len: u16) void {
    std.mem.writeInt(u16, out[0..2], len, .native);
    std.mem.writeInt(u16, out[2..4], kind, .native);
}
