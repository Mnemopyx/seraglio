//! The journal as a file. It never grows.

const std = @import("std");
const Io = std.Io;
const record = @import("record.zig");

const FileJournal = @This();

io: Io,
file: Io.File,
sequence: u64,
image: record.Image,

pub const OpenError = Io.File.OpenError || Io.File.ReadPositionalError;
pub const WriteError = Io.File.WritePositionalError || Io.File.SyncError || error{RecordTooLong};

pub fn open(io: Io, dir: Io.Dir, path: []const u8) OpenError!FileJournal {
    const file = try dir.createFile(io, path, .{ .read = true, .truncate = false });
    errdefer file.close(io);
    var journal: FileJournal = .{ .io = io, .file = file, .sequence = 0, .image = @splat(@splat(0)) };
    _ = try file.readPositionalAll(io, @ptrCast(&journal.image), 0);
    if (record.latest(&journal.image)) |found| journal.sequence = found.sequence;
    return journal;
}

pub fn close(journal: *FileJournal) void {
    journal.file.close(journal.io);
}

pub fn read(journal: *const FileJournal) ?record.Record {
    const found = record.latest(&journal.image) orelse return null;
    return found.record;
}

/// Returns once the record is on the disk. After an error, the previous record
/// still stands, and the next write goes to the same slot.
pub fn write(journal: *FileJournal, new: record.Record) WriteError!void {
    const sequence = journal.sequence + 1;
    const slot = record.slotFor(sequence);
    const bytes = try record.encode(sequence, new);
    try journal.file.writePositionalAll(journal.io, &bytes, @as(u64, slot) * record.slot_size);
    try journal.file.sync(journal.io);
    journal.image[slot] = bytes;
    journal.sequence = sequence;
}
