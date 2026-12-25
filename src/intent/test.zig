//! Each case breaks the example in one way, and expects exactly that problem.

const std = @import("std");
const intent = @import("intent.zig");

const example_source = @embedFile("two-uplinks.zon");

const Case = struct {
    arena: std.heap.ArenaAllocator,
    value: intent.Intent,

    fn init() !Case {
        var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
        errdefer arena.deinit();
        var diagnostics: intent.Diagnostics = undefined;
        const value = try intent.parse(std.testing.allocator, arena.allocator(), example_source, &diagnostics);
        return .{ .arena = arena, .value = value };
    }

    fn expect(case: *Case, expected: []const intent.Problem) !void {
        defer case.arena.deinit();
        const found = try intent.validate(case.arena.allocator(), case.value);
        errdefer for (found) |problem| std.debug.print("found: {f}\n", .{problem});
        try std.testing.expectEqualDeep(expected, found);
    }
};

test "the example is valid" {
    var case: Case = try .init();
    try case.expect(&.{});
}

test "a misspelled field is refused" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var diagnostics: intent.Diagnostics = undefined;
    const result = intent.parse(std.testing.allocator, arena.allocator(), ".{ .networks = .{}, .grant = .{} }", &diagnostics);
    try std.testing.expectError(error.ParseZon, result);
}

test "a disrupted grant must reroute or stop" {
    var case: Case = try .init();
    case.value.modes = &.{ .{ .name = "a_out", .down = &.{"uplink_a"} }, case.value.modes[1] };
    try case.expect(&.{.{ .section = .mode, .item = "a_out", .kind = .fallback_unstated, .subject = "calls" }});
}

test "stopping is a valid fallback" {
    var case: Case = try .init();
    case.value.modes = &.{
        .{ .name = "a_out", .down = &.{"uplink_a"}, .changes = &.{.{ .grant = "calls", .action = .stop }} },
        case.value.modes[1],
    };
    try case.expect(&.{});
}

test "every used uplink needs a planned outage" {
    var case: Case = try .init();
    case.value.modes = case.value.modes[0..1];
    try case.expect(&.{.{ .section = .uplink, .item = "uplink_b", .kind = .unplanned_outage }});
}

test "a fallback can't use an uplink that is down" {
    var case: Case = try .init();
    case.value.modes = &.{
        .{ .name = "a_out", .down = &.{"uplink_a"}, .changes = &.{
            .{ .grant = "calls", .action = .{ .reroute = .{ .via = "uplink_a" } } },
        } },
        case.value.modes[1],
    };
    try case.expect(&.{.{ .section = .mode, .item = "a_out", .kind = .fallback_is_down, .subject = "calls" }});
}

test "a mode can't touch a grant that isn't there" {
    var case: Case = try .init();
    case.value.modes = &.{
        .{ .name = "a_out", .down = &.{"uplink_a"}, .changes = &.{
            .{ .grant = "calls", .action = .stop },
            .{ .grant = "everything", .action = .{ .reroute = .{ .via = "uplink_b" } } },
        } },
        case.value.modes[1],
    };
    try case.expect(&.{.{ .section = .mode, .item = "a_out", .kind = .unknown_grant, .subject = "everything" }});
}

test "outside targets need an uplink, local ones refuse it" {
    var case: Case = try .init();
    case.value.modes = &.{};
    case.value.grants = &.{
        .{ .name = "outside", .from = "general", .to = .internet },
        .{ .name = "inside", .from = "general", .to = .{ .network = "phones" }, .via = "uplink_a" },
    };
    try case.expect(&.{
        .{ .section = .grant, .item = "outside", .kind = .needs_uplink },
        .{ .section = .grant, .item = "inside", .kind = .needs_no_uplink, .subject = "uplink_a" },
        .{ .section = .uplink, .item = "uplink_a", .kind = .unplanned_outage },
    });
}

test "all problems are reported at once" {
    var case: Case = try .init();
    case.value.networks = &.{
        case.value.networks[0],
        .{
            .name = "general",
            .attach = &.{ .{ .port = "lan1" }, .{ .port = "lan1", .vlan = 4095 } },
            .subnet = "10.0.20.0/24",
        },
    };
    case.value.invariants = &.{.{ .name = "sealed", .from = "cameras", .never = .internet }};
    try case.expect(&.{
        .{ .section = .network, .item = "general", .kind = .attachment_in_use, .subject = "lan1" },
        .{ .section = .network, .item = "general", .kind = .bad_vlan, .subject = "lan1" },
        .{ .section = .invariant, .item = "sealed", .kind = .unknown_network, .subject = "cameras" },
    });
}

