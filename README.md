# seraglio

A Linux firewall and router configured by what networks are for and what they
may reach. Firewall rules, routes and queues are compiled from that intent.

**Status:** early. Only the `intent` module exists: the vocabulary, a parser
and a validator. Nothing touches the kernel yet.

- [docs/design.md](docs/design.md): the model and the reasons behind it
- [examples/two-uplinks.zon](examples/two-uplinks.zon): two networks, two
  uplinks, and a planned mode for each outage

## Building

Needs Zig 0.17.

    zig build test     # run the tests on this machine
    zig build check    # compile for x86_64 and aarch64 Linux (musl)

## License

AGPL-3.0. See [LICENSE](LICENSE).
