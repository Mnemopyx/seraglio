//! Replaces the running configuration with a new generation, on trial until
//! someone confirms that it works.

const machine = @import("machine");

pub const Input = extern struct {
    /// The confirmed generation, to go back to.
    previous: u32,
    candidate: u32,
};

pub const State = enum { checking, installing, trial, recording, reverting, refused, confirmed, reverted };

pub const Event = enum { confirm, cancel };

pub const Effect = enum {
    /// Every part agrees that it can run the candidate.
    check,
    /// The kernel is made to match the candidate.
    install,
    /// The candidate becomes the confirmed generation.
    record,
    /// The previous generation is confirmed again, and the kernel matches it.
    restore,
};

pub const trial_ms = 2 * 60 * 1000;

const both: []const Event = &.{ .confirm, .cancel };

pub const table: machine.Table(State, Event, Effect) = .{
    .name = "commit",
    .initial = .checking,
    .promises = .init(.{
        .check = .atomic,
        .install = .{ .reversible = .restore },
        .record = .{ .reversible = .restore },
        .restore = .atomic,
    }),
    .rules = .init(.{
        .checking = .{ .run = .{
            .effect = .check,
            .ok = .installing,
            .failed = .{ .go = .refused },
            .restart = .again,
            .ignores = both,
        } },
        .installing = .{ .run = .{
            .effect = .install,
            .ok = .trial,
            .failed = .{ .go = .reverting },
            .restart = .{ .go = .reverting },
            .ignores = both,
        } },
        .trial = .{ .wait = .{
            .timeout_ms = trial_ms,
            .timeout = .reverting,
            .restart = .{ .go = .reverting },
            .on = &.{
                .{ .event = .confirm, .to = .recording },
                .{ .event = .cancel, .to = .reverting },
            },
        } },
        // Confirmation counts once it is recorded. Until then, nobody has been
        // told that the change is kept.
        .recording = .{ .run = .{
            .effect = .record,
            .ok = .confirmed,
            .failed = .{ .go = .reverting },
            .restart = .{ .go = .reverting },
            .ignores = both,
        } },
        .reverting = .{ .run = .{
            .effect = .restore,
            .ok = .reverted,
            .failed = .retry,
            .restart = .again,
            .ignores = both,
        } },
        .refused = .{ .finish = .undone },
        .confirmed = .{ .finish = .done },
        .reverted = .{ .finish = .undone },
    }),
};

pub fn Commit(comptime Journal: type) type {
    return machine.Engine(table, Input, Journal);
}
