//! Runs a commit through every combination of failures, answers and crashes, up
//! to one of each in `zig build test` and two in `zig build exhaust`. A crash can come before or after
//! anything that lasts, and in the middle of writing the journal.

const std = @import("std");
const machine = @import("machine");
const commit = @import("commit.zig");
const Chooser = @import("Chooser.zig");
const depth = @import("options").depth;
const testing = std.testing;
const record = machine.record;

const previous = 7;
const candidate = 8;
const input: commit.Input = .{ .previous = previous, .candidate = candidate };

const Error = error{ Killed, PowerCut };

const Crash = enum { none, killed, power_cut };

/// Everything that lasts longer than the process.
const World = struct {
    chooser: *Chooser,
    crashes_left: u8 = depth,
    failures_left: u8 = depth,
    /// Kept by the kernel until the power goes.
    firewall: u32 = previous,
    routes: u32 = previous,
    /// Kept on the disk.
    confirmed: u32 = previous,
    journal: Journal = .{},

    fn mayCrash(w: *World) Error!void {
        if (w.crashes_left == 0) return;
        const crash = w.chooser.pick(Crash);
        if (crash == .none) return;
        w.crashes_left -= 1;
        return if (crash == .killed) error.Killed else error.PowerCut;
    }

    fn mayFail(w: *World) bool {
        if (w.failures_left == 0) return false;
        const fails = w.chooser.pick(enum { works, fails }) == .fails;
        w.failures_left -= @intFromBool(fails);
        return fails;
    }

    fn set(w: *World, place: *u32, value: u32) Error!bool {
        try w.mayCrash();
        if (w.mayFail()) return false;
        place.* = value;
        try w.mayCrash();
        return true;
    }

    fn install(w: *World, generation: u32) Error!machine.Outcome {
        if (!try w.set(&w.firewall, generation)) return .failed;
        if (!try w.set(&w.routes, generation)) return .failed;
        return .ok;
    }

    pub fn perform(w: *World, effect: commit.Effect, in: commit.Input) Error!machine.Outcome {
        return switch (effect) {
            .check => if (w.mayFail()) .failed else .ok,
            .install => w.install(in.candidate),
            .record => if (try w.set(&w.confirmed, in.candidate)) .ok else .failed,
            .restore => if (try w.set(&w.confirmed, in.previous)) w.install(in.previous) else .failed,
        };
    }

    /// What happens before seraglio looks at its journal.
    fn boot(w: *World, err: Error) void {
        if (err == error.PowerCut) {
            w.firewall = w.confirmed;
            w.routes = w.confirmed;
        }
        w.journal.load();
    }
};

/// Keeps its image in memory, with the codec that the file uses.
const Journal = struct {
    image: record.Image = @splat(@splat(0)),
    sequence: u64 = 0,
    full: bool = false,

    fn load(j: *Journal) void {
        j.sequence = if (record.latest(&j.image)) |found| found.sequence else 0;
    }

    pub fn read(j: *const Journal) ?record.Record {
        return if (record.latest(&j.image)) |found| found.record else null;
    }

    pub fn write(j: *Journal, new: record.Record) (Error || error{ RecordTooLong, DiskFull })!void {
        const world: *World = @alignCast(@fieldParentPtr("journal", j));
        const slot = &j.image[record.slotFor(j.sequence + 1)];
        const bytes = try record.encode(j.sequence + 1, new);
        try world.mayCrash();
        @memcpy(slot[0..30], bytes[0..30]);
        try world.mayCrash();
        if (j.full or world.mayFail()) return error.DiskFull;
        slot.* = bytes;
        j.sequence += 1;
        try world.mayCrash();
    }
};

const Commit = commit.Commit(Journal);

const Answer = enum { confirm, cancel, silence };

const Result = struct { finish: ?@TypeOf(commit.table).Finish, answer: ?Answer };

