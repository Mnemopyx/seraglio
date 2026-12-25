//! The vocabulary, as data. Nothing here knows about Linux.
//!
//! Whether traffic is allowed (`Grant.to`), which way it goes (`Grant.via`)
//! and who goes first (`Grant.priority`) are separate statements.

/// Identifies an item within its section. Never an interface name.
pub const Name = []const u8;

pub const Intent = struct {
    networks: []const Network,
    devices: []const Device = &.{},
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
    /// IPv4, such as "10.0.10.0/24". The router takes the first address.
    subnet: []const u8,
    /// What happens when a device that isn't in `Intent.devices` appears.
    newcomers: Newcomers = .announce,
    /// The device that runs our DHCP server when the router can't.
    dhcp_backup: ?Name = null,
};

pub const Newcomers = enum {
    /// Gets a lease, without comment.
    allow,
    /// Gets a lease, and is reported.
    announce,
    /// Gets no lease, and nothing through the router. Devices on the same
    /// switch can still reach it.
    refuse,
};

/// Something known on a network. Being known never adds access: a MAC address
/// is a label that anyone can copy.
pub const Device = struct {
    name: Name,
    network: Name,
    /// Such as "00:00:5e:00:53:01". Optional only with a fixed address.
    mac: ?[]const u8 = null,
    address: Address = .dynamic,
    /// Names what kind of device this is, for the part that manages it.
    profile: ?Name = null,

    pub const Address = union(enum) {
        /// Whatever DHCP picks.
        dynamic,
        /// Always this one, given by DHCP.
        reserved: []const u8,
        /// Set on the device itself. DHCP keeps clear of it.
        fixed: []const u8,
    };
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
    /// The router's own services. DHCP isn't listed, because every network
    /// has it whatever the policy says.
    router: []const RouterService,

    /// Whether traffic to this target leaves through an uplink.
    pub fn isOutside(target: Target) bool {
        return switch (target) {
            .service, .internet => true,
            .network, .router => false,
        };
    }
};

pub const RouterService = enum { dns, time, management };

pub const Priority = enum { background, normal, realtime };

/// Permission for a network to reach a target. Without one, traffic is refused.
pub const Grant = struct {
    name: Name,
    from: Name,
    /// Narrows the grant to one device on that network.
    only: ?Name = null,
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
