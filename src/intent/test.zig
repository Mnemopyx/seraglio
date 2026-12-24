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
        .{ .name = "phones", .attach = &.{.{ .port = "lan1" }} },
        .{ .name = "general", .attach = &.{ .{ .port = "lan1" }, .{ .port = "lan1", .vlan = 4095 } } },
    };
    case.value.invariants = &.{.{ .name = "sealed", .from = "cameras", .never = .internet }};
    try case.expect(&.{
        .{ .section = .network, .item = "general", .kind = .attachment_in_use, .subject = "lan1" },
        .{ .section = .network, .item = "general", .kind = .bad_vlan, .subject = "lan1" },
        .{ .section = .invariant, .item = "sealed", .kind = .unknown_network, .subject = "cameras" },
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
