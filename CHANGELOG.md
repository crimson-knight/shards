# Changelog

## Unreleased

- An install without a lock, and `minecart update` and `lock`, download only the chosen commit of each Git library instead of its whole history, and name each library when its download starts. `minecart outdated` reads the `shard.yml` files of the matching releases, or the files of the only match, and the tip of the branch it reports. The chosen versions, `shard.lock` and its checksums stay the same. Upgrade: nothing to do; caches that are complete mirrors stay so and are updated in place. When Git cannot fetch a single commit, there is one warning and a full mirror, as locked installs already did. With `--local` and no lock, only versions already in the cache can be chosen.
- A new cache is moved into its place only when it is complete, and one install at a time changes it, so two installs that start together on an empty cache both succeed, the second reuses the cache of the first, and an interrupted first install leaves the place empty. An install that waited 599.5 seconds for the cache goes on when the tag, branch or commit it needs is there by then, and otherwise stops with an error that names the library and the lock file. Upgrade: on a file system without file locks, set `SHARDS_CACHE_PATH` to a folder on a local disk.
- When a server moves a tag while an install without a lock reads it, the versions, files and checksums still come from one listing, or the versions are chosen again.
- `minecart policy check`, and the same check in `install` and `update`, reports a library whose `shard.yml` cannot be read as an error (rule `readable_manifest`) when the policy asks about licenses or postinstall scripts. Before, the check left such a library out and could pass. Upgrade: a run that now fails names the library and the reason.

## Minecart 2025.11.25.15 (2026-12-28)

