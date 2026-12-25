//! Ethernet addresses.

const std = @import("std");

pub const Mac = struct {
    bytes: [6]u8,

    /// Six pairs of hexadecimal digits separated by ':' or '-'. Group and
    /// all-zero addresses are refused, because no device has one.
    pub fn parse(text: []const u8) error{BadMac}!Mac {
        if (text.len != 17) return error.BadMac;
        var mac: Mac = undefined;
        for (&mac.bytes, 0..) |*byte, i| {
            const pair = text[3 * i ..][0..2];
            const high = std.fmt.charToDigit(pair[0], 16) catch return error.BadMac;
            const low = std.fmt.charToDigit(pair[1], 16) catch return error.BadMac;
            byte.* = high << 4 | low;
            if (i < 5 and (text[3 * i + 2] != text[2] or (text[2] != ':' and text[2] != '-')))
                return error.BadMac;
        }
        if (mac.bytes[0] & 1 != 0 or std.mem.allEqual(u8, &mac.bytes, 0)) return error.BadMac;
        return mac;
    }

    pub fn eql(a: Mac, b: Mac) bool {
        return std.mem.eql(u8, &a.bytes, &b.bytes);
    }

    /// Whether the address was made up, as phones and laptops do for privacy,
    /// so it may be different next time.
    pub fn isPrivate(mac: Mac) bool {
        return mac.bytes[0] & 2 != 0;
    }
};

test Mac {
    const expect = std.testing.expect;
    const mac: Mac = try .parse("00:00:5e:00:53:aF");
    try expect(mac.eql(.{ .bytes = .{ 0, 0, 0x5e, 0, 0x53, 0xaf } }));
    try expect(mac.eql(try .parse("00-00-5E-00-53-AF")));
    try expect(!mac.isPrivate());
    try expect((try Mac.parse("02:00:5e:00:53:01")).isPrivate());
    for ([_][]const u8{
        "",                  "00:00:5e:00:53",    "00:00:5e:00:53:0g", "00:00-5e:00:53:01",
        "00.00.5e.00.53.01", "01:00:5e:00:53:01", "ff:ff:ff:ff:ff:ff", "00:00:00:00:00:00",
        "+0:00:5e:00:53:01",
    }) |bad| try std.testing.expectError(error.BadMac, Mac.parse(bad));
}
