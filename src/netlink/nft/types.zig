//! The parts of nftables the router uses, as the kernel sees them.

const uapi = @import("uapi");

pub const Family = enum(u8) {
    inet = uapi.NFPROTO_INET,
    ip = uapi.NFPROTO_IPV4,
    ip6 = uapi.NFPROTO_IPV6,
};

pub const Table = struct {
    family: Family = .inet,
    name: []const u8,
};

pub const Chain = struct {
    name: []const u8,
    hook: Hook,
    priority: i32 = 0,
    policy: Policy,

    pub const Hook = enum(u32) {
        input = uapi.NF_INET_LOCAL_IN,
        forward = uapi.NF_INET_FORWARD,
        output = uapi.NF_INET_LOCAL_OUT,
    };

    /// What happens to a packet that no rule decides.
    pub const Policy = enum(u32) {
        drop = uapi.NF_DROP,
        accept = uapi.NF_ACCEPT,
    };
};

pub const Expression = union(enum) {
    verdict: Verdict,
};

pub const Verdict = enum(i32) {
    drop = uapi.NF_DROP,
    accept = uapi.NF_ACCEPT,
    @"return" = uapi.NFT_RETURN,
    _,
};

pub const Rule = struct {
    chain: []const u8,
    /// The item in the intent that this rule comes from. Stored as the rule's
    /// comment, so `nft` shows it too.
    origin: []const u8,
    expressions: []const Expression,

    /// The longest comment `nft` accepts.
    pub const origin_max = 128;
};

/// The `res_id` and family that start every netfilter message.
pub fn header(family: u8, resource: u16) uapi.struct_nfgenmsg {
    return .{
        .nfgen_family = family,
        .version = uapi.NFNETLINK_V0,
        .res_id = @import("std").mem.nativeToBig(u16, resource),
    };
}

pub fn messageKind(message: c_int) u16 {
    return @intCast(uapi.NFNL_SUBSYS_NFTABLES << 8 | message);
}
