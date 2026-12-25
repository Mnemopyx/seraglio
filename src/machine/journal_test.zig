const std = @import("std");
const machine = @import("machine.zig");
const record = machine.record;
const testing = std.testing;

const first: record.Record = .{ .machine = "commit", .state = "checking", .input = "\x01\x02" };
const second: record.Record = .{ .machine = "commit", .state = "installing", .input = "\x01\x02" };

test "a record cut short anywhere leaves the one before it" {
    var image: record.Image = @splat(@splat(0));
    image[record.slotFor(1)] = try record.encode(1, first);
    // The slot being written holds an older record, as it would in use.
    image[record.slotFor(2)] = try record.encode(0, second);
    const whole = try record.encode(2, second);
    for (0..record.slot_size) |len| {
        var torn = image;
        @memcpy(torn[record.slotFor(2)][0..len], whole[0..len]);
        const found = record.latest(&torn).?;
        // Once only zeros are missing, the record is complete.
        if (std.mem.eql(u8, &torn[record.slotFor(2)], &whole)) {
            try testing.expectEqual(2, found.sequence);
        } else {
            try testing.expectEqual(1, found.sequence);
            try testing.expectEqualDeep(first, found.record);
        }
    }
}

test "a file remembers, and never grows" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    for (0..5) |_| {
        var journal: machine.FileJournal = try .open(testing.io, tmp.dir, "journal");
        defer journal.close();
        try journal.write(first);
        try journal.write(second);
    }
    var journal: machine.FileJournal = try .open(testing.io, tmp.dir, "journal");
    defer journal.close();
    try testing.expectEqualDeep(second, journal.read().?);
    try testing.expectEqual(10, journal.sequence);
    try testing.expectEqual(2 * record.slot_size, try journal.file.length(testing.io));
}

test "a record that doesn't fit is refused" {
    const long: [256]u8 = @splat('a');
    try testing.expectError(error.RecordTooLong, record.encode(1, .{ .machine = &long, .state = "", .input = "" }));
    const wide: [250]u8 = @splat('a');
    try testing.expectError(error.RecordTooLong, record.encode(1, .{ .machine = &wide, .state = &wide, .input = "" }));
}
