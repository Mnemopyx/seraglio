//! Checks that an intent is complete and refers only to things that exist.
//!
//! Finds every problem rather than stopping at the first. Whether the grants
//! respect the invariants is a question about meaning, and belongs to `policy`.

const std = @import("std");
const Allocator = std.mem.Allocator;

const types = @import("types.zig");
const Prefix = @import("prefix.zig").Prefix;
const Problem = @import("Problem.zig");
const checkDevices = @import("devices.zig").checkDevices;
const checkModes = @import("modes.zig").checkModes;

/// The problems found, allocated in `arena`. They borrow names from `intent`.
pub fn validate(arena: Allocator, intent: types.Intent) Allocator.Error![]const Problem {
    var checker: Checker = .{ .arena = arena, .intent = intent };
    try checker.checkNames(.network, intent.networks);
    try checker.checkNames(.device, intent.devices);
    try checker.checkNames(.uplink, intent.uplinks);
    try checker.checkNames(.service, intent.services);
    try checker.checkNames(.grant, intent.grants);
    try checker.checkNames(.invariant, intent.invariants);
    try checker.checkNames(.mode, intent.modes);
    try checker.checkAttachments();
    try checkDevices(&checker);
    try checker.checkServices();
    try checker.checkGrants();
    try checker.checkInvariants();
    try checkModes(&checker);
    return checker.problems.items;
}

pub fn find(items: anytype, name: types.Name) ?@TypeOf(items[0]) {
    for (items) |item| if (std.mem.eql(u8, item.name, name)) return item;
    return null;
}

pub const Checker = struct {
    arena: Allocator,
    intent: types.Intent,
    problems: std.ArrayList(Problem) = .empty,

    pub fn report(c: *Checker, problem: Problem) Allocator.Error!void {
        try c.problems.append(c.arena, problem);
    }

    fn checkNames(c: *Checker, section: Problem.Section, items: anytype) !void {
        for (items, 0..) |item, i| {
            if (!isName(item.name))
                try c.report(.{ .section = section, .item = item.name, .kind = .bad_name });
            if (find(items[0..i], item.name) != null)
                try c.report(.{ .section = section, .item = item.name, .kind = .duplicate_name });
        }
    }

    fn checkAttachments(c: *Checker) !void {
        var used: std.ArrayList(types.Attachment) = .empty;
        for (c.intent.networks) |network| {
            if (network.attach.len == 0)
                try c.report(.{ .section = .network, .item = network.name, .kind = .no_attachment });
            for (network.attach) |attachment|
                try c.checkAttachment(.network, network.name, attachment, &used);
        }
        for (c.intent.uplinks) |uplink| {
            try c.checkAttachment(.uplink, uplink.name, uplink.attach, &used);
            if (uplink.up_kbps == 0 or uplink.down_kbps == 0)
                try c.report(.{ .section = .uplink, .item = uplink.name, .kind = .zero_rate });
        }
    }

    fn checkAttachment(
        c: *Checker,
        section: Problem.Section,
        item: types.Name,
        attachment: types.Attachment,
        used: *std.ArrayList(types.Attachment),
    ) !void {
        if (attachment.vlan) |vlan| if (vlan < 1 or vlan > 4094)
            try c.report(.{ .section = section, .item = item, .kind = .bad_vlan, .subject = attachment.port });
        for (used.items) |other| {
            if (other.vlan == attachment.vlan and std.mem.eql(u8, other.port, attachment.port)) {
                try c.report(.{ .section = section, .item = item, .kind = .attachment_in_use, .subject = attachment.port });
                break;
            }
        }
        try used.append(c.arena, attachment);
    }

    fn checkServices(c: *Checker) !void {
        for (c.intent.services) |service| {
            if (service.endpoints.len == 0)
                try c.report(.{ .section = .service, .item = service.name, .kind = .no_endpoints });
            for (service.endpoints) |endpoint| {
                _ = Prefix.parse(endpoint.prefix) catch
                    try c.report(.{ .section = .service, .item = service.name, .kind = .bad_prefix, .subject = endpoint.prefix });
                const ports = endpoint.ports orelse continue;
                if (endpoint.protocol == .any or ports.first == 0 or ports.first > ports.last)
                    try c.report(.{ .section = .service, .item = service.name, .kind = .bad_ports, .subject = endpoint.prefix });
            }
        }
    }

    fn checkGrants(c: *Checker) !void {
        for (c.intent.grants) |grant| {
            try c.checkReach(.grant, grant.name, grant.from, grant.to);
            if (grant.only) |only| _ = try c.checkMember(.grant, grant.name, only, grant.from);
            if (grant.via) |via| {
                if (!grant.to.isOutside()) {
                    try c.report(.{ .section = .grant, .item = grant.name, .kind = .needs_no_uplink, .subject = via });
                } else try c.checkUplink(.grant, grant.name, via);
            } else if (grant.to.isOutside()) {
                try c.report(.{ .section = .grant, .item = grant.name, .kind = .needs_uplink });
            }
        }
    }

    fn checkInvariants(c: *Checker) !void {
        for (c.intent.invariants) |invariant|
            try c.checkReach(.invariant, invariant.name, invariant.from, invariant.never);
    }

    fn checkReach(
        c: *Checker,
        section: Problem.Section,
        item: types.Name,
        from: types.Name,
        to: types.Target,
    ) !void {
        if (find(c.intent.networks, from) == null)
            try c.report(.{ .section = section, .item = item, .kind = .unknown_network, .subject = from });
        switch (to) {
            .internet => {},
            .router => |services| if (services.len == 0)
                try c.report(.{ .section = section, .item = item, .kind = .no_router_services }),
            .service => |name| if (find(c.intent.services, name) == null)
                try c.report(.{ .section = section, .item = item, .kind = .unknown_service, .subject = name }),
            .network => |name| if (find(c.intent.networks, name) == null)
                try c.report(.{ .section = section, .item = item, .kind = .unknown_network, .subject = name })
            else if (std.mem.eql(u8, name, from))
                try c.report(.{ .section = section, .item = item, .kind = .reaches_itself }),
        }
    }

    /// The device, if it exists and is on the network.
    pub fn checkMember(
        c: *Checker,
        section: Problem.Section,
        item: types.Name,
        name: types.Name,
        network: types.Name,
    ) !?types.Device {
        const device = find(c.intent.devices, name) orelse {
            try c.report(.{ .section = section, .item = item, .kind = .unknown_device, .subject = name });
            return null;
        };
        if (std.mem.eql(u8, device.network, network)) return device;
        try c.report(.{ .section = section, .item = item, .kind = .device_elsewhere, .subject = name });
        return null;
    }

    pub fn checkUplink(c: *Checker, section: Problem.Section, item: types.Name, name: types.Name) !void {
        if (find(c.intent.uplinks, name) == null)
            try c.report(.{ .section = section, .item = item, .kind = .unknown_uplink, .subject = name });
    }
};

pub fn isName(name: types.Name) bool {
    if (name.len == 0) return false;
    for (name, 0..) |char, i| switch (char) {
        'a'...'z' => {},
        '0'...'9', '-', '_' => if (i == 0) return false,
        else => return false,
    };
    return true;
}
