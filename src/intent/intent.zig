//! What networks are for and what they may reach.
//!
//! `parse` reads an intent from ZON and `validate` reports what is wrong with
//! it. Both allocate only in the caller's arena, so a draft is dropped whole.

const std = @import("std");
const types = @import("types.zig");

pub const Name = types.Name;
pub const Intent = types.Intent;
pub const Attachment = types.Attachment;
pub const Network = types.Network;
pub const Newcomers = types.Newcomers;
pub const Device = types.Device;
pub const Uplink = types.Uplink;
pub const Service = types.Service;
pub const Endpoint = types.Endpoint;
pub const Protocol = types.Protocol;
pub const PortRange = types.PortRange;
pub const Target = types.Target;
pub const RouterService = types.RouterService;
pub const Priority = types.Priority;
pub const Grant = types.Grant;
pub const Invariant = types.Invariant;
pub const Mode = types.Mode;
pub const Change = types.Change;
pub const Action = types.Action;
pub const Reroute = types.Reroute;

pub const Prefix = @import("prefix.zig").Prefix;
pub const Mac = @import("mac.zig").Mac;
pub const Problem = @import("Problem.zig");
pub const validate = @import("validate.zig").validate;

pub const Diagnostics = std.zon.parse.Diagnostics;

/// On `error.ParseZon`, `diagnostics` says where and why.
pub fn parse(
    gpa: std.mem.Allocator,
    arena: std.mem.Allocator,
    source: [:0]const u8,
    diagnostics: *Diagnostics,
) error{ OutOfMemory, ParseZon }!Intent {
    return std.zon.parse.fromSlice(Intent, .{
        .gpa = gpa,
        .arena = arena,
        .source = source,
        .diagnostics = diagnostics,
    });
}

test {
    _ = @import("prefix.zig");
    _ = @import("mac.zig");
    _ = @import("test.zig");
}
