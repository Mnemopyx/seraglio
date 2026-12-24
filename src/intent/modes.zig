//! Checks that every outage is planned, and that each plan says what happens
//! to every grant it affects.

const std = @import("std");

const types = @import("types.zig");
const validate = @import("validate.zig");
const Checker = validate.Checker;
const find = validate.find;

pub fn checkModes(c: *Checker) !void {
    const modes = c.intent.modes;
    for (modes, 0..) |mode, i| {
        if (mode.down.len == 0)
            try c.report(.{ .section = .mode, .item = mode.name, .kind = .no_outage });
        for (mode.down) |name| try c.checkUplink(.mode, mode.name, name);
        for (modes[0..i]) |other| if (sameNames(mode.down, other.down))
            try c.report(.{ .section = .mode, .item = mode.name, .kind = .duplicate_outage, .subject = other.name });
        try checkChanges(c, mode);
        try checkCoverage(c, mode);
    }
    for (c.intent.uplinks) |uplink| {
        if (isUsed(c, uplink.name) and !hasOutage(modes, uplink.name))
            try c.report(.{ .section = .uplink, .item = uplink.name, .kind = .unplanned_outage });
    }
}

fn checkChanges(c: *Checker, mode: types.Mode) !void {
    for (mode.changes, 0..) |change, i| {
        for (mode.changes[0..i]) |other| if (std.mem.eql(u8, other.grant, change.grant)) {
            try c.report(.{ .section = .mode, .item = mode.name, .kind = .duplicate_change, .subject = change.grant });
            break;
        };
        const grant = find(c.intent.grants, change.grant) orelse {
            try c.report(.{ .section = .mode, .item = mode.name, .kind = .unknown_grant, .subject = change.grant });
            continue;
        };
        if (!isDisrupted(mode, grant))
            try c.report(.{ .section = .mode, .item = mode.name, .kind = .change_not_needed, .subject = grant.name });
        switch (change.action) {
            .stop => {},
            .reroute => |reroute| {
                try c.checkUplink(.mode, mode.name, reroute.via);
                if (contains(mode.down, reroute.via))
                    try c.report(.{ .section = .mode, .item = mode.name, .kind = .fallback_is_down, .subject = grant.name });
                if (reroute.limit_kbps == 0)
                    try c.report(.{ .section = .mode, .item = mode.name, .kind = .zero_rate, .subject = grant.name });
            },
        }
    }
}

fn checkCoverage(c: *Checker, mode: types.Mode) !void {
    for (c.intent.grants) |grant| {
        if (!isDisrupted(mode, grant)) continue;
        for (mode.changes) |change| {
            if (std.mem.eql(u8, change.grant, grant.name)) break;
        } else try c.report(.{ .section = .mode, .item = mode.name, .kind = .fallback_unstated, .subject = grant.name });
    }
}

fn isDisrupted(mode: types.Mode, grant: types.Grant) bool {
    return contains(mode.down, grant.via orelse return false);
}

fn isUsed(c: *Checker, uplink: types.Name) bool {
    for (c.intent.grants) |grant| {
        if (std.mem.eql(u8, grant.via orelse continue, uplink)) return true;
    }
    return false;
}

fn hasOutage(modes: []const types.Mode, uplink: types.Name) bool {
    for (modes) |mode| if (sameNames(mode.down, &.{uplink})) return true;
    return false;
}

fn sameNames(a: []const types.Name, b: []const types.Name) bool {
    for (a) |name| if (!contains(b, name)) return false;
    for (b) |name| if (!contains(a, name)) return false;
    return true;
}

fn contains(names: []const types.Name, name: types.Name) bool {
    for (names) |other| if (std.mem.eql(u8, other, name)) return true;
    return false;
}
