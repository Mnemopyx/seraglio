//! Changes the network. So far, only the steps of a commit; not yet the work
//! that each step does.

pub const commit = @import("commit.zig");
pub const Commit = commit.Commit;

test {
    _ = @import("commit_test.zig");
}
