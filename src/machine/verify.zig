//! Finds mistakes in a table. The engine runs this while compiling, so a table
//! with a mistake doesn't build.

const std = @import("std");

/// Describes the first mistake found, or returns null.
pub fn verify(table: anytype) ?[]const u8 {
    const T = @TypeOf(table);
    const states = std.enums.values(T.State);

    const used = reach(table, table.initial, null);
    for (states) |state| {
        if (!used.contains(state)) return "a state can't be reached";
        if (!finishes(table, reach(table, state, null))) return "a state never leads to an end";
        switch (table.rules.get(state)) {
            .finish => {},
            .wait => |wait| {
                if (wait.timeout_ms == 0) return "a wait needs a timeout";
                if (eventMistake(T, wait.on, wait.ignores)) |mistake| return mistake;
            },
            .run => |run| {
                if (eventMistake(T, run.on, run.ignores)) |mistake| return mistake;
                if (promiseMistake(table, state, run)) |mistake| return mistake;
            },
        }
    }
    return null;
}

fn eventMistake(comptime T: type, on: []const T.On, ignores: []const T.Event) ?[]const u8 {
    for (std.enums.values(T.Event)) |event| {
        var mentions: usize = 0;
        for (on) |item| mentions += @intFromBool(item.event == event);
        for (ignores) |ignored| mentions += @intFromBool(ignored == event);
        if (mentions == 0) return "a state neither handles nor ignores an event";
        if (mentions > 1) return "a state mentions an event twice";
    }
    return null;
}

fn promiseMistake(table: anytype, state: @TypeOf(table).State, run: @TypeOf(table).Run) ?[]const u8 {
    const T = @TypeOf(table);
    for (std.enums.values(T.Effect)) |effect| switch (table.promises.get(effect)) {
        .reversible => |undo| if (undo == run.effect and run.failed != .retry)
            return "undoing can't be given up",
        else => {},
    };
    switch (table.promises.get(run.effect)) {
        .atomic => {},
        .reversible => |undo| {
            const without = reach(table, state, undo);
            for (std.enums.values(T.State)) |other| {
                if (without.contains(other) and isFinish(table, other, .undone))
                    return "an effect can be left behind without being undone";
            }
        },
        .final => {
            const after = reach(table, run.ok, null);
            for (std.enums.values(T.State)) |other| {
                if (!after.contains(other)) continue;
                if (isFinish(table, other, .undone)) return "a final effect can't be followed by undoing";
                switch (table.rules.get(other)) {
                    .run => |next| if (next.failed != .retry) return "a step after a final effect may fail",
                    else => {},
                }
            }
        },
    }
    return null;
}

/// Every state that can follow `start`, itself included. States that run the
/// effect `avoid` are left out, with whatever only they lead to.
fn reach(
    table: anytype,
    start: @TypeOf(table).State,
    avoid: ?@TypeOf(table).Effect,
) std.EnumSet(@TypeOf(table).State) {
    const T = @TypeOf(table);
    const states = std.enums.values(T.State);
    var found: std.EnumSet(T.State) = .empty;
    found.insert(start);
    // Each pass finds at least one more state, or the last one was enough.
    for (states) |_| for (states) |state| {
        if (!found.contains(state)) continue;
        switch (table.rules.get(state)) {
            .finish => {},
            .run => |run| {
                add(table, &found, run.ok, avoid);
                if (run.failed == .go) add(table, &found, run.failed.go, avoid);
                if (run.restart == .go) add(table, &found, run.restart.go, avoid);
                for (run.on) |on| add(table, &found, on.to, avoid);
            },
            .wait => |wait| {
                add(table, &found, wait.timeout, avoid);
                if (wait.restart == .go) add(table, &found, wait.restart.go, avoid);
                for (wait.on) |on| add(table, &found, on.to, avoid);
            },
        }
    };
    return found;
}

fn add(
    table: anytype,
    found: *std.EnumSet(@TypeOf(table).State),
    state: @TypeOf(table).State,
    avoid: ?@TypeOf(table).Effect,
) void {
    if (avoid) |effect| switch (table.rules.get(state)) {
        .run => |run| if (run.effect == effect) return,
        else => {},
    };
    found.insert(state);
}

fn finishes(table: anytype, states: std.EnumSet(@TypeOf(table).State)) bool {
    for (std.enums.values(@TypeOf(table).State)) |state| {
        if (states.contains(state) and table.rules.get(state) == .finish) return true;
    }
    return false;
}

fn isFinish(table: anytype, state: @TypeOf(table).State, how: @TypeOf(table).Finish) bool {
    return switch (table.rules.get(state)) {
        .finish => |finish| finish == how,
        else => false,
    };
}
