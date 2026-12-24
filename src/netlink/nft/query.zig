//! Reads back what the kernel holds.

const std = @import("std");
const uapi = @import("uapi");
const Writer = @import("../Writer.zig");
const Socket = @import("../Socket.zig");
const reader = @import("../reader.zig");
const types = @import("types.zig");
const expression = @import("expression.zig");

pub const Error = Socket.Replies.Error || Writer.Error;

/// A buffer this large holds any reply to these queries.
pub const buffer_size = 32 * 1024;

/// Changes every time the ruleset does.
pub fn generation(socket: Socket, buffer: []u8) Error!u32 {
    var storage: [64]u8 = undefined;
    var w: Writer = .{ .buffer = &storage };
    const message = try w.beginMessage(types.messageKind(uapi.NFT_MSG_GETGEN), uapi.NLM_F_REQUEST | uapi.NLM_F_ACK, 1);
    try w.append(std.mem.asBytes(&types.header(0, 0)));
    w.endMessage(message);

    var replies = try socket.request(w.written(), buffer);
    var id: ?u32 = null;
    while (try replies.next()) |reply| {
        var attributes = try attributesOf(reply);
        while (try attributes.next()) |attribute| {
            if (attribute.kind == uapi.NFTA_GEN_ID) id = try attribute.int(u32);
        }
    }
    return id orelse error.Malformed;
}

/// Every rule in a table, in order. A missing table has no rules.
pub fn rules(socket: Socket, buffer: []u8, table: types.Table) Error!Rules {
    var storage: [512]u8 = undefined;
    var w: Writer = .{ .buffer = &storage };
    const message = try w.beginMessage(types.messageKind(uapi.NFT_MSG_GETRULE), uapi.NLM_F_REQUEST | uapi.NLM_F_DUMP, 1);
    try w.append(std.mem.asBytes(&types.header(@backingInt(table.family), 0)));
    try w.attributeString(uapi.NFTA_RULE_TABLE, table.name);
    w.endMessage(message);
    return .{ .replies = try socket.request(w.written(), buffer) };
}

pub const Rules = struct {
    replies: Socket.Replies,

    /// The rule is valid until the next call.
    pub fn next(it: *Rules) Error!?InstalledRule {
        const reply = try it.replies.next() orelse return null;
        var rule: InstalledRule = .{ .chain = "", .handle = 0, .origin = null, .expressions = .{} };
        var attributes = try attributesOf(reply);
        while (try attributes.next()) |attribute| switch (attribute.kind) {
            uapi.NFTA_RULE_CHAIN => rule.chain = try attribute.string(),
            uapi.NFTA_RULE_HANDLE => rule.handle = try attribute.int(u64),
            uapi.NFTA_RULE_EXPRESSIONS => rule.expressions = .{ .attributes = attribute.nested() },
            uapi.NFTA_RULE_USERDATA => rule.origin = try comment(attribute.value),
            else => {},
        };
        return rule;
    }
};

pub const InstalledRule = struct {
    chain: []const u8,
    /// The kernel's name for this rule.
    handle: u64,
    /// Null for a rule that didn't come from an intent.
    origin: ?[]const u8,
    expressions: Expressions,
};

pub const Expressions = struct {
    attributes: reader.Attributes = .{},

    /// An expression this module doesn't write is `error.Unrecognized`.
    pub fn next(it: *Expressions) (reader.Error || error{Unrecognized})!?types.Expression {
        const element = try it.attributes.next() orelse return null;
        return try expression.read(element) orelse error.Unrecognized;
    }
};

fn attributesOf(message: reader.Message) reader.Error!reader.Attributes {
    const len = @sizeOf(uapi.struct_nfgenmsg);
    if (message.body.len < len) return error.Malformed;
    return .{ .bytes = message.body[len..] };
}

fn comment(data: []const u8) reader.Error!?[]const u8 {
    var rest = data;
    while (rest.len > 0) {
        if (rest.len < 2 or rest.len - 2 < rest[1]) return error.Malformed;
        const value = rest[2..][0..rest[1]];
        if (rest[0] == 0) return std.mem.trimEnd(u8, value, "\x00");
        rest = rest[2 + value.len ..];
    }
    return null;
}
