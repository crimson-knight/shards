<a href="#install">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/brand/hero-dark.svg">
  <img src="docs/brand/hero-light.svg" width="100%" alt="Minecart: shards, with every dependency checked. A gold mine cart carrying gems rolls in on rails, and a sha256-v2 checksum tag appears below it. Install with brew install amberframework/amber_cli/minecart.">
</picture>
</a>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/brand/badges-dark.svg">
    <img src="docs/brand/badges-light.svg" width="860" alt="Drop-in for shards · sha256-v2 lock checksums · SPDX and CycloneDX SBOMs · macOS and Linux bottles · Apache-2.0">
  </picture>
</p>

<p align="center">
  <b>Minecart is the Crystal dependency manager that checks what it installs.</b><br>
  A drop-in compatible fork of <a href="https://github.com/crystal-lang/shards"><code>shards</code></a>, formerly distributed as <code>shards-alpha</code>.
</p>

<br>

## Install

The Apple Silicon archive on the [releases page](https://github.com/crimson-knight/shards/releases) supports macOS 15.0 and newer. Verify its SHA-256 against the release's `SHA256SUMS` before installing. The Homebrew bottle has a separate system requirement.

```sh
brew install amberframework/amber_cli/minecart
minecart --version
```

See the [current version](VERSION) and [release notes](CHANGELOG.md). Homebrew pours a prebuilt bottle on Apple Silicon with macOS 26 or later, Linux arm64 and Linux x86_64, and the formula pins each by SHA-256. Older macOS releases on Apple Silicon require a source build. Intel Macs are not supported. If Homebrew 7 asks you to trust the tap first, run `brew trust --tap amberframework/amber_cli`; the [tap's README](https://github.com/amberframework/homebrew-amber_cli#readme) has the audited, commit-pinned install sequence. The formula depends on [crystal-alpha](https://github.com/crimson-knight/crystal), which Homebrew installs with it.

The old `shards-alpha` command still runs the same program and prints a one-line deprecation notice; set `MINECART_NO_DEPRECATION=1` to silence it. Stock `shards` reads what Minecart writes (`shard.yml`, `shard.lock`, `lib/`), and Minecart reads stock manifests and locks. If a fetched dependency lacks a checksum, follow the [lock migration steps](#integrity-verification) before running its scripts.

For a source installation, follow [Developers](#developers). Set `export CRYSTAL=crystal-alpha` before building and in every shell that runs the source-installed binary.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/brand/minecart-terminal-dark.svg">
  <img src="docs/brand/minecart-terminal-light.svg" width="100%" alt="A terminal: minecart install fetches beryl 0.2.12 from GitHub and records its sha256-v2 checksum in shard.lock with a trust-on-first-use warning; minecart install --frozen then reuses the locked version; minecart sbom writes demo.spdx.json. One warning line is shortened.">
</picture>

### Shared stores

Minecart keeps a single Git mirror cache per user. On macOS, a project
under `/Volumes/NAME` uses `/Volumes/NAME/shards-cache/minecart-trees`
when the account can create or use that private cache. APFS can then give
each installation writable files that share the verified source blocks.
The system volume and other platforms use the normal user cache.

On POSIX a default writer records the location in
`~/.config/agentc/stores.json`. To share the report with another launcher
under the same account, set `AGENTC_STORES_FILE` to a canonical absolute
filename. Read `minecart_trees` by physical volume path (the system volume
uses `/`), `minecart_mirrors` for Git and `minecart_reason` for the placement
rule. Moving a project adds the new volume's selection and preserves the
last reported location on the old volume.

Each install chooses its own location afresh. An explicit `SHARDS_CACHE_PATH`
selects both stores for that run and leaves the report intact. The commands
`minecart cache` and `minecart cache status` inspect existing trees without
creating a cache or writing the report. With no selected directory they show
zero trees and the configured limits. The clear command uses the writable
store.

Writers hold an exclusive lock on the sibling `.lock` file and replace the
JSON atomically. Keep the directory, report and lock owned by the account
and writable only by that account. Minecart preserves other tools' fields.
The report must be a UTF-8 JSON object of at most 1,048,576 bytes, including
the final newline on output. Missing fields take defaults. Explicit nulls
in Minecart fields, unusable paths and damaged reports leave the previous
file intact and the installation can continue.

## Use it

Crystal applications and libraries have a `shard.yml` at their root:

```yaml
name: amberverse_app
version: 0.1.0

dependencies:
  amber_support:
    path: vendors/amber_support

development_dependencies:
  spec_helper:
    path: tools/spec_helper

license: MIT
```

`minecart init` writes an example, `minecart install` installs and locks, and `minecart --help` lists every command. Commit `shard.yml` and `shard.lock` to reuse the resolved versions. For `sha256-v2:` checksums, keep [separate Windows and Unix locks](docs/compliance-guide.md#2-integrity-verification). File modes and line endings can change the checksum across platforms. Libraries installed from Git are expected to have version tags in a [semver](https://semver.org/)-like format, prefixed with `v` (`v1.2.3`, `v2.0.0-rc1`, `v2017.04.1`). The [`shard.yml` format](docs/shard.yml.adoc) is documented.

### Locked Git installs

`minecart install --frozen`, and a plain `minecart install` whose `shard.lock`
satisfies `shard.yml`, fetch a missing full 40-digit Git commit or
release tag at depth one. For example, `version: 1.2.0` selects only
`refs/tags/v1.2.0`. A cached commit needs no network request. Online, Minecart
checks the locked tag against the remote and fetches it again only if it moved.
An unchanged tag transfers no pack data. `--local` uses the cached tag or commit
offline. Each install still checks the locked checksum, including after a tag
moves. If the host refuses a request, Minecart warns once and tries a full mirror.
If the clone fails, the previous shallow cache remains available for
`minecart install --frozen --local` with its original lock.

Existing full mirrors work without migration. Both the configured origin
(`git config --get remote.origin.url`) and the effective URL
(`git ls-remote --get-url origin`) must name the locked host and path.
SSH and credential rewrites for that repository work. A local file URL cannot
replace a network origin. Abbreviated commit IDs still use full mirrors. After a
frozen install, a shared resolver rechecks the repository before reusing an
earlier pin.

The lock satisfies `shard.yml` when every dependency (development ones too,
unless `--without-development`), with any override in its place, has a lock
entry from the same source whose version meets the requirement. Otherwise a
plain install chooses the versions again. So does one whose lock turns out to
hold transitive versions that no longer fit together; it says so in one line,
and `--frozen` refuses that lock as before. A cache that is already a complete
mirror gets a missing locked revision with its history, so it stays complete for
the next `minecart update`.

### Installs without a lock

`minecart install` without a lock, `update` and `lock` list the tags and branches
of each Git server, choose the versions, and fetch only the chosen commit of each
library. A full 40-digit `commit:` needs no listing. When several releases match,
Minecart first fetches their `shard.yml` files together (Git 2.29 or newer; older
versions of Git use a full mirror). GitHub sends those files alone. A server without
support for Git's object filter (`uploadpack.allowFilter`) sends all files of the
matching releases, one commit each; they go to a temporary folder and the result is
the same.
Each library is named when its download starts:

```
I: Fetching https://github.com/amberframework/beryl.git
I: Fetching beryl tag v0.2.10
```

If Git cannot fetch the single commit or the `shard.yml` files, for whatever reason,
Minecart warns once for that library and takes a full mirror. The versions, their
files and their checksums come from one listing. When a server moves a tag meanwhile
and the listed commit is gone, `install`, `update` and `lock` choose the versions
again, once for each library.

One install at a time changes the cache of a library. Another one says that it is
waiting, looks at the cache again when it gets the lock, and fetches only what is
still missing. If the lock is not free after 599.5 seconds, the install goes on when
the tag, branch or commit it needs is in the cache by then, and otherwise stops with
an error that names the lock. The lock is the file `<library>.git.lock` beside the
cache. It is free again as soon as that download is done, and the system frees it
when an install is stopped. On a file system without locks, set `SHARDS_CACHE_PATH`
to a folder on a local disk.

`minecart outdated` lists the servers the same way. When several releases match, it
compares them by their `shard.yml` files alone. It fetches the files of a release
only when that is the single match, and those of the default branch, or of the
branch that `shard.yml` names, to report its version.

A cache that is already a complete mirror is updated in place. `--local` chooses from the
versions the cache holds, which after such an install are the chosen ones.

## What it adds to shards

| Area | Commands | What it does |
|---|---|---|
| Integrity | `install`, `lock --update-checksums` | Newly fetched dependencies get a `sha256-v2:` checksum in `shard.lock`. Path policy applies to local sources. Frozen installs also verify recorded path checksums. Legacy checksums remain valid until upgraded. Verification precedes postinstall scripts. |
| Supply chain | `audit`, `licenses`, `policy`, `diff` | Scans locked dependencies against [OSV](https://osv.dev/), lists and checks licenses, enforces a `.minecart-policy.yml`, compares lockfile states. |
| Reports | `sbom`, `compliance-report` | SPDX 2.3 or CycloneDX 1.6 JSON; one HTML, Markdown or JSON report for auditors. |
| AI context | `ai-docs`, `mcp`, `assistant` | Installs the `CLAUDE.md`, skills and MCP servers that dependencies ship, with update safety; sets up Claude Code skills and agents for a project. |
| Scripts | `run-script` | Minecart tracks the postinstall command string. If it differs from a command recorded as run for that shard in this installation, Minecart warns and skips it on that pass. |
| Cache | `cache` | Shows the size of the source trees kept in the cache; `cache clear` removes those not in use. Installs remove trees unused for 30 days, and the least recently used ones above 5 GB ([settings](docs/shards.adoc#environment-variables)). |
| Docs | `docs` | Generates themed Crystal API documentation. |

```mermaid
flowchart LR
    yml["shard.yml"] --> resolve["Resolve versions"]
    resolve --> policy["Check policy and required lock checksums"]
    policy --> fetch["Fetch or reuse sources"]
    fetch -->|Fetched dependency| verify{"Checksum status?"}
    fetch -->|Permitted local path| frozen{"Frozen install with a<br/>recorded path checksum?"}
    frozen -- yes --> localcheck{"Local checksum matches?"}
    localcheck -- no --> stop
    localcheck -- yes --> scripts
    frozen -- no --> scripts
    verify -- mismatch --> stop(["Stop with a checksum error"])
    verify -- new --> record["Warn and compute first checksum"]
    record --> scripts
    verify -- match --> scripts["Check postinstall policy and command history"]
    scripts --> docs["Install AI docs and MCP configuration"]
    classDef step fill:#FBF8F2,stroke:#8A6A1F,color:#23293A
    classDef gold fill:#DAB56E,stroke:#8A6A1F,color:#23293A
    classDef halt fill:#F6D5C8,stroke:#9A4F1B,color:#23293A
    class resolve,fetch,policy,record,scripts,docs step
    class yml,verify gold
    class stop halt
```

> [!NOTE]
> The product and the command are both **Minecart** (`minecart`). The manifest's shard name stays `shards-alpha` so existing package references keep their identity. Docs publishing: [docs/crystal-docs-gap-analysis.md](docs/crystal-docs-gap-analysis.md).

## Compatibility promise

This repository has two branches: `master` mirrors upstream `crystal-lang/shards`, and `alpha` carries the additive tooling distributed as `minecart`. Before syncing upstream or preparing a release, compare the resolved dependency graphs and test a generated app. Use a disposable worktree for `CRYSTAL=crystal-alpha CRYSTAL_BIN=crystal-alpha make compatibility`. Its `make clean` step removes both tracked manpages from the working tree. Keep your development checkout separate. The [compatibility check](scripts/validate_amber_cli_compatibility.sh) reads `CRYSTAL_BIN` separately from the Makefile’s `CRYSTAL` setting.

## Minecart Features

Minecart currently ships as the `minecart` binary and extends the standard
Crystal dependency manager with features
for AI-assisted development. It distributes AI documentation and MCP server
configurations alongside library code, so consuming projects get everything
they need from `minecart install`.

### AI Documentation Distribution

Shard authors can ship AI context files (`CLAUDE.md`, skills, agents,
commands) that are automatically installed into the consumer's `.claude/`
directory with shard-namespaced paths.

```sh
minecart install          # AI docs are installed alongside dependencies
minecart ai-docs          # Check status of installed AI documentation
```

Auto-detected locations in each dependency:

| Shard path | Installed as |
|---|---|
| `.claude/skills/<name>/` | `.claude/skills/<shard>--<name>/` |
| `.claude/agents/<name>.md` | `.claude/agents/<shard>--<name>.md` |
| `.claude/commands/<name>.md` | `.claude/commands/<shard>:<name>.md` |
| `CLAUDE.md` | `.claude/skills/<shard>--docs/SKILL.md` |
| `AGENTS.md` | `.claude/skills/<shard>--docs/reference/AGENTS.md` |
| `.mcp.json` | Merged into `.mcp-shards.json` |

#### Version tracking and update safety

Every installed AI doc file is tracked in `.claude/.ai-docs-info.yml` with:

- The **dependency version** from `shard.lock` (e.g., `kemal: 1.3.0`)
- A **dual-checksum** per file: the upstream checksum (as shipped by the shard) and the installed checksum (as it exists on disk)

When you run `minecart update` and a dependency version changes:

- **Unmodified files** (checksums match) are silently updated to the new version
- **Locally modified files** (checksums differ) are preserved — the new upstream version is saved as `<file>.upstream` so you can merge manually

This means you can safely customize AI docs from your dependencies without
losing changes on update. Use `minecart ai-docs diff <shard>` to compare
your modifications against upstream, or `minecart ai-docs reset <shard>` to
discard changes and restore the original.

#### Git status

When the project folder is the root of a Git work tree, Minecart writes each
installed AI-docs entry and `.claude/.ai-docs-info.yml` once to the
repository's `info/exclude` (`.git/info/exclude`, or the shared one in the main
clone for a linked worktree), so a fresh install leaves `git status`
clean. That file is local to your clone, and Git applies it only to untracked
files, so AI docs you commit stay tracked.

### MCP Server Distribution & Lifecycle

Shards that ship `.mcp.json` files have their MCP server configurations
merged into a project-level `.mcp-shards.json` during install. Server
names are namespaced as `<shard>/<server>` and paths are rewritten
automatically.

```sh
minecart mcp              # Show server status
minecart mcp start        # Start all MCP servers
minecart mcp stop         # Stop all MCP servers
minecart mcp restart      # Restart servers
minecart mcp logs <name>  # Tail server logs
```

To send a managed stdio server a request after startup, append one newline-terminated
JSON-RPC message to its input endpoint in the MCP runtime directory. That directory
is `.minecart/mcp/`, or the legacy `.shards/mcp/` in a project that has a `.shards/`
directory and no `.minecart/` directory (`.minecart/` wins when both exist).
For `tools/compliance`, use `.minecart/mcp/tools--compliance.stdin` and read the
response from `.minecart/mcp/tools--compliance.log` (or the same names under
`.shards/mcp/` in a legacy project). Unix uses a FIFO. Windows uses a file
that a Minecart process forwards to the server. On Windows the file holds
request text until stop or restart. Keep the runtime directory private.
The server log survives a stop. Restart creates a fresh input and log.

### Postinstall Script Tracking

Minecart hashes the `scripts.postinstall` command string in `shard.yml`.
For example, editing `build.sh` while keeping the command `sh build.sh`
leaves that hash unchanged. Dependency source checksums are a separate check.

A permitted command can run automatically on first install. If this
installation records a previous run for the shard, Minecart skips an
unchanged command. If the command changed, Minecart warns, marks it
pending and skips it on that pass. Review the command before running it:

```sh
minecart run-script              # Run all pending postinstall scripts
minecart run-script <shard>      # Run for a specific shard
```

### SBOM Generation

Generate a Software Bill of Materials for your project's dependency tree:

```sh
minecart sbom                      # SPDX 2.3 JSON (default)
minecart sbom --format=cyclonedx   # CycloneDX 1.6 JSON
```

### Documentation Generation

Generate Crystal API documentation with optional theming:

```sh
minecart docs
```

### For Shard Authors

To distribute AI docs and MCP servers with your shard, add any of:

- `CLAUDE.md` — General AI context for your library
- `.claude/skills/<name>/SKILL.md` — Specific AI workflows
- `.mcp.json` — MCP server configurations
- `ai_docs` section in `shard.yml` — Fine-grained include/exclude control

See [`examples/`](examples/) for a complete walkthrough with a working
demo project.

### Claude Code Assistant Setup

Set up Claude Code with compliance skills, agents, and settings for your
project in one command:

```sh
minecart assistant init       # Install skills, agents, settings, and MCP config
```

This creates:

| What | Files |
|------|-------|
| **Skills** (6) | `/audit`, `/licenses`, `/policy-check`, `/diff-deps`, `/compliance-report`, `/sbom` |
| **Agents** (2) | `compliance-checker`, `security-reviewer` |
| **Settings** | `.claude/settings.json` (pre-approved compliance commands) |
| **Context** | `.claude/CLAUDE.md` (project overview for Claude) |
| **MCP server** | `.mcp.json` entry for the compliance MCP server |

A tracking file (`.claude/.assistant-config.yml`) records the installed
version, enabled components, and per-file checksums so upgrades can
detect and preserve your local modifications.

#### Managing the assistant config

```sh
minecart assistant status     # Show version, components, modified files
minecart assistant update     # Upgrade to latest (preserves local edits)
minecart assistant update --dry-run  # Preview what would change
minecart assistant remove     # Remove all tracked files
```

#### Selective installation

Skip components you don't need:

```sh
minecart assistant init --no-agents    # Skip agent definitions
minecart assistant init --no-mcp       # Skip .mcp.json configuration
minecart assistant init --no-skills    # Skip skill files
minecart assistant init --no-settings  # Skip settings.json and CLAUDE.md
```

#### Automatic setup via shard.yml

Projects can opt in to automatic assistant configuration during
`minecart install` by adding an `ai_assistant` section to `shard.yml`:

```yaml
ai_assistant:
  auto_install: true
```

When enabled, `minecart install` will:
- Run `assistant init` if no assistant config exists
- Run `assistant update` if the installed version is older than the binary

Skip auto-configuration with `--skip-ai-assistant`.

#### Upgrading from `mcp-server init`

If you previously used `minecart mcp-server init` to set up skills
and agents, running `assistant init` will detect the existing files,
adopt them into the tracking system, and create any missing files. Your
local modifications are preserved.

## Supply Chain Compliance

Minecart includes a suite of supply chain security tools, currently distributed
through `minecart`, designed for
SOC2 and ISO 27001 compliance. These commands can be used individually or
combined into a unified compliance report.

For detailed usage, examples, and CI/CD integration patterns, see the
[Compliance Guide](docs/compliance-guide.md).

### Vulnerability Audit

Scan locked dependencies against the [OSV](https://osv.dev/) vulnerability
database:

```sh
minecart audit                        # Colored terminal output
minecart audit --format=json          # Machine-readable JSON
minecart audit --format=sarif         # SARIF 2.1.0 for GitHub Code Scanning
minecart audit --severity=high        # Only show high/critical
minecart audit --fail-above=critical  # Exit 1 only for critical vulns
minecart audit --ignore=GHSA-xxxx     # Suppress specific advisories
minecart audit --offline              # Use cached data only
```

Suppressions can be managed in `.minecart-audit-ignore`. The legacy
`.shards-audit-ignore` name remains supported:

```yaml
- id: GHSA-xxxx-yyyy-zzzz
  reason: "Not applicable: we don't use the affected code path"
  expires: 2026-06-01
```

### Integrity Verification

Each newly fetched dependency gets a `sha256-v2:<hash>` checksum in `shard.lock`: a
SHA-256 over each file's path, bytes and mode, with symlinks recorded by their
link text. Minecart verifies fetched sources before running postinstall scripts. Local paths follow the path policy. Ordinary installs skip local checksum comparison. A frozen install checks a recorded path checksum and stops on a mismatch. A local path without a recorded checksum can still be installed in frozen mode. Stock
`shards` safely ignores this additive checksum field.

- A missing checksum on a locked, fetched dependency stops `minecart install`.
  To migrate a stock lock, first pin the version you intend to keep.
  In a separate, clean checkout, run
  `minecart update --skip-postinstall --skip-executables <name>`, replacing
  `<name>` with the dependency name. This holds back both scripts and
  executables that depend on them. An update resolves and installs dependencies and
  can change versions. By default it can also run postinstall scripts.
  Compare the new lock and sources with
  the releases you trust. Review the scripts before allowing them to run.
  Commit the verified manifest and lock, then run `minecart install --frozen`
  in a fresh checkout of that commit so new installations can run approved
  scripts and install the resulting executables.
- Older entries (`sha256:` and `git-tree:<hash>`) keep verifying under their
  original rules, `--frozen` included. `minecart update` rewrites an entry as
  `sha256-v2:` when it re-resolves that dependency, and
  `minecart lock --update-checksums` upgrades verified legacy entries.
- New dependencies are trusted on first use and named in a
  `TRUST ON FIRST USE` warning.
- `--allow-missing-checksums` installs once without checksums, with a
  warning. `security.require_checksum: true` in `.minecart-policy.yml` turns a
  missing checksum into a policy error that this flag cannot override.

Lock checksums defend against changes on the remote side (a moved tag, a
rewritten branch, a compromised host, a dependency added upstream), verified
before any dependency code runs. Local write access to the project is outside
that threat model; see "Threat model" in `docs/compliance-guide.md`.

Tampered dependencies produce a clear error:

```
E: Checksum verification failed for web. The resolved source may have changed
```

### License Compliance

List licenses for all locked dependencies with optional policy enforcement:

```sh
minecart licenses                     # Colored table
minecart licenses --format=json       # Machine-readable JSON
minecart licenses --format=csv        # CSV export
minecart licenses --format=markdown   # Markdown table
minecart licenses --detect            # Heuristic detection from LICENSE files
minecart licenses --check             # Exit 1 on policy violations
minecart licenses --policy=path.yml   # Use custom license policy
```

### Dependency Policy

Define and enforce rules about what dependencies are allowed in your
project. Create a `.minecart-policy.yml` file:

```sh
minecart policy init    # Create a starter policy file
minecart policy check   # Check dependencies against policy
minecart policy show    # Display current policy summary
```

Policy rules include source host restrictions, blocked dependencies,
minimum version requirements, and postinstall script controls. Policies
are automatically enforced during `minecart install` and `minecart update`
when a `.minecart-policy.yml` or legacy `.shards-policy.yml` file is present.

### Dependency Pinning

`install` and `update` check only the root project's runtime dependencies.
Development dependencies, path dependencies, and transitive dependencies are
skipped. Missing selectors, branches, and version ranges produce one warning
per dependency; exact versions are accepted with an advisory that a commit plus
the lock checksum is stronger. Use `--strict-pinning` to make unpinned
dependencies errors now. The default is designed to become an error in a later
release.

Libraries that publish version ranges can set
`rules.dependencies.publishes_version_ranges: true` in
`.minecart-policy.yml`. Minecart then checks that `shard.lock` is committed and
is not gitignored, warning normally and erroring with `--strict-pinning`. The
legacy `pinning: library` shard.yml key remains supported for now and emits a
deprecation warning. A policy can also control root
dependency pinning with `rules.dependencies.require_exact`:

```yaml
version: 1
rules:
  dependencies:
    require_exact: warn # true, warn, or false
    publishes_version_ranges: true # library declaration; requires a committed shard.lock
```

Minecart prefers `.minecart-policy.yml`, `.minecart-audit-ignore`,
`.minecart-license-policy.yml`, and `.minecart/` when both Minecart and legacy
`.shards-*`/`.shards/` names exist. Legacy names continue to work.

### Change Audit Trail

Compare dependency states between lockfile versions:

```sh
minecart diff                              # Compare HEAD vs current shard.lock
minecart diff --from=HEAD --to=current     # Same as above (explicit)
minecart diff --from=v1.0.0                # Compare against a git tag
minecart diff --from=old.lock              # Compare against a saved lockfile
minecart diff --format=json                # Machine-readable output
minecart diff --format=markdown            # Markdown table for PR descriptions
```

An audit log is automatically maintained at `.minecart/audit/changelog.json`
with timestamped entries for every `install` and `update` that modifies
the lock file.

### Compliance Report

Generate a unified report combining all compliance data into a single
document suitable for auditors:

```sh
minecart compliance-report                           # JSON (default)
minecart compliance-report --format=html             # Professional HTML report
minecart compliance-report --format=markdown         # Markdown report
minecart compliance-report --output=report.json      # Custom output path
minecart compliance-report --sections=sbom,integrity # Only specific sections
minecart compliance-report --reviewer=security@co.com # Add attestation
```

The report aggregates SBOM data, vulnerability findings, license inventory,
policy compliance status, integrity verification, and change history into a
single document with an executive summary and overall pass/fail status.
Reports are automatically archived to `.minecart/audit/reports/`.

## Developers

### Requirements

These requirements are only necessary for compiling Minecart.

* Crystal 1.15.1 or newer in the 1.x series

  The pinned `mcprotocol` dependency requires at least 1.15.1. CI tests that minimum, the latest stable release, nightly and `crystal-alpha`.

  We recommend [crystal-alpha](https://github.com/crimson-knight/crystal) for development.
  The [release workflow](.github/workflows/release.yml) verifies the SHA-256 and source commit of
  crystal-alpha `v1.22.3-incremental-12` before building for macOS arm64, Linux x86_64 and Linux arm64.
  The Mac compiler runs on macOS 26 and emits an object targeting the minimum in `scripts/macos_minimum`. The macOS 15 runner verifies that object and every object in the pinned bdw-gc 8.2.12 static library, links the executable, checks the packaged minimum, and starts both commands from the archive. The Linux binaries require glibc. For stock Crystal, see <https://crystal-lang.org/install/>.

* libyaml (only with stock Crystal; crystal-alpha parses YAML in Crystal and needs none)

  On Debian/Ubuntu Linux you may install the `libyaml-dev` package.

  On Mac OS X you may install it using homebrew with `brew install libyaml`
  then make sure to have `/usr/local/lib` in your `LIBRARY_PATH` environment
  variable (eg: `export LIBRARY_PATH="/usr/local/lib:$LIBRARY_PATH"`).
  Please adjust the path per your Homebrew installation.

* [asciidoctor](https://asciidoctor.org/)

  Needed for building manpages.

### Getting started

It is strongly recommended to use `make` for building Minecart and developing it.
The [`Makefile`](./Makefile) contains recipes for compiling and testing.

Set `export CRYSTAL=crystal-alpha` in your development shell. The source-installed binary reads `CRYSTAL` again at runtime, so keep it set in shells and CI jobs that run Minecart. Build with `make CRYSTAL=crystal-alpha bin/minecart`. The following Make options are available.
* `release=1` for a release build (applies optimizations)
* `static=1` for static linking (only works with musl-libc)
* `debug=1` for full symbolic debug info

Run `make CRYSTAL=crystal-alpha install` to install the binary. Target path can be adjusted with `PREFIX` (default: `PREFIX=/usr/local`).

Install Git, Fossil and Mercurial so the resolver fixtures can invoke `git`, `fossil` and `hg`. Run `make CRYSTAL=crystal-alpha test` for both suites.
* `make CRYSTAL=crystal-alpha test_unit` runs unit tests (`./spec/unit`)
* `make CRYSTAL=crystal-alpha test_integration` runs integration tests (`./spec/integration`) on `bin/minecart`

Line coverage of `src/` is measured with kcov on Linux in CI (`scripts/coverage.sh`, unit and integration suites); `.coverage-floor` holds the floor, and a pull request that drops coverage below it fails. Raise the floor when coverage rises. Code that runs only inside the `bin/shards` child processes the integration specs start is not counted.

Run `make docs` to build the manpages.

### Devenv

This repository contains a configuration for [devenv.sh](https://devenv.sh) which
makes it easy to setup a reproducible environment with all necessary tools for
building and testing.

- Checkout the repository
- Run `devenv shell` to get a shell with development environment

A hook for [automatic shell activation](https://devenv.sh/automatic-shell-activation/)
is also included. If you have `direnv` installed, the devenv environment loads
automatically upon entering the repo folder.

## Contributing

Discuss your plan on the issue, then link it from your pull request for a fresh review. The steps are in [.github/CONTRIBUTING.md](.github/CONTRIBUTING.md). Something off? [Open an issue](../../issues/new/choose). Help is in [.github/SUPPORT.md](.github/SUPPORT.md), and security problems go privately to [SECURITY.md](SECURITY.md).

## License

Licensed under the Apache License, Version 2.0. See [LICENSE](./LICENSE) for
details.

<br>

<p align="center"><sub>Built and maintained by</sub></p>
<p align="center"><a href="https://agentc.consulting"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/brand/wordmark-dark.png">
  <img src="docs/brand/wordmark-light.png" alt="AgentC Consulting" width="220">
</picture></a></p>
