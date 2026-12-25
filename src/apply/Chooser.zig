//! Tries every combination of choices, by running a test again and again.
//!
//!     var chooser: Chooser = .{};
//!     while (true) { run(&chooser); if (!chooser.next()) break; }

const Chooser = @This();

const limit = 256;

taken: [limit]u8 = undefined,
options: [limit]u8 = undefined,
/// Choices fixed for this run, then how far it has got.
planned: usize = 0,
made: usize = 0,

pub fn pick(c: *Chooser, comptime Option: type) Option {
    const options = @import("std").enums.values(Option);
    if (c.made == c.planned) {
        c.taken[c.made] = 0;
        c.options[c.made] = options.len;
        c.planned += 1;
    }
    defer c.made += 1;
    return options[c.taken[c.made]];
}

/// Prepares the next combination. False once all have been tried.
pub fn next(c: *Chooser) bool {
    c.made = 0;
    while (c.planned > 0) : (c.planned -= 1) {
        const last = c.planned - 1;
        c.taken[last] += 1;
        if (c.taken[last] < c.options[last]) return true;
    }
    return false;
}
