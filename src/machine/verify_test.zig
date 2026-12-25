//! Each case makes one mistake in a sound table.

const std = @import("std");
const machine = @import("machine.zig");

const State = enum { preparing, asking, ordering, undoing, done, undone };
const Event = enum { yes, no };
const Effect = enum { prepare, order, tidy };
const T = machine.Table(State, Event, Effect);

const both: []const Event = &.{ .yes, .no };

const sound: T = .{
    .name = "sound",
    .initial = .preparing,
    .promises = .init(.{ .prepare = .{ .reversible = .tidy }, .order = .final, .tidy = .atomic }),
    .rules = .init(.{
        .preparing = .{ .run = .{ .effect = .prepare, .ok = .asking, .failed = .{ .go = .undoing }, .restart = .again, .ignores = both } },
        .asking = .{ .wait = .{
            .timeout_ms = 10,
            .timeout = .undoing,
            .restart = .again,
            .on = &.{ .{ .event = .yes, .to = .ordering }, .{ .event = .no, .to = .undoing } },
        } },
        .ordering = .{ .run = .{ .effect = .order, .ok = .done, .failed = .{ .go = .undoing }, .restart = .again, .ignores = both } },
        .undoing = .{ .run = .{ .effect = .tidy, .ok = .undone, .failed = .retry, .restart = .again, .ignores = both } },
        .done = .{ .finish = .done },
        .undone = .{ .finish = .undone },
    }),
};

fn expectMistake(expected: []const u8, state: State, rule: T.Rule) !void {
    var table = sound;
    table.rules.set(state, rule);
    try std.testing.expectEqualStrings(expected, machine.verify(table) orelse "no mistake found");
}

fn changed(state: State, comptime field: []const u8, value: anytype) T.Rule {
    var rule = sound.rules.get(state);
    switch (rule) {
        .run => |*run| if (@hasField(T.Run, field)) {
            @field(run, field) = value;
        },
        .wait => |*wait| if (@hasField(T.Wait, field)) {
            @field(wait, field) = value;
        },
        .finish => {},
    }
    return rule;
}

test "a sound table has no mistakes" {
    try std.testing.expectEqual(null, machine.verify(sound));
}

test "mistakes are found" {
    try expectMistake("a state can't be reached", .asking, changed(.asking, "on", @as([]const T.On, &.{
        .{ .event = .yes, .to = .undoing }, .{ .event = .no, .to = .undoing },
    })));
    try expectMistake("a state never leads to an end", .undoing, changed(.undoing, "ok", State.undoing));
    try expectMistake("a wait needs a timeout", .asking, changed(.asking, "timeout_ms", @as(u64, 0)));
    try expectMistake("a state neither handles nor ignores an event", .ordering, changed(.ordering, "ignores", @as([]const Event, &.{.yes})));
    try expectMistake("a state mentions an event twice", .asking, changed(.asking, "ignores", @as([]const Event, &.{.no})));
    try expectMistake("undoing can't be given up", .undoing, changed(.undoing, "failed", T.Failed{ .go = .undone }));
    try expectMistake("an effect can be left behind without being undone", .preparing, changed(.preparing, "failed", T.Failed{ .go = .undone }));
    try expectMistake("a final effect can't be followed by undoing", .ordering, changed(.ordering, "ok", State.undoing));
}

test "nothing may fail after a final effect" {
    var table = sound;
    table.promises.set(.prepare, .final);
    table.rules.set(.asking, changed(.asking, "timeout", State.done));
    table.rules.set(.asking, .{ .wait = .{
        .timeout_ms = 10,
        .timeout = .done,
        .restart = .again,
        .on = &.{ .{ .event = .yes, .to = .ordering }, .{ .event = .no, .to = .done } },
    } });
    table.rules.set(.undone, .{ .finish = .done });
    try std.testing.expectEqualStrings("a step after a final effect may fail", machine.verify(table).?);
}
