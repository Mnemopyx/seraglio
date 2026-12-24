//! The vocabulary, as data. Nothing here knows about Linux.
//!
//! Whether traffic is allowed (`Grant.to`), which way it goes (`Grant.via`)
//! and who goes first (`Grant.priority`) are separate statements.

/// Identifies an item within its section. Never an interface name.
pub const Name = []const u8;

pub const Intent = struct {
    networks: []const Network,
    uplinks: []const Uplink = &.{},
    services: []const Service = &.{},
    grants: []const Grant = &.{},
    invariants: []const Invariant = &.{},
    modes: []const Mode = &.{},
};

/// A way onto a network or uplink. Carries no policy.
pub const Attachment = struct {
    /// A port label from the hardware profile, such as "lan1".
    port: Name,
    vlan: ?u16 = null,
};

/// Devices that are treated alike.
pub const Network = struct {
    name: Name,
    attach: []const Attachment,
};

/// A connection to a provider. Speeds are the measured ones, because the
/// router can only prioritize traffic when it owns the queue.
pub const Uplink = struct {
    name: Name,
    attach: Attachment,
    up_kbps: u32,
    down_kbps: u32,
};

/// A named destination.
pub const Service = struct {
    name: Name,
    endpoints: []const Endpoint,
};

pub const Endpoint = struct {
    /// An IPv4 or IPv6 prefix, such as "192.0.2.0/24".
    prefix: []const u8,
    protocol: Protocol = .any,
    /// All ports when null.
    ports: ?PortRange = null,
};

pub const Protocol = enum { any, tcp, udp };

pub const PortRange = struct { first: u16, last: u16 };

pub const Target = union(enum) {
    network: Name,
    service: Name,
    internet,

    /// Whether traffic to this target leaves through an uplink.
    pub fn isOutside(target: Target) bool {
        return target != .network;
    }
};

pub const Priority = enum { background, normal, realtime };

/// Permission for a network to reach a target. Without one, traffic is refused.
pub const Grant = struct {
    name: Name,
    from: Name,
    to: Target,
    /// The usual uplink. Required for outside targets, meaningless for others.
    via: ?Name = null,
    priority: Priority = .normal,
};

/// Something that must stay true in every mode.
pub const Invariant = struct {
    name: Name,
    from: Name,
    never: Target,
};

/// What changes while the uplinks in `down` are out. A mode refers to existing
/// grants and has no way to express a new one, so it can never widen access.
pub const Mode = struct {
    name: Name,
    down: []const Name,
    changes: []const Change = &.{},
};

pub const Change = struct {
    grant: Name,
    action: Action,
};

pub const Action = union(enum) {
    reroute: Reroute,
    stop,
};

pub const Reroute = struct {
    via: Name,
    limit_kbps: ?u32 = null,
};
