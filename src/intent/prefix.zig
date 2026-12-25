//! IP prefixes in CIDR notation.

const std = @import("std");
const net = std.Io.net;

pub const Prefix = struct {
    address: Address,
    bits: u8,

    pub const Address = union(enum) { v4: [4]u8, v6: [16]u8 };

    pub const ParseError = error{ MissingLength, BadAddress, BadLength, HostBitsSet };

    pub fn parse(text: []const u8) ParseError!Prefix {
        const slash = std.mem.findScalar(u8, text, '/') orelse return error.MissingLength;
        const bits = std.fmt.parseInt(u8, text[slash + 1 ..], 10) catch return error.BadLength;
        const address = try parseAddress(text[0..slash]);
        switch (address) {
            inline else => |bytes| {
                if (bits > 8 * bytes.len) return error.BadLength;
                if (hasHostBits(&bytes, bits)) return error.HostBitsSet;
            },
        }
        return .{ .address = address, .bits = bits };
    }

    pub fn contains(prefix: Prefix, address: Address) bool {
        return switch (prefix.address) {
            inline else => |bytes, tag| address == tag and
                sameBits(&bytes, &@field(address, @tagName(tag)), prefix.bits),
        };
    }

    pub fn overlaps(a: Prefix, b: Prefix) bool {
        return if (a.bits < b.bits) a.contains(b.address) else b.contains(a.address);
    }

    pub fn parseAddress(text: []const u8) error{BadAddress}!Address {
        if (net.Ip4Address.parse(text, 0)) |ip| return .{ .v4 = ip.bytes } else |_| {}
        if (net.Ip6Address.parse(text, 0)) |ip| return .{ .v6 = ip.bytes } else |_| {}
        return error.BadAddress;
    }

    fn sameBits(a: []const u8, b: []const u8, bits: u8) bool {
        for (a, b, 0..) |x, y, i| {
            const kept = @min(8, bits -| 8 * i);
            if (kept == 0) break;
            if ((x ^ y) >> @intCast(8 - kept) != 0) return false;
        }
        return true;
    }

    fn hasHostBits(bytes: []const u8, bits: u8) bool {
        for (bytes, 0..) |byte, i| {
            const kept = @min(8, bits -| 8 * i);
            if (@as(u16, byte) << @intCast(kept) & 0xff != 0) return true;
        }
        return false;
    }
};

test Prefix {
    const expectEqual = std.testing.expectEqual;
    const expectError = std.testing.expectError;

    const v4: Prefix = try .parse("192.0.2.0/24");
    try expectEqual([4]u8{ 192, 0, 2, 0 }, v4.address.v4);
    try expectEqual(24, v4.bits);
    try expectEqual(32, (try Prefix.parse("2001:db8::/32")).bits);
    _ = try Prefix.parse("0.0.0.0/0");
    _ = try Prefix.parse("192.0.2.1/32");
    _ = try Prefix.parse("192.0.2.128/25");

    try expectError(error.MissingLength, Prefix.parse("192.0.2.0"));
    try expectError(error.BadAddress, Prefix.parse("192.0.2/24"));
    try expectError(error.BadLength, Prefix.parse("192.0.2.0/33"));
    try expectError(error.HostBitsSet, Prefix.parse("192.0.2.1/24"));
    try expectError(error.HostBitsSet, Prefix.parse("192.0.2.64/25"));
    try expectError(error.HostBitsSet, Prefix.parse("2001:db8::1/32"));
}

test "containing and overlapping" {
    const expect = std.testing.expect;
    const lan: Prefix = try .parse("10.0.10.0/23");
    try expect(lan.contains(try Prefix.parseAddress("10.0.11.255")));
    try expect(!lan.contains(try Prefix.parseAddress("10.0.12.0")));
    try expect(!lan.contains(try Prefix.parseAddress("2001:db8::1")));
    try expect((try Prefix.parse("0.0.0.0/0")).contains(try Prefix.parseAddress("203.0.113.9")));

    const inner: Prefix = try .parse("10.0.11.128/25");
    const beside: Prefix = try .parse("10.0.12.0/24");
    try expect(lan.overlaps(inner) and inner.overlaps(lan) and lan.overlaps(lan));
    try expect(!lan.overlaps(beside) and !beside.overlaps(lan));
}
