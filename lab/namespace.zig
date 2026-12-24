//! Private networks for tests, so they never touch the machine's own.

const std = @import("std");
const linux = std.os.linux;

/// Moves this thread to a new network namespace with nothing in it. Without
/// root, it first becomes root in a user namespace of its own.
pub fn enter() !void {
    if (unshare(linux.CLONE.NEWNET)) return;
    const user = linux.getuid();
    if (!unshare(linux.CLONE.NEWUSER | linux.CLONE.NEWNET)) return error.NeedsRoot;
    // Programs started from here keep their capabilities only if this user
    // is root inside the namespace.
    var buffer: [32]u8 = undefined;
    const map = try std.fmt.bufPrint(&buffer, "0 {d} 1", .{user});
    const file = try std.Io.Dir.openFileAbsolute(std.testing.io, "/proc/self/uid_map", .{ .mode = .write_only });
    defer file.close(std.testing.io);
    try file.writeStreamingAll(std.testing.io, map);
}

fn unshare(flags: usize) bool {
    return linux.errno(linux.unshare(flags)) == .SUCCESS;
}
