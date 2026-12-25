# Design

The router is configured by stating what networks are for and what they may
reach. Users never edit rules, routes or queues directly.

Zone-based firewalls work the other way round: an interface is assigned a zone,
and the zone dictates its access. Here a network's classification, such as its
color, is computed from the connectivity it has been granted.

## Scope

Seraglio is for homes and small offices: one router, a few networks, one or two
providers, phones, and nobody whose job is the network. Services that can't
tolerate a short interruption belong elsewhere, usually in the cloud.

Success is that nobody has to think about it. It survives power cuts, provider
outages and mistakes without help, and it says plainly what is wrong. A reboot
of under a minute at a quiet time is acceptable. A reboot during a call isn't.

## Constraints

- Core services have low overhead, no garbage collector and no large runtime.
  Services that users add may be written in anything.
- Core code uses the kernel's own interfaces (netlink, sysfs, namespaces)
  rather than wrapper libraries. What those libraries would provide is written
  here, from the kernel's published interfaces.
- The first hardware target is the HUNSN RJ09: a fanless x86_64 PC (Celeron
  J6413) with six Intel I226-V ports and a serial console. The second is
  the Banana Pi BPI-R4: a MediaTek MT7988A with four Arm cores, four gigabit ports
  on a built-in switch, and two SFP+ ports. A capability profile describes the
  differences, so the same intent works on both.
- User code never handles forwarded packets. It compiles policy, installs it
  and watches, and it sleeps when nothing changes.

libnftables is ruled out separately: it is GPL-2 only, which cannot be linked
with AGPL-3.0 code. Running the `nft` program in tests is unaffected.

## Vocabulary

| Term | Meaning |
| --- | --- |
| Network | Devices treated alike. Ports and VLANs are only ways onto it. |
| Device | Something known on a network: its MAC, address and kind |
| Service | A named destination, with its addresses, protocols and ports |
| Uplink | A connection to a provider, with its measured speed |
| Grant | Permission for a network to reach a target. Without one, traffic is refused. |
| Path | The uplink a grant usually uses |
| Priority | Who goes first on a shared uplink: realtime, normal or background |
| Invariant | Something that must stay true in every mode |
| Mode | What changes while given uplinks are down |

A grant's target is a network, a service, the Internet, or the router's own DNS,
time and management. DHCP isn't on that list: every network has it.

A device is known, not trusted. Policy applies to networks. A grant can be
narrowed to one device with `only`, which takes access from the others and gives
that device nothing extra. Networks say whether unknown devices are allowed,
announced or refused.

A missing grant and an invariant differ. Adding the grant is an ordinary change.
Contradicting the invariant is an error.

## Modes

Failover goes to a planned degraded mode. There is no load balancing.

- A mode may reroute, limit or stop existing grants. It cannot add one.
- Every grant whose uplink is down must say whether it reroutes or stops.
- Every uplink in use needs a mode for its own outage. An outage of several
  uplinks may have a mode too.
- Every mode is compiled when the intent is edited, so an outage only switches
  between checked plans.
- Failover is quick. Return waits until the uplink has been stable for a while.

## DHCP

Devices on a network must be able to get leases and reach each other when
uplinks, routing or the router itself have failed.

- Only our server answers DHCP. Access points and other equipment never do,
  unless they run ours.
- Every network that needs to keep communicating locally has a backup server
  that doesn't depend on the router.
- The server is a separate program. It needs its own network and its saved
  configuration, and nothing else: not policy, uplinks, DNS or the web interface.
- The primary and backup share reservations and hold separate halves of the
  pool. They never need to talk to each other. The backup answers after a delay.
- Reservations come from the intent. Other addresses come from a hash of the
  MAC, probed before use, so losing the lease records changes little.
- Leases are long: days, not hours. A wrong clock must not expire them.
- Asked to confirm an address that fits the network but isn't on record, the
  server stays silent. The other server may know it.
- A server that isn't ours is reported when it is noticed.

A MAC address is a label, not proof of identity. Recognizing a device never
gives it access.

## Ports

A port that has link is not known to work. I226-V ports in particular have been
reported to stop sending while the link stays up, or to vanish from the bus.
`watch` therefore judges an uplink by traffic that comes back, and reports a port
that disappears as a hardware fault, not as a provider outage.

Each hardware profile holds the settings its ports need, such as turning off PCIe
power saving.

Forwarding offload stays off. Offloaded packets skip the queues that protect
voice, and both targets should be fast enough without it.

## One service

Seraglio is one thing to install, start, configure, upgrade and ask about. It
runs as several processes for isolation and uptime, and that is its own
business. It never installs a systemd unit per part, and it doesn't need systemd.

- One binary starts itself again in a different role for each part, so parts
  can't be at different versions.
- A small supervisor starts the parts and restarts any that stop. It reads
  nothing from the network and makes no policy decisions.
