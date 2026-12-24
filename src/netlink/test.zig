//! What can be checked without a kernel: limits, and refusing bad input.

const std = @import("std");
const netlink = @import("netlink.zig");
const Writer = netlink.Writer;
const reader = netlink.reader;
const testing = std.testing;

test "what is written reads back" {
    var buffer: [128]u8 = undefined;
    var w: Writer = .{ .buffer = &buffer };
    const message = try w.beginMessage(7, 5, 42);
    try w.attributeString(1, "lan");
    const nested = try w.beginNested(2);
    try w.attributeInt(3, u32, 0x01020304);
    try w.endNested(nested);
    w.endMessage(message);

    var messages: reader.Messages = .{ .bytes = w.written() };
    const found = (try messages.next()).?;
    try testing.expectEqual(7, found.kind);
    try testing.expectEqual(5, found.flags);
    try testing.expectEqual(42, found.sequence);

    var attributes: reader.Attributes = .{ .bytes = found.body };
    try testing.expectEqualStrings("lan", try (try attributes.next()).?.string());
    var inner = (try attributes.next()).?.nested();
    const number = (try inner.next()).?;
    try testing.expectEqual(0x01020304, try number.int(u32));
    try testing.expectEqualSlices(u8, &.{ 1, 2, 3, 4 }, number.value);
    try testing.expectEqual(null, try attributes.next());
    try testing.expectEqual(null, try messages.next());
}

test "a full buffer is an error at every size" {
    var full: [1024]u8 = undefined;
    const needed = (try build(&full)).writer.len;
    var small: [1024]u8 = undefined;
    for (0..needed) |len| try testing.expectError(error.BufferFull, build(small[0..len]));
    _ = try build(small[0..needed]);
}

fn build(buffer: []u8) !netlink.nft.Batch {
    var batch: netlink.nft.Batch = try .init(buffer, 1);
    try batch.replaceTable(.{ .name = "t" });
    try batch.addChain(.{ .name = "t" }, .{ .name = "c", .hook = .forward, .policy = .drop });
    try batch.addRule(.{ .name = "t" }, .{ .chain = "c", .origin = "o", .expressions = &.{.{ .verdict = .drop }} });
    return batch;
}

test "an origin that nft couldn't show is refused" {
    var buffer: [1024]u8 = undefined;
    var batch: netlink.nft.Batch = try .init(&buffer, null);
    const long: [129]u8 = @splat('a');
    const rule: netlink.nft.Rule = .{ .chain = "c", .origin = &long, .expressions = &.{} };
    try testing.expectError(error.OriginTooLong, batch.addRule(.{ .name = "t" }, rule));
}

test "damaged input never reads past its end" {
    var buffer: [1024]u8 = undefined;
    var batch = try build(&buffer);
    const whole = batch.writer.written();
    var prng: std.Random.DefaultPrng = .init(testing.random_seed);
    const random = prng.random();
    for (0..20_000) |_| {
        var damaged: [1024]u8 = undefined;
        const bytes = damaged[0..random.uintAtMost(usize, whole.len)];
        @memcpy(bytes, whole[0..bytes.len]);
        if (bytes.len > 0) bytes[random.uintLessThan(usize, bytes.len)] = random.int(u8);
        var messages: reader.Messages = .{ .bytes = bytes };
        while (messages.next() catch null) |message| {
            if (message.body.len >= 4) walk(.{ .bytes = message.body[4..] });
        }
    }
}

fn walk(attributes: reader.Attributes) void {
    var it = attributes;
    while (it.next() catch null) |attribute| walk(attribute.nested());
}
