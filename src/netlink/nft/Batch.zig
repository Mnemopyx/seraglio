//! Changes that the kernel applies together or not at all.

const std = @import("std");
const linux = std.os.linux;
const uapi = @import("uapi");
const Writer = @import("../Writer.zig");
const Socket = @import("../Socket.zig");
const reader = @import("../reader.zig");
const types = @import("types.zig");
const expression = @import("expression.zig");

const Batch = @This();

writer: Writer,
/// Messages so far. Each one's sequence number is its position, from 1.
count: u32 = 0,
last: ?usize = null,

pub const Error = Writer.Error || error{OriginTooLong};

const create = uapi.NLM_F_REQUEST | uapi.NLM_F_CREATE;

/// With a generation, the kernel refuses the batch if the ruleset has changed
/// since that generation was read.
pub fn init(buffer: []u8, generation: ?u32) Error!Batch {
    var batch: Batch = .{ .writer = .{ .buffer = buffer } };
    const w = &batch.writer;
    const message = try batch.boundary(uapi.NFNL_MSG_BATCH_BEGIN, 0);
    if (generation) |id| try w.attributeInt(uapi.NFNL_BATCH_GENID, u32, id);
    w.endMessage(message);
    return batch;
}

/// Leaves an empty table, whether or not it existed before.
pub fn replaceTable(batch: *Batch, table: types.Table) Error!void {
    // Creating it first means the delete always has something to delete.
    try batch.tableMessage(uapi.NFT_MSG_NEWTABLE, create, table);
    try batch.tableMessage(uapi.NFT_MSG_DELTABLE, uapi.NLM_F_REQUEST, table);
    try batch.tableMessage(uapi.NFT_MSG_NEWTABLE, create, table);
}

fn tableMessage(batch: *Batch, kind: c_int, flags: u16, table: types.Table) Error!void {
    const w = &batch.writer;
    const message = try batch.begin(kind, flags, table);
    try w.attributeString(uapi.NFTA_TABLE_NAME, table.name);
    w.endMessage(message);
}

pub fn addChain(batch: *Batch, table: types.Table, chain: types.Chain) Error!void {
    const w = &batch.writer;
    const message = try batch.begin(uapi.NFT_MSG_NEWCHAIN, create, table);
    try w.attributeString(uapi.NFTA_CHAIN_TABLE, table.name);
    try w.attributeString(uapi.NFTA_CHAIN_NAME, chain.name);
    const hook = try w.beginNested(uapi.NFTA_CHAIN_HOOK);
    try w.attributeInt(uapi.NFTA_HOOK_HOOKNUM, u32, @backingInt(chain.hook));
    try w.attributeInt(uapi.NFTA_HOOK_PRIORITY, i32, chain.priority);
    try w.endNested(hook);
    try w.attributeInt(uapi.NFTA_CHAIN_POLICY, u32, @backingInt(chain.policy));
    try w.attributeString(uapi.NFTA_CHAIN_TYPE, "filter");
    w.endMessage(message);
}

/// Adds the rule after those already in its chain.
pub fn addRule(batch: *Batch, table: types.Table, rule: types.Rule) Error!void {
    if (rule.origin.len > types.Rule.origin_max) return error.OriginTooLong;
    const w = &batch.writer;
    const message = try batch.begin(uapi.NFT_MSG_NEWRULE, create | uapi.NLM_F_APPEND, table);
    try w.attributeString(uapi.NFTA_RULE_TABLE, table.name);
    try w.attributeString(uapi.NFTA_RULE_CHAIN, rule.chain);
    const list = try w.beginNested(uapi.NFTA_RULE_EXPRESSIONS);
    for (rule.expressions) |item| try expression.write(w, item);
    try w.endNested(list);
    // User data is a list of (type, length, value). Type 0 is a comment.
    const comment = [2]u8{ 0, @intCast(rule.origin.len + 1) };
    try w.attribute(uapi.NFTA_RULE_USERDATA, &.{ &comment, rule.origin, "\x00" });
    w.endMessage(message);
}

fn begin(batch: *Batch, kind: c_int, flags: u16, table: types.Table) Error!Writer.Open {
    const start = batch.writer.len;
    const message = try batch.writer.beginMessage(types.messageKind(kind), flags, batch.count + 1);
    try batch.writer.append(std.mem.asBytes(&types.header(@backingInt(table.family), 0)));
    batch.count += 1;
    batch.last = start;
    return message;
}

fn boundary(batch: *Batch, kind: u16, sequence: u32) Error!Writer.Open {
    const message = try batch.writer.beginMessage(kind, uapi.NLM_F_REQUEST, sequence);
    try batch.writer.append(std.mem.asBytes(&types.header(0, uapi.NFNL_SUBSYS_NFTABLES)));
    return message;
}

pub const Outcome = union(enum) {
    accepted,
    /// The ruleset changed after the batch's generation was read.
    stale,
    rejected: Rejection,
};

pub const Rejection = struct {
    /// Which message was at fault, counting from 0 in the order they were
    /// added. Null when it was the batch as a whole.
    message: ?u32,
    code: linux.E,
};

pub const CommitError = Error || Socket.Error || reader.Error || error{NoReply};

/// Sends the batch, which can't be added to afterwards. Unless the outcome is
/// `accepted`, nothing has changed. After an error the outcome is unknown, and
/// the ruleset has to be read back.
pub fn commit(batch: *Batch, socket: Socket) CommitError!Outcome {
    const last = batch.last orelse return .accepted;
    // The kernel reports errors unasked. Asking for one acknowledgement, on
    // the last message, is enough to recognize success.
    const flags = batch.writer.buffer[last + 6 ..][0..2];
    std.mem.writeInt(u16, flags, std.mem.readInt(u16, flags, .native) | @as(u16, uapi.NLM_F_ACK), .native);
    batch.writer.endMessage(try batch.boundary(uapi.NFNL_MSG_BATCH_END, batch.count + 1));
    try socket.send(batch.writer.written());

    // The kernel handles a batch while it is being sent, so every reply is
    // already waiting.
    var acknowledged = false;
    var rejection: ?Rejection = null;
    var buffer: [512]u8 = undefined;
    while (try socket.receive(&buffer, .poll)) |bytes| {
        var messages: reader.Messages = .{ .bytes = bytes };
        while (try messages.next()) |message| {
            if (message.kind != uapi.NLMSG_ERROR) continue;
            const code = try Socket.status(message);
            if (code == .SUCCESS) {
                if (message.sequence == batch.count) acknowledged = true;
            } else if (rejection == null) {
                rejection = .{
                    .message = if (message.sequence == 0) null else message.sequence - 1,
                    .code = code,
                };
            }
        }
    }
    if (rejection) |found| {
        if (found.message == null and found.code == .RESTART) return .stale;
        return .{ .rejected = found };
    }
    return if (acknowledged) .accepted else error.NoReply;
}