- Parts start in any order and cope with the others being absent. The one
  exception is the firewall, which is closed before anything else starts.
- DHCP keeps running through a restart, crash or upgrade of any other part,
  including the supervisor.
- Each part has only the privileges it needs. Only the part that installs
  plans may change the network.
- Status, logs and errors name what the user cares about, such as "DHCP on
  phones", and not a process.

### Restarting

Any part can be stopped at any moment, without warning, and started again.
There is no orderly shutdown to rely on. A part starts by reading the committed
configuration and asking the kernel what is true.

| State | After a restart |
| --- | --- |
| Committed configuration | Kept |
| Leases and call history | Kept |
| Observations | Measured again |
| Uncommitted edits in the web interface | May be lost; nothing else may |

### Configuration is transactional

- Each committed configuration is a numbered generation that never changes.
  Committing one replaces a single pointer, so a power cut leaves the old
  generation or the new one, and never a mixture.
- An edit names the generation it started from. If another was committed
  meanwhile, the edit is refused.
- Every part checks a new generation before any part uses it.
- A new generation runs on trial until it is confirmed. If the trial expires,
  or anything restarts during it, the last confirmed generation returns.
- Each part reports the generation it is running.

### Sleeping

The supervisor holds the listening sockets, so a part with nothing to do can
exit and be started again by the next connection. The supervisor sees that
something is waiting without reading it. A part that keeps failing to start is
retried with growing delays.

Whatever is needed during a failure stays awake: `apply`, `watch` and `dhcp`.

## Actions are state machines

Anything seraglio does over time is a table of states, events and transitions,
run by one engine. A transition is a pure function from a state and an event to
the next state and a list of effects. Only the engine carries out effects, and
it provides the journal, timeouts, retries, cancelling, resuming and status.

Each effect says what it can promise if a later step fails:

- **Atomic:** it is never half done.
- **Reversible:** it is undone, in reverse order.
- **Final:** it can't be undone, so it comes after everything that could fail.

A table that breaks these rules, never ends, or leaves an event unhandled doesn't
compile. Every effect is safe to repeat. Actions that finish, such as a commit, are
journaled. Watchers that run forever, such as uplink health, look again after a
restart. Machines affect each other only through events, and only `apply` changes
the network. Compiling an intent into a plan is a plain function.

## Uptime

The kernel routes and filters on its own. Nothing in the packet path may depend
on a seraglio process being alive, and nothing in seraglio should force a reboot.
Kernel updates are the reason to reboot. They wait for a quiet time with no calls
in progress, unless the flaw can be reached from the Internet.

- Upgrading or restarting seraglio leaves rules, routes, queues, tracked
  connections and addresses in place. Starting up compares them with the
  committed generation and changes only what differs.
- Listening sockets outlive the parts that use them, so requests that arrive
  during a restart wait in the kernel.
- An upgrade is an action like any other. It waits for running actions to
  finish, runs on trial, and returns to the old version if it isn't confirmed.
  Saved state is not rewritten in a new format until then.
- An upgrade never changes the rules by itself. If the new version would compile
  the same intent differently, that is a separate commit with its own preview.
- Scheduled events are saved with the time they are due. After a restart an
  overdue event runs once, or is skipped if it says that late is useless.
- Memory, files and logs are bounded, so a year is no different from a day.
- The kernel is a long-term release with only the modules a router needs, and
  without unprivileged user namespaces, so fewer flaws matter.

Replacing the kernel with no gap, by live patching, a hypervisor or a pair of
routers sharing connections, is out of scope.

## Modules

| Module | Job | Uses the kernel |
| --- | --- | --- |
| `intent` | Vocabulary, parsing, validation | no |
| `policy` | Resolves grants, modes and invariants | no |
| `plan` | Turns policy and a hardware profile into rules, routes and queues | no |
| `netlink` | Talks to the kernel | yes |
| `machine` | Runs actions written as state machines | no |
| `apply` | Installs, reads back, rolls back | yes |
| `watch` | Follows link and health events, picks the mode | yes |
| `lab` | A test network built from namespaces | tests only |

`intent` and `machine` exist, and so do the firewall half of `netlink` and the
state machine for a commit.

Rules carry the name of the grant or invariant they come from, in the comment
field that `nft` displays. Asking why a rule exists needs only the kernel.

A batch can name the ruleset generation it was planned against. If anything has
changed the ruleset since, the kernel refuses the batch and nothing happens.

An nftables ruleset is replaced atomically, but routes are not part of that
transaction. `apply` therefore tightens the firewall, changes routes, and then
opens what is newly allowed.

## Open questions

- What happens in an outage of several uplinks that has no mode of its own.
- IPv6 on local networks. Subnets are IPv4 only so far.
- IPv6 failover: renumbering hosts, or translating prefixes.
- Pausing background traffic in a degraded mode.
