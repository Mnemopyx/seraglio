# seraglio

A Linux firewall and router configured by what networks are for and what they
may reach. Firewall rules, routes and queues are compiled from that intent.

**Status:** early, and not yet a router. These modules exist and aren't connected:

- `intent`: the vocabulary, a parser and a validator
- `netlink`: loads nftables rules in one atomic batch and reads them back, with
  accept and drop as the only actions so far
- `machine`: runs actions written as state machines, with a journal, retries,
  timeouts and recovery
- `apply`: the steps of committing a new configuration, but not yet the work
  that each step does

- [docs/design.md](docs/design.md): the model and the reasons behind it
- [examples/two-uplinks.zon](examples/two-uplinks.zon): two networks, two
  uplinks, and a planned mode for each outage

## Building

Needs Zig 0.17.

    zig build test     # run the tests on this machine
    zig build exhaust  # try far more combinations of crashes and failures
    zig build check    # compile for x86_64 and aarch64 Linux (musl)
    zig build lab      # test against the running kernel; needs `nft`

`lab` works in private network namespaces and never touches the machine's own
network. It needs root, or permission to create user namespaces.

## License

AGPL-3.0. See [LICENSE](LICENSE). [NOTICE](NOTICE) credits work this builds on.
