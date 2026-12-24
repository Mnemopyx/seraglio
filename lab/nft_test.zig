//! Checks the netlink module against the running kernel, with the `nft`
//! program as an independent witness.

const std = @import("std");
const testing = std.testing;
const nft = @import("netlink").nft;
const Socket = @import("netlink").Socket;
const namespace = @import("namespace.zig");

const table: nft.Table = .{ .name = "seraglio" };

/// The same ruleset that `build` makes, as `nft` would write it.
const reference =
    \\table inet seraglio {
    \\  chain forward {
    \\    type filter hook forward priority 0; policy drop;
    \\    accept comment "calls"
    \\    drop comment "sealed"
    \\  }
    \\}
;

fn build(buffer: []u8, generation: ?u32) !nft.Batch {
    var batch: nft.Batch = try .init(buffer, generation);
    try batch.replaceTable(table);
    try batch.addChain(table, .{ .name = "forward", .hook = .forward, .policy = .drop });
    try batch.addRule(table, .{ .chain = "forward", .origin = "calls", .expressions = &.{.{ .verdict = .accept }} });
    try batch.addRule(table, .{ .chain = "forward", .origin = "sealed", .expressions = &.{.{ .verdict = .drop }} });
    return batch;
}

fn expectRules(socket: Socket) !void {
    var buffer: [nft.query.buffer_size]u8 = undefined;
    var rules = try nft.query.rules(socket, &buffer, table);
    for ([_]struct { []const u8, nft.Verdict }{ .{ "calls", .accept }, .{ "sealed", .drop } }) |expected| {
        var rule = (try rules.next()).?;
        try testing.expectEqualStrings("forward", rule.chain);
        try testing.expectEqualStrings(expected[0], rule.origin.?);
        try testing.expectEqual(expected[1], (try rule.expressions.next()).?.verdict);
        try testing.expectEqual(null, try rule.expressions.next());
    }
    try testing.expectEqual(null, try rules.next());
}

fn runNft(command: []const u8) ![]u8 {
    const result = try std.process.run(testing.allocator, testing.io, .{ .argv = &.{ "nft", command } });
    defer testing.allocator.free(result.stderr);
    errdefer testing.allocator.free(result.stdout);
    errdefer std.debug.print("nft: {s}\n", .{result.stderr});
    try testing.expectEqualDeep(std.process.Child.Term{ .exited = 0 }, result.term);
    return result.stdout;
}

test "nft sees the same ruleset as if it had written it" {
    try namespace.enter();
    testing.allocator.free(try runNft(reference));
    const expected = try runNft("list ruleset");
    defer testing.allocator.free(expected);

    try namespace.enter();
    const socket: Socket = try .open();
    defer socket.close();
    var buffer: [2048]u8 = undefined;
    var batch = try build(&buffer, null);
    try testing.expectEqual(.accepted, try batch.commit(socket));
    const actual = try runNft("list ruleset");
    defer testing.allocator.free(actual);

    try testing.expectEqualStrings(expected, actual);
    try expectRules(socket);
}

test "we read what nft wrote" {
    try namespace.enter();
    testing.allocator.free(try runNft(reference));
    const socket: Socket = try .open();
    defer socket.close();
    try expectRules(socket);
}

test "applying twice leaves one copy" {
    try namespace.enter();
    const socket: Socket = try .open();
    defer socket.close();
    for (0..2) |_| {
        var buffer: [2048]u8 = undefined;
        var batch = try build(&buffer, null);
        try testing.expectEqual(.accepted, try batch.commit(socket));
    }
    try expectRules(socket);
}

test "a change made meanwhile makes the batch stale" {
    try namespace.enter();
    const socket: Socket = try .open();
    defer socket.close();
    var replies: [nft.query.buffer_size]u8 = undefined;
    var buffer: [2048]u8 = undefined;

    const before = try nft.query.generation(socket, &replies);
    testing.allocator.free(try runNft("add table inet other"));
    var stale = try build(&buffer, before);
    try testing.expectEqual(.stale, try stale.commit(socket));
    const listed = try runNft("list tables");
    defer testing.allocator.free(listed);
    try testing.expectEqualStrings("table inet other\n", listed);

    var fresh = try build(&buffer, try nft.query.generation(socket, &replies));
    try testing.expectEqual(.accepted, try fresh.commit(socket));
}

test "one bad rule rejects everything and is named" {
    try namespace.enter();
    const socket: Socket = try .open();
    defer socket.close();
    var buffer: [2048]u8 = undefined;
    var batch = try build(&buffer, null);
    const index = batch.count;
    try batch.addRule(table, .{ .chain = "missing", .origin = "calls", .expressions = &.{.{ .verdict = .accept }} });
    try batch.addRule(table, .{ .chain = "forward", .origin = "calls", .expressions = &.{.{ .verdict = .accept }} });
    const outcome = try batch.commit(socket);
    try testing.expectEqual(index, outcome.rejected.message);
    try testing.expectEqual(.NOENT, outcome.rejected.code);

    const listed = try runNft("list ruleset");
    defer testing.allocator.free(listed);
    try testing.expectEqualStrings("", listed);
}
