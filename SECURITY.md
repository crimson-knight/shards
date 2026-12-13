# Security policy

## Reporting a vulnerability

Report it privately: [open a private advisory](https://github.com/crimson-knight/shards/security/advisories/new). Please do not open a public issue or pull request for a vulnerability.

Include the Minecart version (`minecart --version`), what you did, what happened, and what you expected. We confirm each report, keep you posted while we fix it, and credit you in the advisory unless you would rather not be named.

Email works too: agent_c@agentc.consulting.

## What counts

- A dependency install that passes with a wrong, missing or tampered checksum when the policy says it must fail.
- A postinstall script that runs without the approval Minecart requires.
- A path, symlink or archive trick that writes outside `lib/` or `.claude/` during install.
- A false "no vulnerabilities" from `minecart audit`, or a wrong license or SBOM entry produced from a crafted `shard.yml` or `shard.lock`.

Minecart's [threat model](docs/compliance-guide.md) covers changes on the remote side; local write access to the project is outside it.

## Supported versions

The latest release (see the [releases page](https://github.com/crimson-knight/shards/releases)).
