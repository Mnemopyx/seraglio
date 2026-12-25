//! Checks that every network has its own addresses, and that each device can
//! be recognized and has an address that fits its network.

const std = @import("std");

const types = @import("types.zig");
const Prefix = @import("prefix.zig").Prefix;
const Mac = @import("mac.zig").Mac;
const validate = @import("validate.zig");
const Checker = validate.Checker;

pub fn checkDevices(c: *Checker) !void {
    for (c.intent.networks, 0..) |network, i| {
        try checkSubnet(c, network, c.intent.networks[0..i]);
        try checkBackup(c, network);
    }
    for (c.intent.devices, 0..) |device, i| try checkDevice(c, device, c.intent.devices[0..i]);
}

/// Null unless it leaves room for the router and at least one device.
fn parseSubnet(text: []const u8) ?Prefix {
    const subnet = Prefix.parse(text) catch return null;
    if (subnet.address != .v4 or subnet.bits < 8 or subnet.bits > 30) return null;
    return subnet;
}

fn checkSubnet(c: *Checker, network: types.Network, earlier: []const types.Network) !void {
    const subnet = parseSubnet(network.subnet) orelse
        return c.report(.{ .section = .network, .item = network.name, .kind = .bad_subnet, .subject = network.subnet });
    for (earlier) |other| {
        if (subnet.overlaps(parseSubnet(other.subnet) orelse continue))
            try c.report(.{ .section = .network, .item = network.name, .kind = .subnets_overlap, .subject = other.name });
    }
}

fn checkBackup(c: *Checker, network: types.Network) !void {
    const name = network.dhcp_backup orelse return;
    const device = try c.checkMember(.network, network.name, name, network.name) orelse return;
    if (device.address != .fixed)
        try c.report(.{ .section = .network, .item = network.name, .kind = .needs_fixed_address, .subject = name });
}

fn checkDevice(c: *Checker, device: types.Device, earlier: []const types.Device) !void {
    if (device.profile) |profile| if (!validate.isName(profile))
        try c.report(.{ .section = .device, .item = device.name, .kind = .bad_name, .subject = profile });
    try checkMac(c, device, earlier);

    const network = validate.find(c.intent.networks, device.network) orelse
        return c.report(.{ .section = .device, .item = device.name, .kind = .unknown_network, .subject = device.network });
    const text = addressText(device) orelse return;
    // A bad subnet has been reported already.
    const subnet = parseSubnet(network.subnet) orelse return;
    const address = Prefix.parseAddress(text) catch null;
    if (address == null or !isAssignable(subnet, address.?))
        return c.report(.{ .section = .device, .item = device.name, .kind = .bad_address, .subject = text });
    for (earlier) |other| {
        const taken = Prefix.parseAddress(addressText(other) orelse continue) catch continue;
        if (std.meta.eql(taken, address.?))
            return c.report(.{ .section = .device, .item = device.name, .kind = .address_in_use, .subject = text });
    }
}

fn checkMac(c: *Checker, device: types.Device, earlier: []const types.Device) !void {
    const text = device.mac orelse {
        if (device.address != .fixed)
            try c.report(.{ .section = .device, .item = device.name, .kind = .needs_mac });
        return;
    };
    const mac = Mac.parse(text) catch
        return c.report(.{ .section = .device, .item = device.name, .kind = .bad_mac, .subject = text });
    for (earlier) |other| {
        // One machine may be on several networks, as a device on each.
        if (!std.mem.eql(u8, other.network, device.network)) continue;
        const known = Mac.parse(other.mac orelse continue) catch continue;
        if (known.eql(mac))
            return c.report(.{ .section = .device, .item = device.name, .kind = .device_repeated, .subject = other.name });
    }
}

fn addressText(device: types.Device) ?[]const u8 {
    return switch (device.address) {
        .dynamic => null,
        .reserved, .fixed => |text| text,
    };
}

/// Neither the subnet's own address, nor the router's, nor the broadcast one.
fn isAssignable(subnet: Prefix, address: Prefix.Address) bool {
    if (!subnet.contains(address)) return false;
    const base = std.mem.readInt(u32, &subnet.address.v4, .big);
    const host = std.mem.readInt(u32, &address.v4, .big) - base;
    const broadcast = @as(u32, std.math.maxInt(u32)) >> @intCast(subnet.bits);
    return host > 1 and host < broadcast;
}
