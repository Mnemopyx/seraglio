//! Decodes netlink messages in place. Lengths come from outside, so each one
//! is checked before use.

const std = @import("std");
const uapi = @import("uapi");

pub const Error = error{Malformed};

pub const Message = struct {
    kind: u16,
    flags: u16,
    sequence: u32,
    body: []const u8,
};

pub const Messages = struct {
    bytes: []const u8 = &.{},

    pub fn next(it: *Messages) Error!?Message {
        const header_len = @sizeOf(uapi.struct_nlmsghdr);
        if (it.bytes.len == 0) return null;
        if (it.bytes.len < header_len) return error.Malformed;
        const len = readNative(u32, it.bytes, 0);
        if (len < header_len or len > it.bytes.len) return error.Malformed;
        defer it.bytes = skip(it.bytes, len);
        return .{
            .kind = readNative(u16, it.bytes, 4),
            .flags = readNative(u16, it.bytes, 6),
            .sequence = readNative(u32, it.bytes, 8),
            .body = it.bytes[header_len..len],
        };
    }
};

pub const Attribute = struct {
    kind: u16,
    value: []const u8,

    pub fn int(a: Attribute, T: type) Error!T {
        if (a.value.len != @sizeOf(T)) return error.Malformed;
        return std.mem.readInt(T, a.value[0..@sizeOf(T)], .big);
    }

    pub fn string(a: Attribute) Error![]const u8 {
        const end = std.mem.findScalar(u8, a.value, 0) orelse return error.Malformed;
        return a.value[0..end];
    }

    pub fn nested(a: Attribute) Attributes {
        return .{ .bytes = a.value };
    }
};

pub const Attributes = struct {
    bytes: []const u8 = &.{},

    pub fn next(it: *Attributes) Error!?Attribute {
        const header_len = @sizeOf(uapi.struct_nlattr);
        if (it.bytes.len == 0) return null;
        if (it.bytes.len < header_len) return error.Malformed;
        const len = readNative(u16, it.bytes, 0);
        if (len < header_len or len > it.bytes.len) return error.Malformed;
        defer it.bytes = skip(it.bytes, len);
        return .{
            .kind = readNative(u16, it.bytes, 2) & @as(u16, @intCast(uapi.NLA_TYPE_MASK & 0xffff)),
            .value = it.bytes[header_len..len],
        };
    }
};

pub fn readNative(T: type, bytes: []const u8, offset: usize) T {
    return std.mem.readInt(T, bytes[offset..][0..@sizeOf(T)], .native);
}

/// The last item in a buffer may leave out its padding.
fn skip(bytes: []const u8, len: usize) []const u8 {
    return bytes[@min(bytes.len, std.mem.alignForward(usize, len, uapi.NLMSG_ALIGNTO))..];
}