fn run(world: *World) !Result {
    var now: u64 = 0;
    var answer: ?Answer = null;
    var engine: ?Commit = null;
    var began = false;
    while (true) {
        // Bounds the test if the engine should ever loop.
        now += 1;
        if (now > 100 * commit.trial_ms) return error.NeverEnds;
        const progress = attempt(world, &engine, &began, &answer, &now) catch |err| switch (err) {
            error.Killed, error.PowerCut => |crash| {
                engine = null;
                began = true;
                world.boot(crash);
                continue;
            },
            error.DiskFull => {
                if (engine == null and world.journal.read() == null) return .{ .finish = null, .answer = null };
                continue;
            },
            else => return err,
        } orelse return .{ .finish = null, .answer = answer };
        switch (progress) {
            .working => {},
            .waiting => |until| now = until,
            .finished => |finish| return .{ .finish = finish, .answer = answer },
        }
    }
}

/// Null when a restart finds nothing left to do.
fn attempt(world: *World, engine: *?Commit, began: *bool, answer: *?Answer, now: *u64) !?Commit.Progress {
    if (engine.* == null) {
        if (began.*) {
            engine.* = try Commit.recover(&world.journal, now.*) orelse return null;
        } else engine.* = try .start(&world.journal, input, now.*);
        began.* = true;
    }
    const running = &engine.*.?;
    if (running.state == .trial and answer.* == null) {
        const choice = world.chooser.pick(Answer);
        switch (choice) {
            .confirm => _ = try running.send(.confirm, now.*),
            .cancel => _ = try running.send(.cancel, now.*),
            .silence => {},
        }
        answer.* = choice;
    }
    return try running.step(world, now.*);
}

test "a commit always ends on one whole generation" {
    var chooser: Chooser = .{};
    var runs: usize = 0;
    var finished: std.EnumArray(enum { kept, reverted, nothing }, usize) = .initFill(0);
    while (true) {
        runs += 1;
        var world: World = .{ .chooser = &chooser };
        errdefer std.debug.print("run {d}: {any}\n{any}\n", .{ runs, chooser.taken[0..chooser.made], world });
        const result = try run(&world);

        try testing.expectEqual(world.confirmed, world.firewall);
        try testing.expectEqual(world.confirmed, world.routes);
        if (result.finish) |finish| {
            try testing.expectEqual(if (finish == .done) @as(u32, candidate) else previous, world.confirmed);
            finished.getPtr(if (finish == .done) .kept else .reverted).* += 1;
        } else finished.getPtr(.nothing).* += 1;
        if (world.confirmed == candidate) try testing.expectEqual(.confirm, result.answer);

        // Another commit can start straight away.
        try testing.expectEqual(null, try Commit.recover(&world.journal, 0));
        if (!chooser.next()) break;
    }
    for (finished.values) |count| try testing.expect(count > 0);
}

test "only one commit at a time" {
    var chooser: Chooser = .{};
    var world: World = .{ .chooser = &chooser, .crashes_left = 0, .failures_left = 0 };
    _ = try Commit.start(&world.journal, input, 0);
    try testing.expectError(error.Busy, Commit.start(&world.journal, input, 0));
}

test "a full disk can't keep a trial running" {
    var chooser: Chooser = .{};
    var world: World = .{ .chooser = &chooser, .crashes_left = 0, .failures_left = 0 };
    var engine: Commit = try .start(&world.journal, input, 0);
    while (engine.state != .trial) _ = try engine.step(&world, 0);
    try testing.expectEqual(candidate, world.firewall);

    world.journal.full = true;
    _ = try engine.step(&world, commit.trial_ms);
    _ = try testing.expectError(error.DiskFull, engine.step(&world, commit.trial_ms));
    try testing.expectEqual(previous, world.firewall);
    try testing.expectEqual(previous, world.routes);

    // The end is recorded once there is room.
    world.journal.full = false;
    while (engine.state != .reverted) _ = try engine.step(&world, commit.trial_ms);
}
