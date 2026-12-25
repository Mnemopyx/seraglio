//! One thing wrong with an intent, in terms of the item the user wrote.

const std = @import("std");

const Problem = @This();

section: Section,
/// The item at fault.
item: []const u8,
kind: Kind,
/// The name, port or prefix involved, when it isn't the item itself.
subject: []const u8 = "",

pub const Section = enum { network, device, uplink, service, grant, invariant, mode };

pub const Kind = enum {
    bad_name,
    duplicate_name,
    unknown_network,
    unknown_device,
    unknown_service,
    unknown_uplink,
    unknown_grant,
    no_attachment,
    attachment_in_use,
    bad_vlan,
    bad_subnet,
    subnets_overlap,
    bad_mac,
    needs_mac,
    device_repeated,
    bad_address,
    address_in_use,
    device_elsewhere,
    needs_fixed_address,
    zero_rate,
    no_endpoints,
    bad_prefix,
    bad_ports,
    reaches_itself,
    needs_uplink,
    needs_no_uplink,
    no_router_services,
    no_outage,
    duplicate_outage,
    unplanned_outage,
    duplicate_change,
    change_not_needed,
    fallback_is_down,
    fallback_unstated,

    fn text(kind: Kind) []const u8 {
        return switch (kind) {
            .bad_name => "names use lowercase letters, digits, '-' and '_', starting with a letter",
            .duplicate_name => "this name is already used",
            .unknown_network => "no such network",
            .unknown_device => "no such device",
            .unknown_service => "no such service",
            .unknown_uplink => "no such uplink",
            .unknown_grant => "no such grant",
            .no_attachment => "nothing connects to this network",
            .attachment_in_use => "this port or VLAN is already used",
            .bad_vlan => "VLAN numbers run from 1 to 4094",
            .bad_subnet => "not an IPv4 subnet with room for devices",
            .subnets_overlap => "these networks share addresses",
            .bad_mac => "not a device's MAC address",
            .needs_mac => "without a fixed address, a device is known by its MAC address",
            .device_repeated => "another device on this network has this MAC address",
            .bad_address => "not an address that a device on this network can have",
            .address_in_use => "this address is already taken",
            .device_elsewhere => "this device is on another network",
            .needs_fixed_address => "a backup DHCP server can't get its own address from DHCP",
            .zero_rate => "a rate can't be zero",
            .no_endpoints => "a service needs at least one endpoint",
            .bad_prefix => "not a valid network prefix",
            .bad_ports => "ports need tcp or udp, and a range from low to high, starting above 0",
            .reaches_itself => "a network can't be granted or denied access to itself",
            .needs_uplink => "an outside target needs a usual uplink",
            .needs_no_uplink => "a local target doesn't use an uplink",
            .no_router_services => "say which of the router's services",
            .no_outage => "a mode must say which uplinks are down",
            .duplicate_outage => "another mode already covers this outage",
            .unplanned_outage => "no mode says what happens when this uplink is down",
            .duplicate_change => "this grant is changed twice",
            .change_not_needed => "this grant doesn't use an uplink that is down",
            .fallback_is_down => "the fallback uplink is also down",
            .fallback_unstated => "this grant's uplink is down; say whether it reroutes or stops",
        };
    }
};

pub fn format(problem: Problem, w: *std.Io.Writer) std.Io.Writer.Error!void {
    try w.print("{t} '{s}': ", .{ problem.section, problem.item });
    if (problem.subject.len > 0) try w.print("'{s}': ", .{problem.subject});
    try w.writeAll(problem.kind.text());
}
