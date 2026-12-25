//! What the journal remembers: which action is in which state, and what it is
//! working on.
//!
//! The journal is an image of two slots, written in turn. A write that is cut
//! short damages only the slot being written, so the state before it survives.

const std = @import("std");

pub const slot_size = 512;
pub const Slot = [slot_size]u8;
pub const Image = [2]Slot;

pub const Record = struct {
    /// Kept as names, so that a newer version understands an older journal.
    machine: []const u8,
    state: []const u8,
    input: []const u8,
};

pub const Found = struct {
    sequence: u64,
    /// Borrows from the image.
    record: Record,
};

const magic = "SGJ1";
const header_size = magic.len + 4 + 8;

pub fn slotFor(sequence: u64) u1 {
    return @truncate(sequence);
}

pub fn encode(sequence: u64, record: Record) error{RecordTooLong}!Slot {
    var slot: Slot = @splat(0);
    slot[0..magic.len].* = magic.*;
    std.mem.writeInt(u64, slot[8..16], sequence, .little);
    var at: usize = header_size;
    for ([_][]const u8{ record.machine, record.state, record.input }) |field| {
        const len = std.math.cast(u8, field.len) orelse return error.RecordTooLong;
        if (slot.len - at < 1 + field.len) return error.RecordTooLong;
        slot[at] = len;
        @memcpy(slot[at + 1 ..][0..field.len], field);
        at += 1 + field.len;
    }
    std.mem.writeInt(u32, slot[4..8], checksum(&slot), .little);
    return slot;
}

/// The newest intact record, if there is one.
pub fn latest(image: *const Image) ?Found {
    const a = decode(&image[0]);
    const b = decode(&image[1]);
    if (a == null or b == null) return a orelse b;
    return if (a.?.sequence > b.?.sequence) a else b;
}

fn decode(slot: *const Slot) ?Found {
    if (!std.mem.eql(u8, slot[0..magic.len], magic)) return null;
    if (std.mem.readInt(u32, slot[4..8], .little) != checksum(slot)) return null;
    var fields: [3][]const u8 = undefined;
    var at: usize = header_size;
    for (&fields) |*field| {
        if (at >= slot.len or slot.len - at - 1 < slot[at]) return null;
        field.* = slot[at + 1 ..][0..slot[at]];
        at += 1 + field.len;
    }
    return .{
        .sequence = std.mem.readInt(u64, slot[8..16], .little),
        .record = .{ .machine = fields[0], .state = fields[1], .input = fields[2] },
    };
}

fn checksum(slot: *const Slot) u32 {
    return std.hash.Crc32.hash(slot[8..]);
}
