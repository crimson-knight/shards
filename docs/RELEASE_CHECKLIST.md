# Release checklist

1. Run the macOS workflows manually on the release commit (`gh workflow run ci.yml -R crimson-knight/shards --ref <release branch>` and `gh workflow run compatibility.yml -R crimson-knight/shards --ref <release branch>`, or Actions > CI and Actions > Compatibility > Run workflow) and wait for every macOS job to pass before tagging. A push to a `release/**` branch starts both as well. Pull requests and default-branch pushes skip macOS until our own macOS test VMs take over.
2. Edit `VERSION`, run `ruby scripts/version_references.rb write` to update `shard.yml`, then `ruby scripts/version_references.rb check`, and merge the release pull request into `alpha`.
3. Tag the merge commit and push the tag: `git tag vYYYY.MM.DD.N <merge commit>` and `git push origin vYYYY.MM.DD.N`. The tag push starts `.github/workflows/release.yml`, which builds and publishes the darwin-arm64 and linux-x86_64 binaries.
