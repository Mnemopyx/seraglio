//! Runs any table. The only place where an action's effects are carried out.

const std = @import("std");
const verify = @import("verify.zig").verify;
const Record = @import("record.zig").Record;

pub const Outcome = enum { ok, failed };

const first_delay_ms = 1_000;
const longest_delay_ms = 60_000;

/// `Input` is an extern struct saying what the action works on. `Journal` is
/// `FileJournal` outside of tests. All times are milliseconds on a clock that
/// never goes backwards.
pub fn Engine(comptime table: anytype, comptime Input: type, comptime Journal: type) type {
    const T = @TypeOf(table);
    comptime {
        @setEvalBranchQuota(100_000);
        if (verify(table)) |mistake| @compileError(table.name ++ ": " ++ mistake);
    }

    return struct {
        const Self = @This();

        journal: *Journal,
        input: Input,
        state: T.State,
        /// The state a restart would find. Behind `state` only after a failed
        /// write that made no difference.
        journaled: T.State,
        failures: u6 = 0,
        /// When a wait ends, or a failed effect is tried again.
        wake_at: u64 = 0,

        pub const Progress = union(enum) {
            /// Call `step` again.
            working,
            /// Call `step` again at this time, or after an event.
            waiting: u64,
            finished: T.Finish,
        };

        /// Begins a new action. Fails if one is unfinished.
        pub fn start(journal: *Journal, input: Input, now: u64) !Self {
            if (try unfinished(journal) != null) return error.Busy;
            try writeState(journal, table.initial, input);
            var self: Self = .{ .journal = journal, .input = input, .state = table.initial, .journaled = table.initial };
            self.enter(table.initial, now);
            return self;
        }

        /// Picks up an action that was cut short, if there is one.
        pub fn recover(journal: *Journal, now: u64) !?Self {
            const found = try unfinished(journal) orelse return null;
            var self: Self = .{ .journal = journal, .input = found.input, .state = found.state, .journaled = found.state };
            const next = afterRestart(found.state);
            if (next == found.state) self.enter(next, now) else try self.go(next, now);
            return self;
        }

        /// Does the next thing there is to do. `world.perform` carries out an
        /// effect. If it returns an error rather than an outcome, nothing has
        /// been decided, and `step` can be called again.
        pub fn step(self: *Self, world: anytype, now: u64) !Progress {
            switch (table.rules.get(self.state)) {
                .finish => |finish| return .{ .finished = finish },
                .wait => |wait| {
                    if (now < self.wake_at) return .{ .waiting = self.wake_at };
                    try self.go(wait.timeout, now);
                },
                .run => |run| {
                    if (now < self.wake_at) return .{ .waiting = self.wake_at };
                    switch (@as(Outcome, try world.perform(run.effect, self.input))) {
                        .ok => try self.go(run.ok, now),
                        .failed => switch (run.failed) {
                            .go => |next| try self.go(next, now),
                            .retry => {
                                const delay = @as(u64, first_delay_ms) << @min(self.failures, 10);
                                self.wake_at = now + @min(delay, longest_delay_ms);
                                self.failures +|= 1;
                                return .{ .waiting = self.wake_at };
                            },
                        },
                    }
                },
            }
            return .working;
        }

        /// Returns false if the event means nothing in this state.
        pub fn send(self: *Self, event: T.Event, now: u64) !bool {
            const handled = switch (table.rules.get(self.state)) {
                .finish => return false,
                inline .run, .wait => |rule| rule.on,
            };
            for (handled) |on| if (on.event == event) {
                try self.go(on.to, now);
                return true;
            };
            return false;
        }

        /// The journal is written first, so a state's effect never runs before
        /// a restart would know about it. If the write fails, moving on is
        /// still safe when a restart would lead to the same state anyway.
        fn go(self: *Self, next: T.State, now: u64) !void {
            if (writeState(self.journal, next, self.input)) {
                self.journaled = next;
            } else |err| {
                if (afterRestart(self.journaled) != next) return err;
            }
            self.enter(next, now);
        }

        fn enter(self: *Self, state: T.State, now: u64) void {
            self.state = state;
            self.failures = 0;
            self.wake_at = switch (table.rules.get(state)) {
                .wait => |wait| now + wait.timeout_ms,
                else => now,
            };
        }

        fn afterRestart(state: T.State) T.State {
            return switch (table.rules.get(state)) {
                .finish => state,
                inline .run, .wait => |rule| switch (rule.restart) {
                    .again => state,
                    .go => |next| next,
                },
            };
        }

        const Unfinished = struct { state: T.State, input: Input };

        fn unfinished(journal: *Journal) error{UnknownAction}!?Unfinished {
            const found: Record = journal.read() orelse return null;
            if (!std.mem.eql(u8, found.machine, table.name)) return error.UnknownAction;
            const state = std.meta.stringToEnum(T.State, found.state) orelse return error.UnknownAction;
            if (found.input.len != @sizeOf(Input)) return error.UnknownAction;
            if (table.rules.get(state) == .finish) return null;
            return .{ .state = state, .input = std.mem.bytesToValue(Input, found.input) };
        }

        fn writeState(journal: *Journal, state: T.State, input: Input) !void {
            return journal.write(.{
                .machine = table.name,
                .state = @tagName(state),
                .input = std.mem.asBytes(&input),
            });
        }
    };
}