test "networks need separate IPv4 subnets" {
    var case: Case = try .init();
    const attach = case.value.networks[1].attach;
    case.value.networks = &.{
        case.value.networks[0],
        .{ .name = "general", .attach = attach, .subnet = "10.0.0.0/16" },
        .{ .name = "lab", .attach = &.{.{ .port = "lan3" }}, .subnet = "2001:db8::/64" },
        .{ .name = "shop", .attach = &.{.{ .port = "lan4" }}, .subnet = "10.9.0.0/31" },
    };
    try case.expect(&.{
        .{ .section = .network, .item = "general", .kind = .subnets_overlap, .subject = "phones" },
        .{ .section = .network, .item = "lab", .kind = .bad_subnet, .subject = "2001:db8::/64" },
        .{ .section = .network, .item = "shop", .kind = .bad_subnet, .subject = "10.9.0.0/31" },
    });
}

test "devices must be recognizable and fit their network" {
    var case: Case = try .init();
    const mac = "00:00:5e:00:53:10";
    case.value.devices = &.{
        case.value.devices[2],
        .{ .name = "one", .network = "general", .mac = mac, .address = .{ .reserved = "10.0.20.9" } },
        .{ .name = "same_mac", .network = "general", .mac = "00-00-5E-00-53-10" },
        .{ .name = "elsewhere", .network = "phones", .mac = mac },
        .{ .name = "unknown", .network = "general" },
        .{ .name = "group", .network = "general", .mac = "01:00:5e:00:53:10" },
        .{ .name = "same_address", .network = "general", .address = .{ .fixed = "10.0.20.9" } },
        .{ .name = "outside", .network = "general", .address = .{ .fixed = "10.0.10.9" } },
        .{ .name = "nothing", .network = "general", .address = .{ .fixed = "10.0.20.0" } },
        .{ .name = "router", .network = "general", .address = .{ .fixed = "10.0.20.1" } },
        .{ .name = "first", .network = "general", .address = .{ .fixed = "10.0.20.2" } },
        .{ .name = "last", .network = "general", .address = .{ .fixed = "10.0.20.254" } },
        .{ .name = "everyone", .network = "general", .address = .{ .fixed = "10.0.20.255" } },
        .{ .name = "lost", .network = "attic", .mac = mac },
    };
    try case.expect(&.{
        .{ .section = .device, .item = "same_mac", .kind = .device_repeated, .subject = "one" },
        .{ .section = .device, .item = "unknown", .kind = .needs_mac },
        .{ .section = .device, .item = "group", .kind = .bad_mac, .subject = "01:00:5e:00:53:10" },
        .{ .section = .device, .item = "same_address", .kind = .address_in_use, .subject = "10.0.20.9" },
        .{ .section = .device, .item = "outside", .kind = .bad_address, .subject = "10.0.10.9" },
        .{ .section = .device, .item = "nothing", .kind = .bad_address, .subject = "10.0.20.0" },
        .{ .section = .device, .item = "router", .kind = .bad_address, .subject = "10.0.20.1" },
        .{ .section = .device, .item = "everyone", .kind = .bad_address, .subject = "10.0.20.255" },
        .{ .section = .device, .item = "lost", .kind = .unknown_network, .subject = "attic" },
    });
}

test "a DHCP backup is on its network and doesn't need DHCP" {
    for ([_]struct { intent.Name, intent.Problem.Kind }{
        .{ "cordless", .needs_fixed_address },
        .{ "nobody", .unknown_device },
        .{ "printer", .device_elsewhere },
    }) |bad| {
        var case: Case = try .init();
        const printer: intent.Device = .{ .name = "printer", .network = "general", .address = .{ .fixed = "10.0.20.5" } };
        case.value.devices = &.{ case.value.devices[0], printer };
        var phones = case.value.networks[0];
        phones.dhcp_backup = bad[0];
        case.value.networks = &.{ phones, case.value.networks[1] };
        try case.expect(&.{.{ .section = .network, .item = "phones", .kind = bad[1], .subject = bad[0] }});
    }
}

test "a grant can be narrowed only to a device on its network" {
    var case: Case = try .init();
    const grants = case.value.grants;
    case.value.modes = &.{};
    case.value.grants = &.{
        .{ .name = "good", .from = "phones", .only = "cordless", .to = .{ .router = &.{.dns} } },
        .{ .name = "bad", .from = "general", .only = "cordless", .to = .{ .router = &.{.dns} } },
        .{ .name = "empty", .from = "general", .to = .{ .router = &.{} } },
        .{ .name = "routed", .from = "general", .to = .{ .router = &.{.time} }, .via = grants[0].via },
    };
    try case.expect(&.{
        .{ .section = .grant, .item = "bad", .kind = .device_elsewhere, .subject = "cordless" },
        .{ .section = .grant, .item = "empty", .kind = .no_router_services },
        .{ .section = .grant, .item = "routed", .kind = .needs_no_uplink, .subject = "uplink_a" },
        .{ .section = .uplink, .item = "uplink_a", .kind = .unplanned_outage },
    });
}

test "problems read as sentences" {
    var buffer: [128]u8 = undefined;
    const problem: intent.Problem = .{ .section = .grant, .item = "calls", .kind = .unknown_uplink, .subject = "uplink_c" };
    try std.testing.expectEqualStrings(
        "grant 'calls': 'uplink_c': no such uplink",
        try std.fmt.bufPrint(&buffer, "{f}", .{problem}),
    );
}
