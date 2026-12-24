//! Talks to the kernel over netlink. Nothing here allocates: the caller owns
//! every buffer, and what is read borrows from it.

pub const Socket = @import("Socket.zig");
pub const Writer = @import("Writer.zig");
pub const reader = @import("reader.zig");

/// Firewall rules.
pub const nft = struct {
    pub const Batch = @import("nft/Batch.zig");
    pub const query = @import("nft/query.zig");

    const types = @import("nft/types.zig");
    pub const Family = types.Family;
    pub const Table = types.Table;
    pub const Chain = types.Chain;
    pub const Rule = types.Rule;
    pub const Expression = types.Expression;
    pub const Verdict = types.Verdict;
};

test {
    _ = @import("test.zig");
}
