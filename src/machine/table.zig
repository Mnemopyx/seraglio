//! An action described as data: its states, what each one does, and where each
//! outcome leads.

const std = @import("std");

/// `State`, `Event` and `Effect` are enums. Events come from outside. Effects
/// are what the action does, and are safe to repeat.
pub fn Table(comptime S: type, comptime E: type, comptime F: type) type {
    return struct {
        /// Identifies the action in the journal, so it can't change while one
        /// is running.
        name: []const u8,
        initial: State,
        promises: std.EnumArray(Effect, Promise),
        rules: std.EnumArray(State, Rule),

        pub const State = S;
        pub const Event = E;
        pub const Effect = F;

        /// What an effect offers if a later step fails.
        pub const Promise = union(enum) {
            /// It happens entirely or not at all, and leaves nothing to undo.
            atomic,
            /// The effect that undoes it, even if it was only partly done.
            reversible: Effect,
            /// It can't be undone, so nothing after it may fail.
            final,
        };

        pub const Rule = union(enum) {
            run: Run,
            wait: Wait,
            finish: Finish,
        };

        /// Carries out one effect.
        pub const Run = struct {
            effect: Effect,
            ok: State,
            failed: Failed,
            restart: Restart,
            on: []const On = &.{},
            ignores: []const Event = &.{},
        };

        /// Waits for an event, but never forever.
        pub const Wait = struct {
            timeout_ms: u64,
            timeout: State,
            restart: Restart,
            on: []const On = &.{},
            ignores: []const Event = &.{},
        };

        pub const Finish = enum {
            /// The action did what was asked.
            done,
            /// Everything is as it was before.
            undone,
        };

        pub const Failed = union(enum) {
            go: State,
            /// Try again, with growing delays, until it works.
            retry,
        };

        /// What to do when the process starts and finds itself in this state.
        pub const Restart = union(enum) {
            again,
            go: State,
        };

        pub const On = struct { event: Event, to: State };
    };
}