- The Apple Silicon release archive supports macOS 15.0 and newer. Its final link, package checks and first startup of both commands run on macOS 15.
- The release includes verified native archives for Linux arm64, Linux x86_64 and macOS arm64 (#81). Check the archive for your platform against `SHA256SUMS` before installing.
- On macOS, projects under `/Volumes/NAME` use a private tree store on that volume when available. APFS copies can then share blocks with the verified tree. Git mirrors stay in the user cache. An explicit `SHARDS_CACHE_PATH` selects both stores (#82).
- Git libraries can list development folders to leave out of installed copies in a regular, readable `.minecart-exclude` at the root (#84). The file accepts 4 to 152 bytes and up to 15 distinct names listed in the manual. The lock checksum still covers the full source. Libraries without a declaration, path dependencies, Git libraries with postinstall scripts and legacy SHA-256 v1 installs keep all files.
- On POSIX, Minecart reports the default store locations in `~/.config/agentc/stores.json` for other tools (#86). Each install chooses its stores afresh. An explicit cache path leaves the report intact. `minecart cache status` reads the current selection without creating a store or updating the report.

## Minecart 2025.11.25.14 (2026-12-23)

- `minecart install` and `minecart update` keep the source trees in the cache (`minecart-trees/`) within two limits: a tree goes after 30 days without use, and the least recently used ones go while all of them take more than 5 GB (#73). `SHARDS_CACHE_TREES_MAX_DAYS` and `SHARDS_CACHE_TREES_MAX_MB` change the limits; zero keeps only the trees of the current install. The limits apply once a day and after an install that added a tree, or after every install when one is zero; an install with path dependencies only applies them too. Trees in use stay, and a removed tree is extracted again from the Git mirror when an install needs it. `minecart cache` shows the number and size of the trees, and `minecart cache clear` removes those not in use; an extra argument or unknown option to either is an error, and nothing is removed. Upgrade: nothing to do; the first install measures the stored trees once and removes those past the limits, which can take a minute on a large cache.

## Minecart 2025.11.25.13 (2026-12-22)

- `minecart install` keeps one verified copy of each Git tree in the cache (`minecart-trees/` under the cache path), named by its Git tree id and recorded with the digest and file stats it was verified with (#57, #61). Locked sources are checked against that record instead of fresh temporary checkouts, so on macOS and Linux a tree is extracted and hashed once, not on every install (Windows keeps no file stats and hashes the stored tree on each use). Installs that share a cache take turns on each tree through a file lock and write new trees through a staging folder, so a concurrent install never sees a half-written tree. When the cache cannot be written, the install uses a temporary checkout as before. Upgrade: the first install after upgrading extracts each locked tree once. The cache grows, because old trees stay in the store until pruning lands (#60).
- Installed copies in `lib/` are APFS clones of the stored tree on macOS, one `clonefile` per shard, and plain copies on other file systems and on Linux and Windows (#58). A clone shares its blocks with the store until either side changes, so each project's `lib/` adds almost no disk; an edit in `lib/` stays in that project. Upgrade: copies already in `lib/` keep their own disk blocks until they are installed again; to share them at once, remove `lib/` and run `minecart install`.
- The first install after one that wrote a copy hashes that copy in full and records its digest and file stats in `lib/.shards.stats`; later installs read the digest from there while every file keeps its inode, size, mode, modification time and status-change time (#59, #64, #65). Any change hashes the copy in full again. Records are used only inside an install, before any dependency script starts, and not in a `lib/` where a dependency script has run (two installs running at the same time in one project can lose the mark that says so, #62); outside an install (`check`, `list`, `sbom`, the compliance server) every read hashes. Path dependencies always hash, Windows keeps no stats, and a record that cannot be saved is skipped. Every checksum is still verified before any postinstall script runs. Upgrade: nothing to do; `.shards.stats` is Minecart's own state and safe to delete.
- The macOS release binary carries OpenSSL 3 instead of loading Homebrew's openssl@1.1, so it starts on a Mac without Homebrew; OpenSSL's license is in the archive (#67). Upgrade: on a Mac without Homebrew's openssl@3, set `SSL_CERT_FILE=/etc/ssl/cert.pem` for `minecart audit`, also when openssl@1.1 is installed (#66). Elsewhere nothing to do.
- Measured on the standard Amber V2 app lock (amber 2.0.0-beta.23, grant 0.32.1, asset_pipeline 0.44.2), Mac Studio with local Git mirrors, five rounds, median wall time against 2025.11.25.12: the first warm install takes 40.1 s instead of 108.0 s, the next one 9.4 s, and an install in a second project 9.6 s instead of 51.3 s. A second project adds 41 MB on disk instead of 1,726 MB. A cold install takes as long as before within measurement noise (54.5 s against 56.3 s and 35.1 s for two runs of 2025.11.25.12 per round; other jobs were running) and retires about 15% more instructions, so a small cost below the noise is possible. The cache for this lock grows from 746 MB to 2,226 MB, whose files share disk blocks with `lib/` on APFS.

## Minecart 2025.11.25.12 (2026-12-21)

- `minecart install` hashes each installed copy once per install and reuses that digest until a dependency's script starts; from then on every check hashes afresh, as before (#47, #50). On the standard Amber V2 app lock (amber 2.0.0-beta.23, grant 0.32.1, asset_pipeline 0.44.2) a cold install retires 67% fewer instructions (179 G to 59 G) and uses 17% less CPU time. Upgrade: nothing to do.
- A plain `minecart install` with a `shard.lock` that still satisfies `shard.yml` now uses the locked-only Git fetch that `--frozen` uses, and skips `git fetch` for a locked commit already in the cache (#48, #52). On the same lock a cold install downloads 30.6% fewer bytes, keeps a 30.8% smaller cache and peaks 26% lower in memory; a warm install makes no fetch. When the lock no longer fits, the install fetches full history and resolves again as before; `update` and lockless installs keep full fetches. A locked fetch into a cache that is already a complete mirror now brings the missing revision's history, so the mirror stays complete. Upgrade: nothing to do.
- The AI docs install skips a shard whose version, lock checksum and installed file sizes and times are unchanged since the last install, and writes new copies with an APFS clone on macOS (a plain copy elsewhere) (#49, #51). A path dependency or a shard with a postinstall script is always compared in full. Upgrade: the first install after upgrading compares every shard once and records the file stats in `.claude/.ai-docs-info.yml`.

## Minecart 2025.11.25.11 (2026-12-21)

- `minecart install --frozen` fetches each locked tag or commit at depth one instead of cloning every shard's whole history (#40). On a standard lock (six tags, one commit) the cold download falls 30.7%, the cache 30.9% and peak install memory 24.7%; a warm install downloads nothing. A shared resolver rechecks its cache on disk after a locked install, an unreadable remote URL counts as a changed origin, and a failed fallback keeps the working shallow cache for a later `install --frozen --local`. Every Git command that takes a URL or a ref ends its options with `--`; the `--end-of-options` form needs Git 2.24 or newer. Upgrade: nothing to do; locks and caches need no migration.
- `minecart install`, `update` and `ai-docs update`: in a project whose folder is the root of a Git work tree, the AI-docs installer now also writes each installed entry and `.claude/.ai-docs-info.yml` once to the repository's `info/exclude`, so a fresh install leaves `git status` clean (#32). Before, those files showed as untracked. Upgrade: nothing to do; tracked AI docs stay tracked, and a new one you want committed needs `git add -f` once.

## Minecart 2025.11.25.10 (2026-11-25)

- Minecart links no C library beyond the operating system. Built with crystal-alpha 1.22.3-incremental-3, `otool -L` shows `/usr/lib/libSystem.B.dylib` only on macOS, and `ldd` shows the OS layer only on Linux: regex, YAML, compression, encodings and HTTPS come from the compiler's Mica and Beryl, and SHA-256 from a pinned copy of Beryl v0.2.2 under `src/vendor`.
- Lock checksums are unchanged: every `sha256-v2:`, `sha256:` and `git-tree:` value is byte for byte what 2025.11.25.9 writes and verifies. `install --frozen` of Amber 2.0.0-beta.16, Grant 0.28.2 and Amber CLI 2.0.17 passes, and `lock --rekey` records the same 14 values with either release.
- Docs headings convert without a regex backreference, so Minecart builds without `-Duse_pcre2`.

## Minecart 2025.11.25.9 (2026-11-07)

- New `shard.lock` entries record `sha256-v2:` checksums for every fetched dependency: a SHA-256 over each file's path, bytes and mode (regular, executable or symlink), with symlinks recorded by their link text and never followed. A real top-level `lib/` directory is covered; only the `lib` link Minecart writes is left out. A shard that ships a symlink to an absolute path (asset_pipeline does) installs and verifies.
- Existing `sha256:` (v1) and `git-tree:` (Git SHA-1 tree id) entries keep verifying under their original rules, `--frozen` included, with a notice. `minecart update` rewrites an entry as `sha256-v2:` only when it re-resolves that dependency; `minecart lock --update-checksums` verifies legacy entries and upgrades them.
- Every source is fetched and verified against `shard.lock` before any postinstall script runs, in `install` and `update`. A moved tag (even one whose new `shard.yml` adds a dependency) fails before any dependency code executes; installed copies are checked against a fresh checkout of the locked version.
- `minecart install` fails when a reused `shard.lock` entry has no checksum. Only dependencies new to the lock are trusted on first use, with a `TRUST ON FIRST USE` warning. `--allow-missing-checksums` installs once without them (with a warning); mismatched checksums still fail.
- Enforce `security.require_checksum` from the policy file during install and in `minecart policy check`; `--allow-missing-checksums` cannot override it.
- `minecart lock` keeps the recorded checksum of every unchanged entry; `minecart lock --rekey` re-records `sha256-v2:` checksums from current sources.
- `minecart update` verifies each new copy again right before its own postinstall script, records checksums from a fresh checkout instead of the installed copy, and fails when an installed copy it keeps no longer matches its checksum.
- `minecart run-script` obeys `security.block_postinstall`, reinstalls the locked version, verifies it against `shard.lock`, and runs the script from that fresh copy.
- `minecart lock` records a `sha256-v2:` checksum for every entry new to the lock.
- `install --frozen` checks reused copies against their locked source, and fails by name on any `lib/` entry the lock does not list.
- A postinstall script that changes another installed copy, adds a `lib/` entry or changes `shard.lock` stops the install by name. The checks and cleanup also run when the script fails, and the lock is restored.
- A nested install inside a postinstall script, such as `shards build`, resolves from the project's lock, so it cannot overwrite the project's locked copies.
- A read-only `lib/` keeps its mode through a frozen install.
- The compliance guide lists what these checks cannot see: a script that kills the installer, leaves a background process, edits its own package's files in the install that runs it, or makes `shard.lock` immutable.

## Minecart 2025.11.25.8 (2026-10-06)

- Build on Windows: MCP server process checks use `Process.exists?`, and stopping a server uses `taskkill` on Windows and signals elsewhere.

## Minecart 2025.11.25.7 (2026-10-06)

- Rename the fork to Minecart; `shards-alpha` remains as an alias binary.
- Move library range declarations from `shard.yml` into the policy file.
- Pin molinillo and mcprotocol by commit in `shard.yml`.
- Publish a `git archive` source tarball with a SHA-256 sidecar, and build Apple Silicon macOS and Linux binaries.

## Shards Alpha 2025.11.25.6 (2026-10-01)

- Preserve unchanged dependency AI documentation and its timestamps, avoiding writes that break APFS shared storage.
- Preserve customized documentation across repeated installs, and avoid rewriting identical upstream comparison files. Explicit `ai-docs update` still restores upstream content.
- Pin both build dependency commits and restore vendored dependency files to their verified upstream content so frozen checksum verification succeeds.
- Avoid the deprecated color initialization call on Crystal 1.17 and newer.

## [0.20.0] (2025-12-19)

[0.20.0]: https://github.com/crystal-lang/shards/releases/0.20.0

### Features

- Show the package name associated with shard errors ([#674], thanks @miry)
- Add dependency name in the logs ([#676], thanks @miry)

[#674]: https://github.com/crystal-lang/shards/pull/674
[#676]: https://github.com/crystal-lang/shards/pull/676

### Bugfixes

- Use `Process.exec` in `shards run` ([#686], thanks @straight-shoota)

[#686]: https://github.com/crystal-lang/shards/pull/686

### Infrastructure

- Release 0.20.0 ([#689], thanks @straight-shoota)
- Fix make touch `shard.lock` when `SHARDS=false` ([#667], thanks @straight-shoota)
- Add make recipe `install_dlls` ([#668], thanks @straight-shoota)
- Expand `DESTDIR` outside of prefixed dir variables ([#669], thanks @straight-shoota)
- Vendor `lib/molinillo` ([#663], thanks @straight-shoota)
- Update actions/checkout action to v4 ([#670], thanks @renovate)
- Update actions/checkout action to v5 ([#684], thanks @renovate)
- [CI] Upgrade to macos-15 and xcode 15.4 ([#687], thanks @straight-shoota)
- Update actions/checkout action to v6 ([#688], thanks @renovate)
- Update devenv ([#690], thanks @straight-shoota)

[#689]: https://github.com/crystal-lang/shards/pull/689
[#667]: https://github.com/crystal-lang/shards/pull/667
[#668]: https://github.com/crystal-lang/shards/pull/668
[#669]: https://github.com/crystal-lang/shards/pull/669
[#663]: https://github.com/crystal-lang/shards/pull/663
[#670]: https://github.com/crystal-lang/shards/pull/670
[#684]: https://github.com/crystal-lang/shards/pull/684
[#687]: https://github.com/crystal-lang/shards/pull/687
[#688]: https://github.com/crystal-lang/shards/pull/688
[#690]: https://github.com/crystal-lang/shards/pull/690

## [0.19.1] (2025-01-23)

[0.19.1]: https://github.com/crystal-lang/shards/releases/0.19.1

### Bugfixes

- Fix `--help` option ([#665], thanks @ysbaddaden)

[#665]: https://github.com/crystal-lang/shards/pull/665

### Infrastructure

* Changelog for 0.19.1 ([#666], thanks @straight-shoota)

[#666]: https://github.com/crystal-lang/shards/pull/666

## [0.19.0] (2024-12-18)

[0.19.0]: https://github.com/crystal-lang/shards/releases/0.19.0

### Features

- Forward unmodified ARGV to subcommand ([#631], thanks @luislavena)
- Add support for Codeberg as a git resolver ([#656], thanks @miry)

[#631]: https://github.com/crystal-lang/shards/pull/631
[#656]: https://github.com/crystal-lang/shards/pull/656

### Bugfixes

- Fix `GitResolver#valid_repository?` ([#646], thanks @straight-shoota)

[#646]: https://github.com/crystal-lang/shards/pull/646

### Chores

- `crystal tool format` with Crystal 1.15.0-dev ([#647], thanks @straight-shoota)
- Replace deprecated `::sleep(Number)` ([#652], thanks @straight-shoota)

[#647]: https://github.com/crystal-lang/shards/pull/647
[#652]: https://github.com/crystal-lang/shards/pull/652

### Refactor

- Run `git config` instead of reading `config` file manually ([#639], thanks @straight-shoota)

[#639]: https://github.com/crystal-lang/shards/pull/639

### Documentation

- Use SPDX license identifiers for `license` in `shard.yml` ([#641], thanks @leoheitmannruiz)

[#641]: https://github.com/crystal-lang/shards/pull/641

### Infrastructure

- `devenv update` ([#661], thanks @straight-shoota)
- Release 0.19.0 ([#660], thanks @straight-shoota)
- Remove `Vagrantfile` ([#630], thanks @straight-shoota)
- Add devenv configuration ([#629], thanks @straight-shoota)
- Update GH Actions ([#621], thanks @renovate)
- Update Analog-inc/asciidoctor-action action to v1.3.2 ([#636], thanks @renovate)
- Update dependency ubuntu to v24 ([#643], thanks @renovate)
- Install mercurial via OS package manager ([#645], thanks @straight-shoota)
- Support `.exe` file extension in `Makefile` on MSYS2 ([#651], thanks @HertzDevil)
- Update CI runners ([#654], thanks @straight-shoota)
- `devenv update` ([#653], thanks @straight-shoota)
- Add linuguist-vendored annotation for generated files ([#658], thanks @straight-shoota)
- [CI] Run docs check in separate workflow with path restriction ([#657], thanks @straight-shoota)
- Add description and metdatada to `shard.yml` ([#662], thanks @straight-shoota)

[#661]: https://github.com/crystal-lang/shards/pull/661
[#660]: https://github.com/crystal-lang/shards/pull/660
[#630]: https://github.com/crystal-lang/shards/pull/630
[#629]: https://github.com/crystal-lang/shards/pull/629
[#621]: https://github.com/crystal-lang/shards/pull/621
[#636]: https://github.com/crystal-lang/shards/pull/636
[#643]: https://github.com/crystal-lang/shards/pull/643
[#645]: https://github.com/crystal-lang/shards/pull/645
[#651]: https://github.com/crystal-lang/shards/pull/651
[#654]: https://github.com/crystal-lang/shards/pull/654
[#653]: https://github.com/crystal-lang/shards/pull/653
[#658]: https://github.com/crystal-lang/shards/pull/658
[#657]: https://github.com/crystal-lang/shards/pull/657
[#662]: https://github.com/crystal-lang/shards/pull/662

## [0.18.0] (2024-03-28)

[0.18.0]: https://github.com/crystal-lang/shards/releases/0.18.0

### Features

- Support more cache directories on Windows ([#612], thanks @HertzDevil)
- Detect symlink creation capability on Windows ([#617], thanks @HertzDevil)
- Use `Colorize.on_tty_only!` ([#620], thanks @HertzDevil)

### Documentation

- Fix typos ([#607], thanks @kojix2)

### Specs

- Use `FileUtils.rm_rf` instead of shell command in spec ([#616], thanks @HertzDevil)

### Infrastructure

- Adjust changelog format to follow that of crystal ([#606], thanks @straight-shoota)
- Add Windows binary paths to `.gitignore` ([#613], thanks @HertzDevil)
- Add `.gitattributes` ([#614], thanks @HertzDevil)
- Add CI job to test against Crystal 1.0 ([#618], thanks @HertzDevil)
- Configure Renovate ([#564], thanks @renovate)
- Refactor Makefile phony declaration ([#610], thanks @straight-shoota)
- Add `make help` recipe ([#609], thanks @straight-shoota)
- Add `Makefile.win` ([#615], thanks @HertzDevil)
- Add JSON schema for `shard.yml` ([#623], thanks @nobodywasishere)
- Fix Makefile incorrect peer target usage ([#608], thanks @straight-shoota)

[#564]: https://github.com/crystal-lang/shards/pull/564
[#606]: https://github.com/crystal-lang/shards/pull/606
[#607]: https://github.com/crystal-lang/shards/pull/607
[#608]: https://github.com/crystal-lang/shards/pull/608
[#609]: https://github.com/crystal-lang/shards/pull/609
[#610]: https://github.com/crystal-lang/shards/pull/610
[#612]: https://github.com/crystal-lang/shards/pull/612
[#613]: https://github.com/crystal-lang/shards/pull/613
[#614]: https://github.com/crystal-lang/shards/pull/614
[#615]: https://github.com/crystal-lang/shards/pull/615
[#616]: https://github.com/crystal-lang/shards/pull/616
[#617]: https://github.com/crystal-lang/shards/pull/617
[#618]: https://github.com/crystal-lang/shards/pull/618
[#620]: https://github.com/crystal-lang/shards/pull/620
[#623]: https://github.com/crystal-lang/shards/pull/623

## [0.17.4] (2023-12-22)

[0.17.4]: https://github.com/crystal-lang/shards/releases/0.17.4

### Bugfixes

- Do not try to override existing lib path in dependency ([#599](https://github.com/crystal-lang/shards/pull/599), thanks @straight-shoota)
- Fix install non-`.exe` executables on Windows ([#593](https://github.com/crystal-lang/shards/pull/593), thanks @straight-shoota)

### Specs

- Add tags to resolver specs ([#589](https://github.com/crystal-lang/shards/pull/589), thanks @straight-shoota)

### Documentation

- Clarify documentation of `--local` flag ([#587](https://github.com/crystal-lang/shards/pull/587), thanks @straight-shoota)

### Infrastructure

- *(ci)* Ensure manpages are generated with no diff ([#594](https://github.com/crystal-lang/shards/pull/594), thanks @straight-shoota)
- *(ci)* Upgrade xcode version on circleci ([#603](https://github.com/crystal-lang/shards/pull/603), thanks @straight-shoota)
- *(ci)* Pin GHA runner versions ([#604](https://github.com/crystal-lang/shards/pull/604), thanks @straight-shoota)
- *(ci)* Pin `Analog-inc/asciidoctor-action` version ([#602](https://github.com/crystal-lang/shards/pull/602), thanks @straight-shoota)

## [0.17.3] (2023-04-07)

[0.17.3]: https://github.com/crystal-lang/shards/releases/0.17.3

- Fix swallowing original error message in `git_retry` ([#573](https://github.com/crystal-lang/shards/pull/573), thanks @straight-shoota)
- `crystal tool format` with 1.8-dev ([#575](https://github.com/crystal-lang/shards/pull/575), thanks @straight-shoota)
- Docs: Tilde version operator improvements ([#571](https://github.com/crystal-lang/shards/pull/571), thanks @Blacksmoke16)
- Fix avoid swallowing error message if git command failed ([#569](https://github.com/crystal-lang/shards/pull/569), thanks @straight-shoota)

## [0.17.2] (2022-12-28)

[0.17.2]: https://github.com/crystal-lang/shards/releases/0.17.2

- Improve error message when symlink failed on Windows ([#565](https://github.com/crystal-lang/shards/pull/565), thanks @straight-shoota)
- Inherit the standard input descriptor ([#561](https://github.com/crystal-lang/shards/pull/561), thanks @hovsater)

## [0.17.1] (2022-09-30)

[0.17.1]: https://github.com/crystal-lang/shards/releases/0.17.1

- Fix: Don't raise an exception if install_path doesn't exist ([#557](https://github.com/crystal-lang/shards/pull/557), thanks @mjoerussell)
- Fix Fossil resolver when multiple dependencies are coming from the same website ([#558](https://github.com/crystal-lang/shards/pull/558), thanks @MistressRemilia)
- Adjust parameter name for `Resolver#install_sources` ([#559](https://github.com/crystal-lang/shards/pull/559), thanks @straight-shoota)

## [0.17.0] (2022-03-24)

[0.17.0]: https://github.com/crystal-lang/shards/releases/0.17.0

- Add `make build` recipe ([#533](https://github.com/crystal-lang/shards/pull/533), thanks @straight-shoota)
- Fix unexpected token compiler error match ([#532](https://github.com/crystal-lang/shards/pull/532), thanks @straight-shoota)
- Honour `CRYSTAL` env var ([#534](https://github.com/crystal-lang/shards/pull/534), thanks @straight-shoota)
- No longer depend of external git user config ([#536](https://github.com/crystal-lang/shards/pull/536), thanks @luislavena)
- [CI] Update circleci xcode 13.2.1 ([#537](https://github.com/crystal-lang/shards/pull/537), thanks @straight-shoota)
- Output `STDERR` from the building process ([#540](https://github.com/crystal-lang/shards/pull/540), thanks @beta-ziliani)
- Fix grammar problems ([#543](https://github.com/crystal-lang/shards/pull/543), thanks @dinko-pehar)
- Add fossil resolver ([#530](https://github.com/crystal-lang/shards/pull/530), thanks @MistressRemilia)
- Add expanded local path to `shard.yml` error message in `PathResolver` ([#541](https://github.com/crystal-lang/shards/pull/541), thanks @straight-shoota)
- Avoid user defined git template in resolver ([#528](https://github.com/crystal-lang/shards/pull/528), thanks @lzap)
- Add run command ([#546](https://github.com/crystal-lang/shards/pull/546), thanks @luislavena)
- Re-enabled `~` support in path resolver ([#538](https://github.com/crystal-lang/shards/pull/538), thanks @masukomi)
- Add `--jobs` flag (parallel git fetch) ([#539](https://github.com/crystal-lang/shards/pull/539), thanks @m-o-e)

## [0.16.0] (2021-10-06)

[0.16.0]: https://github.com/crystal-lang/shards/releases/0.16.0

### Fixes

- Fix error message for invalid shard.yml ([#516](https://github.com/crystal-lang/shards/pull/516), thanks @straight-shoota)
- [Makefile] Fix shard.lock recipe ([#515](https://github.com/crystal-lang/shards/pull/515), thanks @straight-shoota)
- Fix pass no-color and verbose flags to crystal build ([#517](https://github.com/crystal-lang/shards/pull/517), thanks @straight-shoota)

### Features

- Resolver for Mercurial repositories ([#458](https://github.com/crystal-lang/shards/pull/458), thanks @f-fr)
- Update manpages with mercurial information ([#526](https://github.com/crystal-lang/shards/pull/526), thanks @straight-shoota)
- Add `!=` operator for version resolve ([#520](https://github.com/crystal-lang/shards/pull/520), thanks @syeopite)
- Compress manpages on install ([#524](https://github.com/crystal-lang/shards/pull/524), thanks @straight-shoota)

## [0.15.0] (2021-06-29)

[0.15.0]: https://github.com/crystal-lang/shards/releases/0.15.0

### Fixes

- Let `shards build` error if no targets defined ([#490](https://github.com/crystal-lang/shards/pull/490), thanks @straight-shoota)
- Fix to allow empty `shard.override.yml` ([#495](https://github.com/crystal-lang/shards/pull/495), thanks @straight-shoota)
- Stop expecting master to be the default branch for git ([#503](https://github.com/crystal-lang/shards/pull/503), thanks @szabgab)

### Features

- Add documentation for `shard.override.yml` ([#494](https://github.com/crystal-lang/shards/pull/494), thanks @straight-shoota)
- Warn only crystal version ([#496](https://github.com/crystal-lang/shards/pull/496), thanks @beta-ziliani, @bcardiff)
- Don't default the Crystal version to `<1.0.0`, use only the lower bound ([#493](https://github.com/crystal-lang/shards/pull/493), thanks @oprypin)
- Add `--skip-executables` ([#506](https://github.com/crystal-lang/shards/pull/506), thanks @straight-shoota)

### Others

- Escape automatic ligatures in AsciiDoc ([#489](https://github.com/crystal-lang/shards/pull/489), thanks @elebow)
- Fix links in README ([#500](https://github.com/crystal-lang/shards/pull/500), [#483](https://github.com/crystal-lang/shards/pull/483), thanks @szabgab, @kimburgess)
- Correct list identation in shard.yml.adoc ([#492](https://github.com/crystal-lang/shards/pull/492/files), thanks @elebow)
- Add getting started section to README ([#513](https://github.com/crystal-lang/shards/pull/513), thanks @straight-shoota)

## [0.14.1] (2021-03-10)

[0.14.1]: https://github.com/crystal-lang/shards/releases/0.14.1

### Fixes

- Fix broken `SOURCE_DATE_EPOCH` in `docs.mk`. ([#479](https://github.com/crystal-lang/shards/pull/479), thanks @straight-shoota)

## [0.14.0] (2021-02-23)

[0.14.0]: https://github.com/crystal-lang/shards/releases/0.14.0

### Fixes

- Improve error message when locked version is missing in source. ([#466](https://github.com/crystal-lang/shards/pull/466), thanks @straight-shoota)
- Fix touch install_path to not accidentally create file. ([#478](https://github.com/crystal-lang/shards/pull/478), thanks @straight-shoota)

### Features

- Add `--frozen` and `--without-development` CLI flags. ([#473](https://github.com/crystal-lang/shards/pull/473), thanks @straight-shoota)
- Add `--skip-postinstall` cli option to install and update. ([#475](https://github.com/crystal-lang/shards/pull/475), thanks @bcardiff)
- Treat github sources as case insensitive. ([#471](https://github.com/crystal-lang/shards/pull/471), thanks @stakach)

### Others

- Rewrite manpages in Asciidoc. ([#262](https://github.com/crystal-lang/shards/pull/262), thanks @straight-shoota)
- CI improvements and housekeeping. ([#454](https://github.com/crystal-lang/shards/pull/454), [#464](https://github.com/crystal-lang/shards/pull/464), thanks @j8r, @Sija)
- Bump crystal-molinillo to 0.2.0. ([#476](https://github.com/crystal-lang/shards/pull/476), thanks @bcardiff)

## [0.13.0] (2021-01-21)

[0.13.0]: https://github.com/crystal-lang/shards/releases/0.13.0

### Fixes

- Fix outdated command for dependencies with no releases. ([#455](https://github.com/crystal-lang/shards/pull/455), thanks @straight-shoota)
- Fix outdated command with non-release installed. ([#456](https://github.com/crystal-lang/shards/pull/456), thanks @straight-shoota)
- Write lockfile even when there are no dependencies. ([#453](https://github.com/crystal-lang/shards/pull/453), thanks @straight-shoota)
- Touch install_path and lockfile to express dependency. ([#444](https://github.com/crystal-lang/shards/pull/444), thanks @straight-shoota)
- Improve git reliability by retrying on failures. ([#450](https://github.com/crystal-lang/shards/pull/450), thanks @fudanchii)
- Allow empty scalar for mappings/sequences. ([#451](https://github.com/crystal-lang/shards/pull/451), thanks @straight-shoota)
- Fix working directory in `capture`. ([#457](https://github.com/crystal-lang/shards/pull/457), thanks @f-fr)

### Features

- Add a fallback to alternate shards commands. ([#202](https://github.com/crystal-lang/shards/pull/202), thanks @Willamin)

### Others

- Use git's `checkout` feature directly to write out repo files. ([#435](https://github.com/crystal-lang/shards/pull/435), thanks @oprypin)
- Use `Process.quote` instead of the old platform-specific helper. ([#437](https://github.com/crystal-lang/shards/pull/437), thanks @oprypin)
- Don't use POSIX-specific shell constructs. ([#436](https://github.com/crystal-lang/shards/pull/436), thanks @oprypin)
- Don't use compile-time shell commands to determine build timestamp. ([#438](https://github.com/crystal-lang/shards/pull/438), thanks @oprypin)
- Expand Windows support + fix all specs. ([#447](https://github.com/crystal-lang/shards/pull/447), thanks @oprypin)
- Add continuous testing (including Windows) using GitHub Actions. ([#448](https://github.com/crystal-lang/shards/pull/448), thanks @oprypin)
- Cleanup unused code. ([#460](https://github.com/crystal-lang/shards/pull/460), thanks @f-fr)
- Fix outdated content in the `README.md` and `SPEC.md`. ([#434](https://github.com/crystal-lang/shards/pull/434), [#461](https://github.com/crystal-lang/shards/pull/461), [#462](https://github.com/crystal-lang/shards/pull/462), thanks @kojix2, @straight-shoota, @KimBurgess)

## [0.12.0] (2020-08-05)

[0.12.0]: https://github.com/crystal-lang/shards/releases/0.12.0

### Fixes

- Disable interactive credential prompt for git resolver. ([#411](https://github.com/crystal-lang/shards/pull/411), thanks @straight-shoota)
- Display dependency name on parsing errors of `shard.yml`. ([#408](https://github.com/crystal-lang/shards/pull/408), thanks @straight-shoota)
- Handle ambiguous dependencies and update `shard.lock` if source of dependency change. ([#419](https://github.com/crystal-lang/shards/pull/419), [#429](https://github.com/crystal-lang/shards/pull/429), thanks @bcardiff)
- Reinstall when resolver changes. ([#425](https://github.com/crystal-lang/shards/pull/425), thanks @waj)

### Features

- Shards overrides. ([#422](https://github.com/crystal-lang/shards/pull/422), [#429](https://github.com/crystal-lang/shards/pull/429), thanks @bcardiff)
- Add `--ignore-crystal-version` related suggestion and warnings to guide user. ([#418](https://github.com/crystal-lang/shards/pull/418), thanks @bcardiff)
- Allow shards to read `SHARDS_OPTS` for addition command options. ([#417](https://github.com/crystal-lang/shards/pull/417), [#420](https://github.com/crystal-lang/shards/pull/420), thanks @bcardiff)
- Add convenient makefile arguments for packaging. ([#414](https://github.com/crystal-lang/shards/pull/414), thanks @bcardiff)

### Others

- Bump required Crystal to 0.35. ([#424](https://github.com/crystal-lang/shards/pull/424), thanks @bcardiff)
- Refactor: Move install responsibilities from `Resolver` to `Package`. ([#426](https://github.com/crystal-lang/shards/pull/426), thanks @waj)
- Refactor: Use `Package` for locks and installed shards. ([#428](https://github.com/crystal-lang/shards/pull/428), thanks @waj)
- Spec: Add `stdout` and `stderr` to `FailedCommand` message. ([#410](https://github.com/crystal-lang/shards/pull/410), thanks @straight-shoota)
- Spec: Fix failure under 32-bit Linux. ([#416](https://github.com/crystal-lang/shards/pull/416), thanks @lugia-kun)
- Fix builds. ([#421](https://github.com/crystal-lang/shards/pull/421), [#423](https://github.com/crystal-lang/shards/pull/423), thanks @bcardiff)

## [0.11.1] (2020-06-08)

[0.11.1]: https://github.com/crystal-lang/shards/releases/0.11.1

### Fixes

- Support `crystal: x.y` values (without patch). ([#404](https://github.com/crystal-lang/shards/pull/404), thanks @bcardiff)

## [0.11.0] (2020-06-05)

[0.11.0]: https://github.com/crystal-lang/shards/releases/0.11.0

### Features

-  **(breaking-change)** Use `crystal:` property to filter candidates version. ([#395](https://github.com/crystal-lang/shards/pull/395), thanks @waj, @bcardiff)
- Introduce `shard.lock` 2.0 format, run `shards install` to migrate. ([#349](https://github.com/crystal-lang/shards/pull/349), [#400](https://github.com/crystal-lang/shards/pull/400), thanks @waj)
- Support intersection in requirements `version: >= 1.0.0, < 2.0`. ([#394](https://github.com/crystal-lang/shards/pull/394), thanks @waj)
- Install dependencies in reverse topological order. ([#369](https://github.com/crystal-lang/shards/pull/369), thanks @waj)
- Use less bright colors for output. ([#373](https://github.com/crystal-lang/shards/pull/373), thanks @waj)
- Add error on duplicate arguments in `shard.yml`. ([#387](https://github.com/crystal-lang/shards/pull/387), thanks @straight-shoota)
- Replace `.sha1` files with a single `.shards.info`. ([#349](https://github.com/crystal-lang/shards/pull/349), [#366](https://github.com/crystal-lang/shards/pull/366), [#368](https://github.com/crystal-lang/shards/pull/368), [#401](https://github.com/crystal-lang/shards/pull/401), thanks @waj)

### Fixes

- Improve `GitRef` dependencies and locks. ([#388](https://github.com/crystal-lang/shards/pull/388), [#389](https://github.com/crystal-lang/shards/pull/389), thanks @waj,  @straight-shoota)
- Fix crash when a shard version didn't contain a `shard.yml`. ([#362](https://github.com/crystal-lang/shards/pull/362), thanks @waj)
- Avoid `shard.lock` being overwritten when dependencies are up to date. ([#370](https://github.com/crystal-lang/shards/pull/370), thanks @waj)
- Detect version mismatches between `shard.yml` and git tags . ([#341](https://github.com/crystal-lang/shards/pull/341), thanks @RX14)

### Others

- Add compatibility with Crystal 0.35. Drop compatibility with < 0.34. ([#379](https://github.com/crystal-lang/shards/pull/379), [#391](https://github.com/crystal-lang/shards/pull/391), [#397](https://github.com/crystal-lang/shards/pull/397), thanks @waj, @bcardiff)
- Explicitly state build_options in help output. ([#364](https://github.com/crystal-lang/shards/pull/364), thanks @Darwinnn)
- Use YAML parser for `Dependency` and `Target`. ([#306](https://github.com/crystal-lang/shards/pull/306), thanks @straight-shoota)
- Add lib to Makefile. ([#344](https://github.com/crystal-lang/shards/pull/344), [#380](https://github.com/crystal-lang/shards/pull/380), thanks @straight-shoota, @waj)
- Allow Makefile envvars to be overwritten from a command line. ([#378](https://github.com/crystal-lang/shards/pull/378), thanks @anatol)
- Rework of dependency and requirements. ([#354](https://github.com/crystal-lang/shards/pull/354), [#358](https://github.com/crystal-lang/shards/pull/358), thanks @waj)
- Add spec to check when there is a version mismatch. ([#361](https://github.com/crystal-lang/shards/pull/361), thanks @waj)
- Make sure tags in specs aren't signed. ([#382](https://github.com/crystal-lang/shards/pull/382), thanks @repomaa)
- Code clean-up. ([#356](https://github.com/crystal-lang/shards/pull/356), [#375](https://github.com/crystal-lang/shards/pull/375), thanks @straight-shoota)

## [0.10.0] (2020-04-01)

[0.10.0]: https://github.com/crystal-lang/shards/releases/0.10.0

### Features

- Use [crystal-molinillo](https://github.com/crystal-lang/crystal-molinillo) to resolve dependencies, drop the SAT solver. [#322](https://github.com/crystal-lang/shards/pull/322), [#329](https://github.com/crystal-lang/shards/pull/329), [#336](https://github.com/crystal-lang/shards/pull/336).
- Automatic unlock on install and update. [#337](https://github.com/crystal-lang/shards/pull/337)
- Show the shard's name when running scripts. [#326](https://github.com/crystal-lang/shards/pull/326)
- Support shard renames. [#327](https://github.com/crystal-lang/shards/pull/327)
- Add SPEC for repository, homepage, documentation properties. [#265](https://github.com/crystal-lang/shards/pull/265)

### Fixes

- Allow changes in the source protocol without triggering an actual change in the source. [#315](https://github.com/crystal-lang/shards/pull/315)
- Make shards reproducible via `SOURCE_DATE_EPOCH` environment variable. [#314](https://github.com/crystal-lang/shards/pull/314)
- Check non hidden files are not pruned. [#330](https://github.com/crystal-lang/shards/pull/330)
- Validation of changes in production mode for dependencies referenced by commit. [#340](https://github.com/crystal-lang/shards/pull/340)

### Others

- Upgrade to Crystal 0.34.0. [#296](https://github.com/crystal-lang/shards/pull/296), [#331](https://github.com/crystal-lang/shards/pull/331), [#335](https://github.com/crystal-lang/shards/pull/335)
- Replace [minitest](https://github.com/ysbaddaden/minitest.cr) in favor of std-lib spec. [#334](https://github.com/crystal-lang/shards/pull/334)
- CI improvements and housekeeping. [#333](https://github.com/crystal-lang/shards/pull/333), [#317](https://github.com/crystal-lang/shards/pull/317), [#323](https://github.com/crystal-lang/shards/pull/323), [#328](https://github.com/crystal-lang/shards/pull/328)

## [0.9.0] (2019-06-13)

[0.9.0]: https://github.com/crystal-lang/shards/releases/0.9.0

### Fixes

- Allow resolving pre-release when installing git refs;
- Report all available versions (Git resolver);
- Don't prune everything in `lib` directory.

## [0.9.0.rc2] (2019-05-07)

[0.9.0.rc2]: https://github.com/crystal-lang/shards/releases/0.9.0.rc2

### Fixes

- Exit with non-zero status on dependency resolve error;
- Install dependency at HEAD when no version tags are defined;
- Install executables using `shard.yml` at commit (not version).

## [0.9.0.rc1] (2019-01-11)

[0.9.0.rc1]: https://github.com/crystal-lang/shards/releases/0.9.0.rc1

Breaking changes:
- Dependency solver was overhauled;
- Git tag refs that match a version number are now an actual version (i.e.
  `tag: v1.0.0` is converted to `version: 1.0.0`).

### Features

- Update specified shards only, trying to keep other shards to their locked
  version if possible;
- Add `--local` argument to use the cache as-is, allowing to skip git fetches
  when you know the cache is up-to-date;
- Add the *outdated* command to list dependencies that could be updated
  (matching constraints) as well as their latest version; including pre-release
  versions on demand.
- Add the *lock* command that behaves like the *install* and *update* commands
  but that only creates a lockfile, and doesn't install anything.

### Fixes

- Transitive dependencies are now available to all installed shards, allowing
  postinstall scripts to compile any Crystal application;
- Don't consider metadata when considering a pre-release version number.

## [0.9.0.beta] (2019-01-11)

[0.9.0.beta]: https://github.com/crystal-lang/shards/releases/0.9.0.beta

Breaking changes:
- A `shard.yml` spec is now required in libraries.
- Drop support for obsolete Projectfile.

### Features

- Experimental support for prereleases. Add a letter to a version number to
  declare a pre-release. For example `1.2.3.alpha` or `1.0.0-rc1`.
- Ignore semver metadata (+abc).

### Fixes

- Approximate operator used to match invalid version numbers (e.g. `~> 0.1.0`
  wrongly matched `0.10.0`).
- Unbalanced version numbers, such as `1.0.0` and `1.0.0.1` are now correctly
  ordered and compared as `1.0.0.1 > 1.0.0`.
- Force the 'v' prefix in version tags.
- `install -t` isn't supported on macOS.

## [0.8.1] (2018-06-17)

[0.8.1]: https://github.com/crystal-lang/shards/releases/0.8.1

### Fixes

- Git repositories cloned with v0.8.0 can't fetch new remote refs anymore,
  which totally broke the `update` command.
- The Path resolver incorrectly handled invalid symlinks.

## [0.8.0] (2018-06-05 [REVOKED])

[0.8.0]: https://github.com/crystal-lang/shards/releases/0.8.0

### Features

- Install shard executables inside project bin folder on shard install.
  See #126.

### Changes

- Global cache for cloned Git repositories, aside crystal cache
  (e.g. `~/.cache/shards`). Customizable with `SHARDS_CACHE_PATH`.
- Clone bare Git repositories instead of creating mirrors (fetch should be
  faster, and less space required on disk).
- Man pages are now in the `man` folder.
- Allow loose shard versioning, accepting semver-like versions and alternatives
  such as calver.

### Fixes

- Compatibility with Crystal 0.25.

## [0.7.2] (2017-11-16)

[0.7.2]: https://github.com/crystal-lang/shards/releases/0.7.2

### Features

- Version command to print-out the project's version, see #147

### Fixes

- Don't consider a Git refs to be a version number, see #169
- Use installed spec for executing scripts, see #143
- Don't expect `shard.lock` when `shard.yml` has no dependencies, see #145
- Compatibility with Crystal 0.24.0 (unreleased)
- Harmonize error messages
- Correct shard.yml parse error line:column reporting

## [0.7.1] (2016-11-24)

[0.7.1]: https://github.com/crystal-lang/shards/releases/0.7.1

### Fixes

- correctly updates or keeps dependencies, see #107, #141
- upgrades minitest dependency so test do run

## [0.7.0] (2016-11-18)

[0.7.0]: https://github.com/crystal-lang/shards/releases/0.7.0

### Features

- Build command for `targets` entry in SPEC
- New Crystal search path algorithm (see breaking changes below)
- Informational `crystal` entry in SPEC
- Informational `libraries` entry in SPEC
- Shorthand for gitlab.com dependencies

Breaking Changes:
- Dependencies are installed in the `lib` directory
- Dependencies are now fully installed, instead of merely the `src` folder
- `postinstall` scripts are now executed from the root of the dependency,
  not the `src` directory

### Fixes

- crash when dependency keys were unordered
- `tar` command usage on OpenBSD
- correctly report git errors
- the update command created a lockfile for empty dependencies

## [0.6.4] (2016-11-18)

[0.6.4]: https://github.com/crystal-lang/shards/releases/0.6.4

### Fixes

- Compatibility with Crystal 0.19.0

## [0.6.3] (2016-05-05)

[0.6.3]: https://github.com/crystal-lang/shards/releases/0.6.3

### Fixes

- Compatibility with Crystal > 0.15.0
- Relative paths for path dependencies, see #99

## [0.6.2] (2016-03-07)

[0.6.2]: https://github.com/crystal-lang/shards/releases/0.6.2

### Fixes

- Don't crash when git binary is missing.

## [0.6.1] (2016-02-16)

[0.6.1]: https://github.com/crystal-lang/shards/releases/0.6.1

### Fixes

- Compatibility with Crystal > 0.11.1

## [0.6.0] (2016-01-23)

[0.6.0]: https://github.com/crystal-lang/shards/releases/0.6.0

### Features

- prune command to remove extraneous libs
- init command to create an initial shard.yml

### Fixes

- print details when postinstall script fails, see #84
- path resolver didn't verify the path actually existed, see #77
- recursion when shard name doesn't match dependency name, see #72

## [0.5.4] (2015-12-23)

[0.5.4]: https://github.com/crystal-lang/shards/releases/0.5.4

### Fixes

- Compatibility with Crystal > 0.9.1

## [0.5.3] (2015-10-23)

[0.5.3]: https://github.com/crystal-lang/shards/releases/0.5.3

### Fixes

- Git resolver didn't install the locked commit when using branch, tag or
  commit or just failed to install the dependency, see #65 and #67

## [0.5.2] (2015-10-02)

[0.5.2]: https://github.com/crystal-lang/shards/releases/0.5.2

### Fixes

- compilation on Crystal 0.9.0

## [0.5.1] (2015-10-02)

[0.5.1]: https://github.com/crystal-lang/shards/releases/0.5.1

### Fixes

- always generate a `shard.yml` when installing legacy dependencies, see #60
- only create `libs` and `.shards` folders when required, see #61

## [0.5.0] (2015-09-28)

[0.5.0]: https://github.com/crystal-lang/shards/releases/0.5.0

Breaking Change:
- renamed `--no-colors` option as `--no-color` to match crystal

### Features

- nice error messages for invalid `shard.yml` files

### Enhancements

- upgraded to Crystal 0.8.0
- custom YAML parser for shard.yml compliant to the spec
- binary releases for OS X and Linux 32 bits

### Fixes

- install command fails to install dependencies on fresh projects
- check command breaks whenever a dependency is missing
- manager doesn't resolve dependencies of development dependencies recursively
- support for Git < 1.7.11 (eg: Ubuntu Precise and Debian Wheezy)
- don't generate lockfile for projects without dependencies
- don't fail when loading empty Projectfile

## [0.4.0] (2015-09-14)

[0.4.0]: https://github.com/crystal-lang/shards/releases/0.4.0

### Features

- lock resolved versions for indempotent installs across computers, see #27
- `--production` parameter to skip development dependencies
- postintall hook to run a command after installing a dependency, see #19

Breaking Changes:
- dropped support for custom dependency groups (but kept `development_dependencies`), see #27

### Fixes

- compatibility with Crystal 0.7.7

## [0.3.1] (2015-08-16)

[0.3.1]: https://github.com/crystal-lang/shards/releases/0.3.1

### Fixes

- don't install dependencies from optional groups recursively
- manager didn't install path dependencies anymore

## [0.3.0] (2015-08-03)

[0.3.0]: https://github.com/crystal-lang/shards/releases/0.3.0

### Features

- optional groups of dependencies, see #8
- generates default `shard.yml` from Git tags and `Projectfile` dependencies, see #6

### Fixes

- clone repository again when Git remote origin changes, see #4

## [0.2.0] (2015-06-03)

[0.2.0]: https://github.com/crystal-lang/shards/releases/0.2.0

### Fixes

- correctly accesses git versioned `shard.yml` files;
- correctly links/extracts the `src` folder as the `libs/<name>` folder for both
  Git and path resolvers.

## [0.1.0] (2015-05-23)

[0.1.0]: https://github.com/crystal-lang/shards/releases/0.1.0

Initial release.
