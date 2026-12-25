//! Actions as state machines.
//!
//! An action is a `Table`. `Engine` runs it, and supplies the journal, retries,
//! timeouts and recovery that every action needs.

pub const Table = @import("table.zig").Table;
pub const verify = @import("verify.zig").verify;
pub const Engine = @import("engine.zig").Engine;
pub const Outcome = @import("engine.zig").Outcome;
pub const FileJournal = @import("FileJournal.zig");
pub const record = @import("record.zig");

test {
    _ = @import("verify_test.zig");
    _ = @import("journal_test.zig");
}
