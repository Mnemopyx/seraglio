//! Encoding of rule expressions.
//!
//! Attribute layouts follow github.com/google/nftables (Apache-2.0),
//! Copyright 2018 Google LLC. See NOTICE.

const uapi = @import("uapi");
const Writer = @import("../Writer.zig");
const reader = @import("../reader.zig");
const types = @import("types.zig");

pub fn write(w: *Writer, expression: types.Expression) Writer.Error!void {
    const element = try w.beginNested(uapi.NFTA_LIST_ELEM);
    switch (expression) {
        .verdict => |verdict| {
            try w.attributeString(uapi.NFTA_EXPR_NAME, "immediate");
            const data = try w.beginNested(uapi.NFTA_EXPR_DATA);
            try w.attributeInt(uapi.NFTA_IMMEDIATE_DREG, u32, uapi.NFT_REG_VERDICT);
            const immediate = try w.beginNested(uapi.NFTA_IMMEDIATE_DATA);
            const value = try w.beginNested(uapi.NFTA_DATA_VERDICT);
            try w.attributeInt(uapi.NFTA_VERDICT_CODE, i32, @backingInt(verdict));
            try w.endNested(value);
            try w.endNested(immediate);
            try w.endNested(data);
        },
    }
    try w.endNested(element);
}

/// Null for an expression this module doesn't write.
pub fn read(element: reader.Attribute) reader.Error!?types.Expression {
    const name = try find(element, uapi.NFTA_EXPR_NAME) orelse return error.Malformed;
    if (!eql(try name.string(), "immediate")) return null;
    const data = try find(element, uapi.NFTA_EXPR_DATA) orelse return error.Malformed;
    const immediate = try find(data, uapi.NFTA_IMMEDIATE_DATA) orelse return error.Malformed;
    const verdict = try find(immediate, uapi.NFTA_DATA_VERDICT) orelse return null;
    const code = try find(verdict, uapi.NFTA_VERDICT_CODE) orelse return error.Malformed;
    return .{ .verdict = @fromBackingInt(try code.int(i32)) };
}

fn find(parent: reader.Attribute, kind: u16) reader.Error!?reader.Attribute {
    var children = parent.nested();
    while (try children.next()) |child| if (child.kind == kind) return child;
    return null;
}

fn eql(a: []const u8, b: []const u8) bool {
    return @import("std").mem.eql(u8, a, b);
}
