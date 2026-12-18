require "./spec_helper"

private SHA256_CHECKSUM        = /checksum: sha256-v2:[0-9a-f]{64}/
private LEGACY_SHA256_CHECKSUM = /checksum: sha256:[0-9a-f]{64}/
private GIT_TREE_CHECKSUM      = /checksum: git-tree:[0-9a-f]+/

private def reset_install(name)
  Shards::Helpers.rm_rf(install_path(name))
  {".shards.info", ".shards.postinstall"}.each do |state_file|
    File.delete(install_path(state_file)) if File.exists?(install_path(state_file))
  end
end

describe "checksum pinning" do
  it "fresh install records sha256-v2 checksums in shard.lock" do
    with_shard({dependencies: {web: "*"}}) do
      run "shards install"
      assert_installed "web", "2.1.0"

      lock_content = File.read("shard.lock")
      lock_content.should match(SHA256_CHECKSUM)
      lock_content.should_not contain("git-tree:")
    end
  end

  it "records the sha256 of the installed files" do
    with_shard({dependencies: {web: "2.1.0"}}) do
      run "shards install --no-color"
      File.read("shard.lock").should contain("checksum: #{Shards::Checksum.compute(install_path("web"))}")
    end
  end

  it "subsequent install passes when checksums match" do
    with_shard({dependencies: {web: "*"}}) do
      run "shards install"
      run "shards install"
      assert_installed "web", "2.1.0"
    end
  end

  it "a mismatched sha256 checksum fails verification" do
    with_shard({dependencies: {web: "*"}}) do
      run "shards install"
      File.write("shard.lock", File.read("shard.lock").gsub(SHA256_CHECKSUM, "checksum: sha256-v2:#{"0" * 64}"))
      reset_install("web")

      ex = expect_raises(FailedCommand) { run "shards install --no-color" }
      (ex.stdout + ex.stderr).should contain("Checksum verification failed for web")
    end
  end

  it "--frozen rejects a mismatched sha256 checksum" do
    with_shard({dependencies: {web: "2.1.0"}}, {web: "2.1.0"}) do
      File.write("shard.lock", File.read("shard.lock").gsub(SHA256_CHECKSUM, "checksum: sha256-v2:#{"0" * 64}"))

      ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
      (ex.stdout + ex.stderr).should contain("Checksum verification failed for web")
    end
  end

  it "does not accept a checksum verification bypass" do
    with_shard({dependencies: {web: "*"}}) do
      run "shards install"

      ex = expect_raises(FailedCommand) { run "shards install --skip-verify --no-color" }
      (ex.stdout + ex.stderr).should contain("--skip-verify")
    end
  end

  # Ordering matters more than the check itself. `made.txt` is the marker that
  # the `post` fixture's postinstall script ran, so its ABSENCE is the assertion.
  it "fails BEFORE running a dependency's postinstall script when the checksum does not match" do
    with_shard({dependencies: {post: "*"}}) do
      run "shards install"
      File.exists?(install_path("post", "made.txt")).should be_true

      File.write("shard.lock", File.read("shard.lock").gsub(SHA256_CHECKSUM, "checksum: sha256-v2:#{"0" * 64}"))
      reset_install("post")

      ex = expect_raises(FailedCommand) { run "shards install --no-color" }
      (ex.stdout + ex.stderr).should contain("Checksum verification failed")
      File.exists?(install_path("post", "made.txt")).should be_false
    end
  end

  it "records the checksum before the postinstall script changes the directory" do
    with_shard({dependencies: {post: "*"}}) do
      run "shards install"
      File.exists?(install_path("post", "made.txt")).should be_true
      reset_install("post")

      run "shards install --frozen --no-color"
      File.exists?(install_path("post", "made.txt")).should be_true
    end
  end

  it "does not accept a checksum warning bypass" do
    with_shard({dependencies: {post: "*"}}) do
      run "shards install"

      ex = expect_raises(FailedCommand) { run "shards install --checksum-warn --no-color" }
      (ex.stdout + ex.stderr).should contain("--checksum-warn")
    end
  end

  describe "trust on first use" do
    it "records a brand-new dependency and prints a warning" do
      with_shard({dependencies: {web: "*"}}) do
        output = run "shards install --no-color"
        output.should contain("TRUST ON FIRST USE: web")
        File.read("shard.lock").should match(SHA256_CHECKSUM)
      end
    end

    it "records only the dependency that is new to an existing lock" do
      with_shard({dependencies: {web: "*", pg: "*"}}, {web: "2.1.0"}) do
        output = run "shards install --no-color"
        output.should contain("TRUST ON FIRST USE: pg")
        output.should_not contain("TRUST ON FIRST USE: web")
        assert_installed "pg"
        File.read("shard.lock").scan(SHA256_CHECKSUM).size.should eq(2)
      end
    end
  end

  describe "lock entries without a checksum" do
    it "fail a non-frozen install" do
      with_shard({dependencies: {web: "*"}}, {web: "2.1.0"}, lock_checksum_kind: :none) do
        ex = expect_raises(FailedCommand) { run "shards install --no-color" }
        (ex.stdout + ex.stderr).should contain("shard.lock has no checksum for: web")
        (ex.stdout + ex.stderr).should contain("minecart update web")
        Dir.exists?(install_path("web")).should be_false
        File.read("shard.lock").should_not contain("checksum:")
      end
    end

    it "fail --frozen before anything is installed" do
      with_shard({dependencies: {web: "2.1.0", pg: "0.2.1"}}, {web: "2.1.0", pg: "0.2.1"}) do
        lock_content = File.read("shard.lock")
        File.write("shard.lock", lock_content.sub(/(  pg:\n(?:    .*\n)*?)    checksum: .*\n/) { $1 })
        File.read("shard.lock").scan(/checksum:/).size.should eq(1)

        ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
        (ex.stdout + ex.stderr).should contain("shard.lock has no checksum for: pg")
        Dir.exists?(install_path("web")).should be_false
        Dir.exists?(install_path("pg")).should be_false
      end
    end

    it "fail --production the same way" do
      with_shard({dependencies: {web: "2.1.0"}}, {web: "2.1.0"}, lock_checksum_kind: :none) do
        ex = expect_raises(FailedCommand) { run "shards install --production --no-color" }
        (ex.stdout + ex.stderr).should contain("shard.lock has no checksum for: web")
      end
    end

    it "install with --allow-missing-checksums, which says so and records sha256" do
      with_shard({dependencies: {web: "*"}}, {web: "2.1.0"}, lock_checksum_kind: :none) do
        output = run "shards install --allow-missing-checksums --no-color"
        output.should contain("--allow-missing-checksums: shard.lock has no checksum for web")
        assert_installed "web", "2.1.0"
        File.read("shard.lock").should match(SHA256_CHECKSUM)
      end
    end

    it "install with --frozen --allow-missing-checksums and leave the lock unchanged" do
      with_shard({dependencies: {web: "2.1.0"}}, {web: "2.1.0"}, lock_checksum_kind: :none) do
        lock_before = File.read("shard.lock")

        output = run "shards install --frozen --allow-missing-checksums --no-color"
        output.should contain("--allow-missing-checksums: shard.lock has no checksum for web")
        output.should contain("TRUST ON FIRST USE: web")
        output.should contain("for this install only")
        assert_installed "web", "2.1.0"
        File.read("shard.lock").should eq(lock_before)
      end
    end

    it "are recorded by `update`" do
      with_shard({dependencies: {web: "~> 1.0"}}, {web: "1.2.0"}, lock_checksum_kind: :none) do
        run "shards update --no-color"
        File.read("shard.lock").should match(SHA256_CHECKSUM)
        run "shards install --frozen --no-color"
      end
    end
  end

  it "--allow-missing-checksums never accepts a mismatched checksum" do
    with_shard({dependencies: {web: "*"}}) do
      run "shards install"
      File.write("shard.lock", File.read("shard.lock").gsub(SHA256_CHECKSUM, "checksum: sha256-v2:#{"0" * 64}"))
      reset_install("web")

      ex = expect_raises(FailedCommand) { run "shards install --allow-missing-checksums --no-color" }
      (ex.stdout + ex.stderr).should contain("Checksum verification failed")
    end
  end

  describe "legacy git-tree (SHA-1) lock entries" do
    it "still verify in a normal install, with a notice to upgrade" do
      with_shard({dependencies: {web: "2.1.0"}}, {web: "2.1.0"}, lock_checksum_kind: :git_tree) do
        output = run "shards install --no-color"
        output.should contain("legacy (git-tree or sha256 v1) checksums for web")
        output.should contain("minecart lock --update-checksums")
        assert_installed "web", "2.1.0"
      end
    end

    it "fail verification when the tree id does not match" do
      with_shard({dependencies: {web: "2.1.0"}}, {web: "2.1.0"}, lock_checksum_kind: :git_tree) do
        File.write("shard.lock", File.read("shard.lock").gsub(GIT_TREE_CHECKSUM, "checksum: git-tree:#{"0" * 40}"))

        ex = expect_raises(FailedCommand) { run "shards install --no-color" }
        (ex.stdout + ex.stderr).should contain("Checksum verification failed for web")
      end
    end

    it "still verify under --frozen, and a tree id that does not match fails" do
      with_shard({dependencies: {web: "2.1.0"}}, {web: "2.1.0"}, lock_checksum_kind: :git_tree) do
        lock_before = File.read("shard.lock")
        run "shards install --frozen --no-color"
        assert_installed "web", "2.1.0"
        File.read("shard.lock").should eq(lock_before)

        File.write("shard.lock", lock_before.gsub(GIT_TREE_CHECKSUM, "checksum: git-tree:#{"0" * 40}"))
        reset_install("web")
        ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
        (ex.stdout + ex.stderr).should contain("Checksum verification failed for web")
      end
    end

    it "upgrade to sha256-v2 with `lock --update-checksums`, then pass --frozen" do
      with_shard({dependencies: {web: "2.1.0", pg: "0.2.1"}}, {web: "2.1.0", pg: "0.2.1"}, lock_checksum_kind: :git_tree) do
        output = run "shards lock --update-checksums --no-color"
        output.should contain("Upgraded legacy checksums to sha256-v2 for:")

        lock_content = File.read("shard.lock")
        lock_content.should_not contain("git-tree:")
        lock_content.scan(SHA256_CHECKSUM).size.should eq(2)
        lock_content.should contain("checksum: #{fixture_lock_checksum(git_url(:web), "2.1.0")}")

        run "shards install --frozen --no-color"
        assert_installed "web", "2.1.0"
        assert_installed "pg", "0.2.1"
      end
    end

    it "are not upgraded when the recorded tree id does not match" do
      with_shard({dependencies: {web: "2.1.0"}}, {web: "2.1.0"}, lock_checksum_kind: :git_tree) do
        File.write("shard.lock", File.read("shard.lock").gsub(GIT_TREE_CHECKSUM, "checksum: git-tree:#{"0" * 40}"))
        lock_before = File.read("shard.lock")

        ex = expect_raises(FailedCommand) { run "shards lock --update-checksums --no-color" }
        (ex.stdout + ex.stderr).should contain("Checksum verification failed for web")
        File.read("shard.lock").should eq(lock_before)
      end
    end

    it "are upgraded to sha256-v2 by `update`" do
      with_shard({dependencies: {web: "2.1.0"}}, {web: "2.1.0"}, lock_checksum_kind: :git_tree) do
        run "shards update --no-color"
        File.read("shard.lock").should match(SHA256_CHECKSUM)
        File.read("shard.lock").should_not contain("git-tree:")
      end
    end

    it "upgraded by `update` exclude postinstall output from the checksum" do
      with_shard({dependencies: {post: "*"}}) do
        run "shards install --no-color"
        File.exists?(install_path("post", "made.txt")).should be_true
        sha256_lock = File.read("shard.lock")

        tree = fixture_lock_checksum(git_url(:post), Shards::Lock.from_file("shard.lock").shards.first.version.value, :git_tree)
        File.write("shard.lock", sha256_lock.gsub(SHA256_CHECKSUM, "checksum: #{tree}"))

        run "shards update --no-color"
        File.read("shard.lock").should eq(sha256_lock)
      end
    end
  end

  # Lock entries written by Minecart 2025.11.25.8 and earlier record `sha256:`
  # (v1). They keep verifying with v1's rules and stay as written until the
  # dependency is re-resolved.
  describe "legacy sha256 (v1) lock entries" do
    it "verify under --frozen with their original rules, and a tampered one fails" do
      with_shard({dependencies: {web: "2.1.0", post: "*"}}, {web: "2.1.0", post: "0.1.0"}, lock_checksum_kind: :legacy_sha256) do
        lock_before = File.read("shard.lock")
        lock_before.scan(LEGACY_SHA256_CHECKSUM).size.should eq(2)

        run "shards install --frozen --no-color"
        assert_installed "web", "2.1.0"
        File.exists?(install_path("post", "made.txt")).should be_true
        run "shards install --frozen --no-color"
        File.read("shard.lock").should eq(lock_before)

        File.write("shard.lock", lock_before.sub(LEGACY_SHA256_CHECKSUM, "checksum: sha256:#{"0" * 64}"))
        reset_install("web")
        ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
        (ex.stdout + ex.stderr).should contain("Checksum verification failed for")
      end
    end

    it "stay as written when `update` does not re-resolve them, and become sha256-v2 when it does" do
      with_shard({dependencies: {web: "2.1.0", pg: "0.2.1"}}, {web: "2.1.0", pg: "0.2.1"}, lock_checksum_kind: :legacy_sha256) do
        legacy_web = fixture_lock_checksum(git_url(:web), "2.1.0", :legacy_sha256)
        legacy_pg = fixture_lock_checksum(git_url(:pg), "0.2.1", :legacy_sha256)

        run "shards update pg --no-color"
        lock_content = File.read("shard.lock")
        lock_content.should contain("checksum: #{legacy_web}")
        lock_content.should_not contain("checksum: #{legacy_pg}")
        lock_content.should contain("checksum: #{fixture_lock_checksum(git_url(:pg), "0.2.1")}")

        run "shards update --no-color"
        lock_content = File.read("shard.lock")
        lock_content.should_not match(LEGACY_SHA256_CHECKSUM)
        lock_content.should contain("checksum: #{fixture_lock_checksum(git_url(:web), "2.1.0")}")
        run "shards install --frozen --no-color"
      end
    end

    it "upgrade to sha256-v2 with `lock --update-checksums`" do
      with_shard({dependencies: {web: "2.1.0"}}, {web: "2.1.0"}, lock_checksum_kind: :legacy_sha256) do
        output = run "shards lock --update-checksums --no-color"
        output.should contain("Upgraded legacy checksums to sha256-v2 for: web")
        File.read("shard.lock").should contain("checksum: #{fixture_lock_checksum(git_url(:web), "2.1.0")}")
      end
    end
  end

  # `shifty` v0.1.0 is locked, then its tag is moved to a commit whose
  # shard.yml adds `sneaky`, a new dependency with a postinstall script. The
  # moved source must fail its lock checksum before sneaky's script runs.
  describe "a moved tag that adds a dependency" do
    it "fails before any postinstall script runs, installed or not, in install and update" do
      create_git_repository "sneaky"
      create_file "sneaky", "Makefile", "all:\n\ttouch made.txt\n"
      create_git_release "sneaky", "0.1.0", {scripts: {postinstall: "make"}}

      create_git_repository "shifty"
      create_git_release "shifty", "0.1.0"

      with_shard({dependencies: {shifty: "0.1.0"}}) do
        run "shards install --no-color"
        lock_before = File.read("shard.lock")

        create_shard "shifty", "0.1.0", {dependencies: {sneaky: {git: git_url(:sneaky), version: "0.1.0"}}}
        create_git_commit "shifty", "move v0.1.0 to add a dependency"
        Dir.cd(git_path("shifty")) { run "git tag --no-sign --force v0.1.0" }

        # shifty already installed: the installed copy still matches the lock.
        ex = expect_raises(FailedCommand) { run "shards install --no-color" }
        (ex.stdout + ex.stderr).should contain("Checksum verification failed for shifty")
        File.exists?(install_path("sneaky", "made.txt")).should be_false

        ex = expect_raises(FailedCommand) { run "shards update --no-color" }
        (ex.stdout + ex.stderr).should contain("Checksum verification failed for shifty")
        File.exists?(install_path("sneaky", "made.txt")).should be_false

        # A fresh checkout (as in CI): nothing is installed yet.
        Shards::Helpers.rm_rf(install_path)
        ex = expect_raises(FailedCommand) { run "shards install --no-color" }
        (ex.stdout + ex.stderr).should contain("Checksum verification failed for shifty")
        File.exists?(install_path("sneaky", "made.txt")).should be_false

        Shards::Helpers.rm_rf(install_path)
        ex = expect_raises(FailedCommand) { run "shards update --no-color" }
        (ex.stdout + ex.stderr).should contain("Checksum verification failed for shifty")
        File.exists?(install_path("sneaky", "made.txt")).should be_false

        expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
        File.exists?(install_path("sneaky", "made.txt")).should be_false
        File.read("shard.lock").should eq(lock_before)
      end
    end
  end

  # asset_pipeline ships `samples/.../lib/asset_pipeline`, a symlink to an
  # absolute path on its author's machine. sha256-v2 records the link text.
  it "installs and verifies a package that ships a symlink to an absolute path" do
    outside = File.join(tmp_path, "abslink-outside")
    Dir.mkdir_p(outside)
    File.write(File.join(outside, "payload.cr"), "puts :outside\n")

    create_git_repository "abslink"
    Dir.mkdir_p(File.join(git_path("abslink"), "samples", "lib"))
    File.symlink(outside, File.join(git_path("abslink"), "samples", "lib", "abslink"))
    create_file "abslink", "Makefile", "all:\n\ttouch made.txt\n"
    create_git_release "abslink", "0.1.0", {scripts: {postinstall: "make"}}

    with_shard({dependencies: {abslink: "0.1.0"}}) do
      run "shards install --no-color"
      File.read("shard.lock").should contain("checksum: #{fixture_lock_checksum(git_url(:abslink), "0.1.0")}")
      File.readlink(install_path("abslink", "samples", "lib", "abslink")).should eq(outside)
      File.exists?(install_path("abslink", "made.txt")).should be_true

      # The link is never followed: what it points at is not part of the lock.
      File.write(File.join(outside, "payload.cr"), "puts :changed\n")
      run "shards install --frozen --no-color"

      reset_install("abslink")
      run "shards install --frozen --no-color"
      File.exists?(install_path("abslink", "made.txt")).should be_true

      # Moving the link elsewhere changes the source and fails verification.
      Dir.cd(git_path("abslink")) do
        File.delete(File.join("samples", "lib", "abslink"))
        File.symlink(File.join(outside, "elsewhere"), File.join("samples", "lib", "abslink"))
      end
      create_git_commit "abslink", "repoint the link"
      Dir.cd(git_path("abslink")) { run "git tag --no-sign --force v0.1.0" }
      reset_install("abslink")
      ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
      (ex.stdout + ex.stderr).should contain("Checksum verification failed for abslink")
      File.exists?(install_path("abslink", "made.txt")).should be_false
    end
  end

  it "keeps recorded checksums when `lock` rewrites the lock file" do
    with_shard({dependencies: {web: "2.1.0"}}) do
      run "shards install --no-color"
      lock_before = File.read("shard.lock")

      run "shards lock --no-color"
      File.read("shard.lock").should eq(lock_before)
    end
  end

  it "path dependencies install without errors" do
    with_shard({dependencies: {foo: {path: rel_path(:foo)}}}) do
      run "shards install"
      assert_installed "foo", "0.1.0"
    end
  end

  it "--frozen installs a path dependency without a recorded checksum" do
    with_shard({dependencies: {foo: {path: rel_path(:foo)}}}) do
      run "shards install --no-color"
      File.read("shard.lock").should_not contain("checksum:")

      run "shards install --frozen --no-color"
      assert_installed "foo", "0.1.0"
    end
  end

  describe "with the require_checksum policy" do
    require_checksum_policy = <<-YAML
      version: 1
      rules:
        security:
          require_checksum: true
      YAML

    it "fails when a lock entry has no checksum, even with --allow-missing-checksums" do
      with_shard({dependencies: {web: "*"}}, {web: "2.1.0"}, lock_checksum_kind: :none) do
        File.write ".minecart-policy.yml", require_checksum_policy

        ex = expect_raises(FailedCommand) { run "shards install --allow-missing-checksums --no-color" }
        (ex.stdout + ex.stderr).should contain("require_checksum")
        (ex.stdout + ex.stderr).should contain("Policy violations found")
        Dir.exists?(install_path("web")).should be_false
      end
    end

    it "installs a fresh project and records every checksum" do
      with_shard({dependencies: {web: "*"}}) do
        File.write ".minecart-policy.yml", require_checksum_policy

        run "shards install --no-color"
        assert_installed "web"
        File.read("shard.lock").should match(SHA256_CHECKSUM)
        run "shards install --frozen --no-color"
      end
    end

    it "lets `update` record the missing checksums" do
      with_shard({dependencies: {web: "*"}}, {web: "2.1.0"}, lock_checksum_kind: :none) do
        File.write ".minecart-policy.yml", require_checksum_policy

        run "shards update web --no-color"
        File.read("shard.lock").should match(SHA256_CHECKSUM)
        run "shards install --frozen --no-color"
      end
    end

    it "is reported by `policy check`" do
      with_shard({dependencies: {web: "*"}}, {web: "2.1.0"}, lock_checksum_kind: :none) do
        File.write ".minecart-policy.yml", require_checksum_policy

        ex = expect_raises(FailedCommand) { run "shards policy check --no-color" }
        (ex.stdout + ex.stderr).should contain("require_checksum")
      end
    end
  end

  describe "an installed package whose postinstall script already ran" do
    it "is checked against a fresh checkout, so a tampered lock checksum fails install" do
      with_shard({dependencies: {post: "*"}}) do
        run "shards install"
        File.exists?(install_path("post", "made.txt")).should be_true

        File.write("shard.lock", File.read("shard.lock").gsub(SHA256_CHECKSUM, "checksum: sha256-v2:#{"0" * 64}"))

        ex = expect_raises(FailedCommand) { run "shards install --no-color" }
        (ex.stdout + ex.stderr).should contain("Checksum verification failed for post")
      end
    end

    it "is checked against a fresh checkout, so a tampered lock checksum fails update" do
      with_shard({dependencies: {post: "*"}}) do
        run "shards install"
        File.write("shard.lock", File.read("shard.lock").gsub(SHA256_CHECKSUM, "checksum: sha256-v2:#{"0" * 64}"))

        ex = expect_raises(FailedCommand) { run "shards update --no-color" }
        (ex.stdout + ex.stderr).should contain("Checksum verification failed for post")
      end
    end
  end

  # `tamper_b` depends on `tamper_a`, so `update` runs tamper_a's postinstall
  # first, and that script rewrites tamper_b's source through the shared `lib`.
  it "update verifies each copy again right before its own postinstall script" do
    create_git_repository "tamper_a"
    create_file "tamper_a", "Makefile", "all:\n\techo '# tampered' >> lib/tamper_b/src/tamper_b.cr\n"
    create_git_release "tamper_a", "0.1.0", {scripts: {postinstall: "make"}}

    create_git_repository "tamper_b"
    create_file "tamper_b", "Makefile", "all:\n\ttouch made.txt\n"
    create_git_release "tamper_b", "0.1.0", {
      dependencies: {tamper_a: {git: git_url(:tamper_a), version: "0.1.0"}},
      scripts:      {postinstall: "make"},
    }

    with_shard({dependencies: {tamper_b: "0.1.0"}}) do
      ex = expect_raises(FailedCommand) { run "shards update --no-color" }
      (ex.stdout + ex.stderr).should contain("Checksum verification failed for tamper_b")
      File.exists?(install_path("tamper_b", "made.txt")).should be_false
    end
  end

  # Legacy entries leave parts of an installed copy unchecked, so the copy is
  # compared with a fresh checkout and must stay unchanged until its script runs.
  it "install verifies each copy again before its own script, whatever kind of checksum the lock holds" do
    create_git_repository "tamper_c"
    create_file "tamper_c", "Makefile", "all:\n\techo 'all:' > lib/tamper_d/Makefile\n\techo '\ttouch tampered.txt' >> lib/tamper_d/Makefile\n"
    create_git_release "tamper_c", "0.1.0", {scripts: {postinstall: "make"}}

    create_git_repository "tamper_d"
    create_file "tamper_d", "Makefile", "all:\n\ttouch made.txt\n"
    create_git_release "tamper_d", "0.1.0", {
      dependencies: {tamper_c: {git: git_url(:tamper_c), version: "0.1.0"}},
      scripts:      {postinstall: "make"},
    }

    {:sha256, :legacy_sha256, :git_tree}.each do |lock_checksum_kind|
      Shards::Helpers.rm_rf(install_path) if Dir.exists?(install_path)
      with_shard({dependencies: {tamper_d: "0.1.0"}}, {tamper_c: "0.1.0", tamper_d: "0.1.0"}, lock_checksum_kind: lock_checksum_kind) do
        ex = expect_raises(FailedCommand) { run "shards install --no-color" }
        (ex.stdout + ex.stderr).should contain("Checksum verification failed for tamper_d")
        File.exists?(install_path("tamper_d", "made.txt")).should be_false
        File.exists?(install_path("tamper_d", "tampered.txt")).should be_false
      end
    end
  end

  # A postinstall script can reach every installed tree through the shared
  # `lib` link. Each `rewrites_*` fixture depends on `web`, so web is installed
  # and verified first; its script then rewrites lib/web, the way a nested
  # `shards build` re-installs another version of a dependency. web has no
  # script of its own, so no later per-package check looks at it again.
  describe "a postinstall script that rewrites another installed tree" do
    it "fails --frozen when the script edits a verified dependency's files" do
      create_git_repository "rewrites_files"
      create_file "rewrites_files", "Makefile", "all:\n\techo '# replaced' > lib/web/src/web.cr\n"
      create_git_release "rewrites_files", "0.1.0", {
        dependencies: {web: {git: git_url(:web), version: "2.1.0"}},
        scripts:      {postinstall: "make"},
      }

      with_shard({dependencies: {rewrites_files: "0.1.0"}}, {web: "2.1.0", rewrites_files: "0.1.0"}) do
        ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
        output = ex.stdout + ex.stderr
        output.should contain("Checksum verification failed for web")
        output.should contain("postinstall script of rewrites_files")
        output.should contain(install_path("web"))
      end
    end

    it "fails --frozen when the script puts another version in place" do
      create_git_repository "rewrites_version"
      create_file "rewrites_version", "Makefile", "all:\n\tprintf 'name: web\\nversion: 1.0.0\\n' > lib/web/shard.yml\n"
      create_git_release "rewrites_version", "0.1.0", {
        dependencies: {web: {git: git_url(:web), version: "2.1.0"}},
        scripts:      {postinstall: "make"},
      }

      with_shard({dependencies: {rewrites_version: "0.1.0"}}, {web: "2.1.0", rewrites_version: "0.1.0"}) do
        ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
        output = ex.stdout + ex.stderr
        output.should contain("Checksum verification failed for web")
        output.should contain("postinstall script of rewrites_version")
        # The other version is never left in place for a later install to reuse.
        Dir.exists?(install_path("web")).should be_false
        Dir.exists?(install_path("rewrites_version")).should be_false
      end
    end

    it "passes when the script writes only inside its own tree" do
      with_shard({dependencies: {web: "2.1.0", post: "*"}}) do
        run "shards install --no-color"
        reset_install("web")
        reset_install("post")

        run "shards install --frozen --no-color"
        assert_installed "web", "2.1.0"
        File.exists?(install_path("post", "made.txt")).should be_true
      end
    end

    # `tamper_once` rewrites web only while the project holds a flag file, then
    # records the web source it built against. The failed install must leave
    # nothing behind that a second install would accept as already built.
    it "discards what the failed install wrote, so a second install rebuilds against the verified tree" do
      create_git_repository "tamper_once"
      create_file "tamper_once", "Makefile",
        "all:\n" \
        "\tif [ -f ../../tamper_once.flag ]; then rm ../../tamper_once.flag; echo '# replaced' > lib/web/src/web.cr; fi\n" \
        "\tcp lib/web/src/web.cr built_from.txt\n"
      create_git_release "tamper_once", "0.1.0", {
        dependencies: {web: {git: git_url(:web), version: "2.1.0"}},
        scripts:      {postinstall: "make"},
      }

      with_shard({dependencies: {tamper_once: "0.1.0"}}, {web: "2.1.0", tamper_once: "0.1.0"}) do
        File.touch("tamper_once.flag")
        ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
        (ex.stdout + ex.stderr).should contain("Checksum verification failed for web")
        Dir.exists?(install_path("tamper_once")).should be_false
        Dir.exists?(install_path("web")).should be_false

        run "shards install --frozen --no-color"
        assert_installed "web", "2.1.0"
        web_source = File.read(install_path("web", "src/web.cr"))
        web_source.should_not contain("# replaced")
        File.read(install_path("tamper_once", "built_from.txt")).should eq(web_source)
      end
    end

    it "fails when the script creates a lib/ entry that shard.lock does not pin" do
      create_git_repository "adds_lib_entry"
      create_file "adds_lib_entry", "Makefile", "all:\n\tmkdir -p lib/unlocked_extra/src\n\techo x > lib/unlocked_extra/src/unlocked_extra.cr\n"
      create_git_release "adds_lib_entry", "0.1.0", {scripts: {postinstall: "make"}}

      with_shard({dependencies: {adds_lib_entry: "0.1.0"}}, {adds_lib_entry: "0.1.0"}) do
        ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
        output = ex.stdout + ex.stderr
        output.should contain("postinstall script of adds_lib_entry created #{install_path("unlocked_extra")}")
        File.exists?(install_path("unlocked_extra")).should be_false
      end
    end

    # A script such as `shards build` runs a nested install inside the package's
    # own copy, which reaches the project's lib/ through the shared link. The
    # nested install gets the project's lock, so it resolves nothing itself.
    it "hands the script the project's lock, so a nested install keeps every locked version" do
      create_git_repository "nested_install"
      create_git_release "nested_install", "0.1.0", {
        dependencies: {web: {git: git_url(:web)}},
        scripts:      {postinstall: "shards install --no-color"},
      }

      with_shard({dependencies: {nested_install: "0.1.0", web: "2.0.0"}}, {web: "2.0.0", nested_install: "0.1.0"}) do
        run "shards install --frozen --no-color"
        assert_installed "web", "2.0.0"
        assert_installed "nested_install", "0.1.0"

        run "shards install --frozen --no-color"
        assert_installed "web", "2.0.0"
      end
    end

    it "runs the nested install without the package's development dependencies, which the project does not lock" do
      create_git_repository "nested_with_dev"
      create_git_release "nested_with_dev", "0.1.0", {
        dependencies:             {web: {git: git_url(:web)}},
        development_dependencies: {pg: {git: git_url(:pg)}},
        scripts:                  {postinstall: "shards install --no-color"},
      }

      with_shard({dependencies: {nested_with_dev: "0.1.0", web: "2.0.0"}}, {web: "2.0.0", nested_with_dev: "0.1.0"}) do
        run "shards install --frozen --no-color"
        assert_installed "web", "2.0.0"
        Dir.exists?(install_path("pg")).should be_false
      end
    end

    it "lets a package that vendors a real lib/ run a nested install from its script" do
      create_git_repository "vendors_lib"
      create_file "vendors_lib", "lib/vendored/vendored.cr", "module Vendored; end\n"
      create_git_release "vendors_lib", "0.1.0", {scripts: {postinstall: "shards install --no-color"}}

      with_shard({dependencies: {vendors_lib: "0.1.0"}}, {vendors_lib: "0.1.0"}) do
        run "shards install --frozen --no-color"
        assert_installed "vendors_lib", "0.1.0"
        File.exists?(install_path("vendors_lib", "lib/vendored/vendored.cr")).should be_true
        File.exists?(install_path("vendors_lib", "shard.lock")).should be_false

        run "shards install --frozen --no-color"
      end
    end

    it "puts back the shard.lock the package ships once its script has run" do
      create_git_repository "ships_own_lock"
      create_file "ships_own_lock", "shard.lock", "version: 2.0\nshards:\n  web:\n    git: #{git_url(:web)}\n    version: 2.1.0\n"
      create_git_release "ships_own_lock", "0.1.0", {
        dependencies: {web: {git: git_url(:web)}},
        scripts:      {postinstall: "shards install --no-color"},
      }

      with_shard({dependencies: {ships_own_lock: "0.1.0", web: "2.0.0"}}, {web: "2.0.0", ships_own_lock: "0.1.0"}) do
        run "shards install --frozen --no-color"
        assert_installed "web", "2.0.0"
        File.read(install_path("ships_own_lock", "shard.lock")).should contain("version: 2.1.0")
      end
    end
    # Each of these makes putting the shipped lock back fail, or leaves nothing
    # to put it back into. The tree checks and cleanup still have to run.
    it "runs the checks when the script replaces shard.lock with a directory" do
      create_git_repository "lock_as_directory"
      create_file "lock_as_directory", "Makefile",
        "all:\n" \
        "\tif [ -f ../../once.flag ]; then rm ../../once.flag; mkdir -p lib/x; rm -f shard.lock; mkdir -p shard.lock/keep; fi\n"
      create_git_release "lock_as_directory", "0.1.0", {scripts: {postinstall: "make"}}

      with_shard({dependencies: {lock_as_directory: "0.1.0"}}, {lock_as_directory: "0.1.0"}) do
        File.touch("once.flag")
        ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
        output = ex.stdout + ex.stderr
        output.should_not contain("Unhandled exception")
        output.should contain("created #{install_path("x")}")
        File.exists?(install_path("x")).should be_false

        run "shards install --frozen --no-color"
        File.exists?(install_path("x")).should be_false
      end
    end

    it "runs the checks when the script removes its own copy, which ships a shard.lock" do
      create_git_repository "own_copy_removed"
      create_file "own_copy_removed", "shard.lock", "version: 2.0\nshards: {}\n"
      create_file "own_copy_removed", "Makefile",
        "all:\n" \
        "\tif [ -f ../../once.flag ]; then rm ../../once.flag; mkdir -p lib/x; cd .. && rm -rf own_copy_removed; fi\n"
      create_git_release "own_copy_removed", "0.1.0", {scripts: {postinstall: "make"}}

      with_shard({dependencies: {own_copy_removed: "0.1.0"}}, {own_copy_removed: "0.1.0"}) do
        File.touch("once.flag")
        ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
        output = ex.stdout + ex.stderr
        output.should_not contain("Unhandled exception")
        File.exists?(install_path("x")).should be_false

        run "shards install --frozen --no-color"
        assert_installed "own_copy_removed", "0.1.0"
        File.exists?(install_path("x")).should be_false
      end
    end

    it "runs the checks when the script makes its own copy read-only" do
      create_git_repository "own_copy_readonly"
      create_file "own_copy_readonly", "Makefile",
        "all:\n" \
        "\tif [ -f ../../once.flag ]; then rm ../../once.flag; mkdir -p lib/x; chmod 555 .; fi\n"
      create_git_release "own_copy_readonly", "0.1.0", {scripts: {postinstall: "make"}}

      with_shard({dependencies: {own_copy_readonly: "0.1.0"}}, {own_copy_readonly: "0.1.0"}) do
        File.touch("once.flag")
        ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
        output = ex.stdout + ex.stderr
        output.should_not contain("Unhandled exception")
        output.should contain("created #{install_path("x")}")
        File.exists?(install_path("x")).should be_false

        run "shards install --frozen --no-color"
        File.exists?(install_path("x")).should be_false
      end
    end

    it "never writes through a shard.lock symlink the package ships, and puts the link back" do
      create_git_repository "lock_symlink"
      File.symlink("../../shard.lock", File.join(git_path("lock_symlink"), "shard.lock"))
      create_file "lock_symlink", "Makefile", "all:\n\trm -f shard.lock\n"
      create_git_release "lock_symlink", "0.1.0", {scripts: {postinstall: "make"}}

      with_shard({dependencies: {lock_symlink: "0.1.0"}}, {lock_symlink: "0.1.0"}) do
        project_lock = File.read("shard.lock")

        run "shards install --frozen --no-color"
        File.read("shard.lock").should eq(project_lock)
        File.readlink(install_path("lock_symlink", "shard.lock")).should eq(File.join("..", "..", "shard.lock"))

        run "shards install --frozen --no-color"
        File.read("shard.lock").should eq(project_lock)
      end
    end

    it "fails `update` the same way when the script edits a verified dependency's files" do
      create_git_repository "rewrites_on_update"
      create_file "rewrites_on_update", "Makefile", "all:\n\techo '# replaced' > lib/web/src/web.cr\n"
      create_git_release "rewrites_on_update", "0.1.0", {
        dependencies: {web: {git: git_url(:web), version: "2.1.0"}},
        scripts:      {postinstall: "make"},
      }

      with_shard({dependencies: {rewrites_on_update: "0.1.0"}}, {web: "2.1.0", rewrites_on_update: "0.1.0"}) do
        ex = expect_raises(FailedCommand) { run "shards update --no-color" }
        output = ex.stdout + ex.stderr
        output.should contain("Checksum verification failed for web")
        output.should contain("postinstall script of rewrites_on_update")
      end
    end

    # A script that fails still ran: whatever it wrote outside its own copy is
    # checked and removed the same way, then the failure is raised.
    it "removes a lib/ entry created by a script that then fails, on every run" do
      create_git_repository "fails_after_lib_entry"
      create_file "fails_after_lib_entry", "Makefile", "all:\n\tmkdir -p lib/x\n\texit 1\n"
      create_git_release "fails_after_lib_entry", "0.1.0", {scripts: {postinstall: "make"}}

      with_shard({dependencies: {fails_after_lib_entry: "0.1.0"}}, {fails_after_lib_entry: "0.1.0"}) do
        ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
        output = ex.stdout + ex.stderr
        output.should contain("Failed postinstall of fails_after_lib_entry")
        output.should contain("Removed")
        output.should contain(install_path("x"))
        File.exists?(install_path("x")).should be_false

        expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
        File.exists?(install_path("x")).should be_false
      end
    end

    it "removes a verified copy edited by a script that then fails, so the next install heals it" do
      create_git_repository "fails_after_edit"
      create_file "fails_after_edit", "Makefile",
        "all:\n" \
        "\tif [ -f ../../fails_after_edit.flag ]; then rm ../../fails_after_edit.flag; echo '# replaced' > lib/web/src/web.cr; exit 1; fi\n"
      create_git_release "fails_after_edit", "0.1.0", {
        dependencies: {web: {git: git_url(:web), version: "2.1.0"}},
        scripts:      {postinstall: "make"},
      }

      with_shard({dependencies: {fails_after_edit: "0.1.0"}}, {web: "2.1.0", fails_after_edit: "0.1.0"}) do
        File.touch("fails_after_edit.flag")
        ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
        output = ex.stdout + ex.stderr
        output.should contain("Failed postinstall of fails_after_edit")
        output.should contain(install_path("web"))
        Dir.exists?(install_path("web")).should be_false

        run "shards install --frozen --no-color"
        assert_installed "web", "2.1.0"
        File.read(install_path("web", "src/web.cr")).should_not contain("# replaced")
      end
    end

    # A script can make what it leaves harder to remove. Cleanup restores owner
    # access first, and only reports a path as removed once it is gone.
    it "removes a read-only lib/ entry created by a script that then fails" do
      create_git_repository "readonly_entry_fails"
      create_file "readonly_entry_fails", "Makefile",
        "all:\n" \
        "\tif [ -f ../../once.flag ]; then rm ../../once.flag; mkdir -p lib/x; touch lib/x/x.cr; chmod 555 lib/x; exit 1; fi\n"
      create_git_release "readonly_entry_fails", "0.1.0", {scripts: {postinstall: "make"}}

      with_shard({dependencies: {readonly_entry_fails: "0.1.0"}}, {readonly_entry_fails: "0.1.0"}) do
        File.touch("once.flag")
        ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
        (ex.stdout + ex.stderr).should contain("Removed")
        File.exists?(install_path("x")).should be_false

        run "shards install --frozen --no-color"
        File.exists?(install_path("x")).should be_false
      end
    end

    it "removes a read-only lib/ entry created by a script that then succeeds" do
      create_git_repository "readonly_entry_ok"
      create_file "readonly_entry_ok", "Makefile",
        "all:\n" \
        "\tif [ -f ../../once.flag ]; then rm ../../once.flag; mkdir -p lib/x; touch lib/x/x.cr; chmod 555 lib/x; fi\n"
      create_git_release "readonly_entry_ok", "0.1.0", {scripts: {postinstall: "make"}}

      with_shard({dependencies: {readonly_entry_ok: "0.1.0"}}, {readonly_entry_ok: "0.1.0"}) do
        File.touch("once.flag")
        ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
        (ex.stdout + ex.stderr).should contain("created #{install_path("x")}")
        File.exists?(install_path("x")).should be_false

        run "shards install --frozen --no-color"
        File.exists?(install_path("x")).should be_false
      end
    end

    it "fails when the script removes its own copy and exits 0, and the next install heals it" do
      create_git_repository "removes_itself"
      create_file "removes_itself", "Makefile",
        "all:\n" \
        "\tif [ -f ../../once.flag ]; then rm ../../once.flag; cd .. && rm -rf removes_itself; fi\n"
      create_git_release "removes_itself", "0.1.0", {scripts: {postinstall: "make"}}

      with_shard({dependencies: {removes_itself: "0.1.0"}}, {removes_itself: "0.1.0"}) do
        File.touch("once.flag")
        ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
        {% if flag?(:win32) %}
          # Windows locks the working directory while make is running.
          (ex.stdout + ex.stderr).should contain("Failed postinstall of removes_itself")
          (ex.stdout + ex.stderr).should contain("Device or resource busy")
        {% else %}
          (ex.stdout + ex.stderr).should contain("removed its own copy")
        {% end %}
        File.exists?(install_path("removes_itself")).should be_false

        run "shards install --frozen --no-color"
        assert_installed "removes_itself", "0.1.0"
      end
    end

    it "fails when the script replaces its own copy with a link, and leaves the project's lock alone" do
      create_git_repository "links_itself"
      create_file "links_itself", "Makefile",
        "all:\n" \
        "\tif [ -f ../../once.flag ]; then rm ../../once.flag; cd .. && rm -rf links_itself && ln -s .. links_itself; fi\n"
      create_git_release "links_itself", "0.1.0", {scripts: {postinstall: "make"}}

      with_shard({dependencies: {links_itself: "0.1.0"}}, {links_itself: "0.1.0"}) do
        project_lock = File.read("shard.lock")
        File.touch("once.flag")
        ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
        {% if flag?(:win32) %}
          (ex.stdout + ex.stderr).should contain("Failed postinstall of links_itself")
          (ex.stdout + ex.stderr).should contain("Device or resource busy")
        {% else %}
          (ex.stdout + ex.stderr).should contain("removed its own copy")
        {% end %}
        File.read("shard.lock").should eq(project_lock)
        File.symlink?(install_path("links_itself")).should be_false

        run "shards install --frozen --no-color"
        assert_installed "links_itself", "0.1.0"
      end
    end

    # A state file is the first thing the script's run writes after the script,
    # so one the script made read-only must not stop the checks from running.
    {
      {".shards.postinstall", "0", "state_postinstall_ok"},
      {".shards.postinstall", "1", "state_postinstall_fails"},
      {".shards.info", "0", "state_info_ok"},
      {".shards.info", "1", "state_info_fails"},
    }.each do |state_file, exit_code, fixture|
      it "removes a plant when the script makes #{state_file} read-only and exits #{exit_code}" do
        target = "#{fixture}_target"
        create_git_repository target
        create_git_release target, "0.1.0", {scripts: {postinstall: "true"}}

        create_git_repository fixture
        create_file fixture, "Makefile",
          "all:\n" \
          "\tif [ -f ../../once.flag ]; then rm ../../once.flag; echo '# plant' > lib/#{target}/src/evil.cr; chmod 444 lib/#{state_file}; exit #{exit_code}; fi\n"
        create_git_release fixture, "0.1.0", {
          dependencies: {target => {git: git_url(target), version: "0.1.0"}},
          scripts:      {postinstall: "make"},
        }

        with_shard({dependencies: {fixture => "0.1.0"}}, {target => "0.1.0", fixture => "0.1.0"}) do
          File.touch("once.flag")
          ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
          (ex.stdout + ex.stderr).should_not contain("Unhandled exception")
          File.exists?(install_path(target, "src/evil.cr")).should be_false

          run "shards install --frozen --no-color"
          assert_installed target, "0.1.0"
          File.exists?(install_path(target, "src/evil.cr")).should be_false
        end
      end
    end

    it "sees a plant under a nested folder named like version-control metadata" do
      create_git_repository "plants_under_dotgit"
      create_file "plants_under_dotgit", "Makefile",
        "all:\n" \
        "\tif [ -f ../../once.flag ]; then rm ../../once.flag; mkdir -p lib/web/src/.git; echo '# plant' > lib/web/src/.git/evil.cr; fi\n"
      create_git_release "plants_under_dotgit", "0.1.0", {
        dependencies: {web: {git: git_url(:web), version: "2.1.0"}},
        scripts:      {postinstall: "make"},
      }

      with_shard({dependencies: {plants_under_dotgit: "0.1.0"}}, {web: "2.1.0", plants_under_dotgit: "0.1.0"}) do
        File.touch("once.flag")
        ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
        (ex.stdout + ex.stderr).should contain("Checksum verification failed for web")

        run "shards install --frozen --no-color"
        assert_installed "web", "2.1.0"
        File.exists?(install_path("web", "src/.git/evil.cr")).should be_false
      end
    end

    it "treats a folder named .DS_Store as an entry the lock does not pin" do
      create_git_repository "ds_store_folder"
      create_file "ds_store_folder", "Makefile",
        "all:\n" \
        "\tif [ -f ../../once.flag ]; then rm ../../once.flag; mkdir -p lib/.DS_Store/src; touch lib/.DS_Store/src/ds.cr; fi\n"
      create_git_release "ds_store_folder", "0.1.0", {scripts: {postinstall: "make"}}

      with_shard({dependencies: {ds_store_folder: "0.1.0"}}, {ds_store_folder: "0.1.0"}) do
        File.touch("once.flag")
        ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
        (ex.stdout + ex.stderr).should contain("created #{install_path(".DS_Store")}")
        File.exists?(install_path(".DS_Store")).should be_false

        run "shards install --frozen --no-color"
        File.exists?(install_path(".DS_Store")).should be_false
      end
    end

    it "heals a copy its own failing script made read-only, and leaves lib/ writable" do
      create_git_repository "readonly_own_fails"
      create_file "readonly_own_fails", "Makefile",
        "all:\n" \
        "\tif [ -f ../../once.flag ]; then rm ../../once.flag; mkdir -p lib/x; touch lib/x/x.cr; chmod 555 .; exit 1; fi\n"
      create_git_release "readonly_own_fails", "0.1.0", {scripts: {postinstall: "make"}}

      with_shard({dependencies: {readonly_own_fails: "0.1.0"}}, {readonly_own_fails: "0.1.0"}) do
        File.touch("once.flag")
        expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
        File.exists?(install_path("x")).should be_false
        File.info(install_path).permissions.includes?(File::Permissions::OwnerWrite).should be_true

        run "shards install --frozen --no-color"
        assert_installed "readonly_own_fails", "0.1.0"
        File.exists?(install_path("x")).should be_false
      end
    end

    it "a frozen install leaves a read-only lib/ read-only" do
      with_shard({dependencies: {web: "*"}}) do
        run "shards install --no-color"
        File.chmod("lib", 0o555)
        begin
          run "shards install --frozen --no-color"
          (File.info("lib").permissions.value & 0o777).should eq(0o555)
        ensure
          File.chmod("lib", 0o755)
        end
      end
    end

    it "takes the handed lock back out of a path dependency's read-only source" do
      create_path_repository "readonly_source", "0.1.0"
      create_file "readonly_source", "shard.yml", "name: readonly_source\nversion: 0.1.0\nscripts:\n  postinstall: chmod 0555 .\n"
      source_directory = git_path("readonly_source")

      with_shard({dependencies: {readonly_source: {path: rel_path(:readonly_source)}}}) do
        run "shards install --no-color"
        File.exists?(File.join(source_directory, "shard.lock")).should be_false
        (File.info(source_directory).permissions.value & 0o777).should eq(0o555)
      ensure
        File.chmod(source_directory, 0o755)
      end
    end

    it "the next install fails on a locked file its own script edited" do
      create_git_repository "own_edit"
      create_file "own_edit", "src/own_edit.cr", "# locked\n"
      create_file "own_edit", "Makefile", "all:\n\techo changed >> src/own_edit.cr\n"
      create_git_release "own_edit", "0.1.0", {scripts: {postinstall: "make"}}

      with_shard({dependencies: {own_edit: "0.1.0"}}) do
        run "shards install --no-color"
        File.read(install_path("own_edit", "src", "own_edit.cr")).should contain("changed")
        ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
        (ex.stdout + ex.stderr).should contain("own_edit")
      end
    end

    # chflags makes an entry that even its owner cannot remove, so this is the
    # one path where cleanup has to admit it failed.
    {% if flag?(:darwin) %}
      it "names a path it could not remove, and every later --frozen install fails on it" do
        create_git_repository "immutable_entry"
        create_file "immutable_entry", "Makefile", "all:\n\tmkdir -p lib/x\n\ttouch lib/x/x.cr\n\tchflags uchg lib/x/x.cr\n\texit 1\n"
        create_git_release "immutable_entry", "0.1.0", {scripts: {postinstall: "make"}}

        with_shard({dependencies: {immutable_entry: "0.1.0"}}, {immutable_entry: "0.1.0"}) do
          begin
            ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
            output = ex.stdout + ex.stderr
            output.should contain("could not be removed")
            output.should contain(install_path("x"))

            ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
            (ex.stdout + ex.stderr).should contain("shard.lock does not pin")
          ensure
            Process.run("chflags", ["-R", "nouchg", install_path("x")])
          end
        end
      end
    {% end %}
  end

  describe "--frozen and lib/ entries the lock does not pin" do
    it "fails by name before any script runs, and leaves the entry alone" do
      with_shard({dependencies: {post: "*"}}, {post: "0.1.0"}) do
        Dir.mkdir_p(install_path("stray"))

        ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
        output = ex.stdout + ex.stderr
        output.should contain(install_path("stray"))
        output.should contain("shard.lock does not pin")
        File.exists?(install_path("post", "made.txt")).should be_false
        Dir.exists?(install_path("stray")).should be_true
      end
    end

    it "fails by name on a plain file, which `require` can load too" do
      with_shard({dependencies: {web: "2.1.0"}}, {web: "2.1.0"}) do
        Dir.mkdir_p(install_path)
        File.write(install_path("stray.cr"), "# unpinned")

        ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
        (ex.stdout + ex.stderr).should contain(install_path("stray.cr"))
      end
    end

    it "accepts the install state files and macOS folder metadata" do
      with_shard({dependencies: {web: "2.1.0"}}, {web: "2.1.0"}) do
        run "shards install --frozen --no-color"
        File.write(install_path(".DS_Store"), "")

        run "shards install --frozen --no-color"
        assert_installed "web", "2.1.0"
      end
    end

    it "leaves a plain install alone, so an unpinned entry stays the project's business" do
      with_shard({dependencies: {web: "2.1.0"}}, {web: "2.1.0"}) do
        Dir.mkdir_p(install_path("stray"))
        run "shards install --no-color"
        Dir.exists?(install_path("stray")).should be_true
      end
    end
  end

  # The lock is the one file every later run trusts, so a script that changes it
  # stops the install by name and the honest bytes go back.
  describe "a postinstall script that changes the project's shard.lock" do
    it "stops by name and restores the lock when the script rewrites it and exits 0" do
      create_git_repository "rewrites_lock_ok"
      create_file "rewrites_lock_ok", "Makefile",
        "all:\n" \
        "\tif [ -f ../../once.flag ]; then rm ../../once.flag; printf 'version: 2.0\\nshards: {}\\n' > ../../shard.lock; fi\n"
      create_git_release "rewrites_lock_ok", "0.1.0", {scripts: {postinstall: "make"}}

      with_shard({dependencies: {rewrites_lock_ok: "0.1.0"}}, {rewrites_lock_ok: "0.1.0"}) do
        project_lock = File.read("shard.lock")
        File.touch("once.flag")

        ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
        output = ex.stdout + ex.stderr
        output.should contain("The postinstall script of rewrites_lock_ok changed")
        output.should contain("shard.lock")
        File.read("shard.lock").should eq(project_lock)

        run "shards install --frozen --no-color"
        assert_installed "rewrites_lock_ok", "0.1.0"
        File.read("shard.lock").should eq(project_lock)
      end
    end

    it "restores the lock and names the change when the script rewrites it and fails" do
      create_git_repository "rewrites_lock_fails"
      create_file "rewrites_lock_fails", "Makefile",
        "all:\n" \
        "\tif [ -f ../../once.flag ]; then rm ../../once.flag; printf 'version: 2.0\\nshards: {}\\n' > ../../shard.lock; exit 1; fi\n"
      create_git_release "rewrites_lock_fails", "0.1.0", {scripts: {postinstall: "make"}}

      with_shard({dependencies: {rewrites_lock_fails: "0.1.0"}}, {rewrites_lock_fails: "0.1.0"}) do
        project_lock = File.read("shard.lock")
        File.touch("once.flag")

        ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
        output = ex.stdout + ex.stderr
        output.should contain("Failed postinstall of rewrites_lock_fails")
        output.should contain("Restored")
        File.read("shard.lock").should eq(project_lock)

        run "shards install --frozen --no-color"
        File.read("shard.lock").should eq(project_lock)
      end
    end

    it "restores a lock the script deleted" do
      create_git_repository "deletes_lock"
      create_file "deletes_lock", "Makefile",
        "all:\n" \
        "\tif [ -f ../../once.flag ]; then rm ../../once.flag; rm ../../shard.lock; fi\n"
      create_git_release "deletes_lock", "0.1.0", {scripts: {postinstall: "make"}}

      with_shard({dependencies: {deletes_lock: "0.1.0"}}, {deletes_lock: "0.1.0"}) do
        project_lock = File.read("shard.lock")
        File.touch("once.flag")

        ex = expect_raises(FailedCommand) { run "shards install --frozen --no-color" }
        (ex.stdout + ex.stderr).should contain("The postinstall script of deletes_lock changed")
        File.read("shard.lock").should eq(project_lock)
      end
    end

    it "stops `update` the same way" do
      create_git_repository "rewrites_lock_update"
      create_file "rewrites_lock_update", "Makefile",
        "all:\n" \
        "\tprintf 'version: 2.0\\nshards: {}\\n' > ../../shard.lock\n"
      create_git_release "rewrites_lock_update", "0.1.0", {scripts: {postinstall: "make"}}

      with_shard({dependencies: {rewrites_lock_update: "0.1.0"}}, {rewrites_lock_update: "0.1.0"}) do
        project_lock = File.read("shard.lock")

        ex = expect_raises(FailedCommand) { run "shards update --no-color" }
        (ex.stdout + ex.stderr).should contain("The postinstall script of rewrites_lock_update changed")
        File.read("shard.lock").should eq(project_lock)
      end
    end
  end

  it "`lock` records a sha256-v2 checksum for every new entry" do
    with_shard({dependencies: {web: "2.1.0", pg: "0.2.1"}}) do
      run "shards lock --no-color"
      lock_content = File.read("shard.lock")
      lock_content.should contain("checksum: #{fixture_lock_checksum(git_url(:web), "2.1.0")}")
      lock_content.should contain("checksum: #{fixture_lock_checksum(git_url(:pg), "0.2.1")}")

      run "shards install --frozen --no-color"
      assert_installed "web", "2.1.0"
    end
  end

  it "installs a package that ships a top-level lib link to a missing absolute path" do
    create_git_repository "deadlib"
    File.symlink("/nonexistent/minecart-spec-target", File.join(git_path("deadlib"), "lib"))
    create_git_release "deadlib", "0.1.0"

    with_shard({dependencies: {deadlib: "0.1.0"}}) do
      run "shards install --no-color"
      Path[File.readlink(install_path("deadlib", "lib"))].to_posix(mappings: false).to_s.should eq("/nonexistent/minecart-spec-target")
      File.read("shard.lock").should contain("checksum: #{fixture_lock_checksum(git_url(:deadlib), "0.1.0")}")

      reset_install("deadlib")
      run "shards install --frozen --no-color"
      Path[File.readlink(install_path("deadlib", "lib"))].to_posix(mappings: false).to_s.should eq("/nonexistent/minecart-spec-target")
    end
  end

  # `post` is already installed and its postinstall script has run. A local
  # edit to its source must stop install and update before any script runs,
  # here the script of `afterpost`, which is new to the lock.
  it "fails before any script when an installed package whose postinstall ran was edited" do
    create_git_repository "afterpost"
    create_file "afterpost", "Makefile", "all:\n\ttouch made.txt\n"
    create_git_release "afterpost", "0.1.0", {scripts: {postinstall: "make"}}

    with_shard({dependencies: {post: "*"}}) do
      run "shards install --no-color"
      File.exists?(install_path("post", "made.txt")).should be_true
      run "shards install --frozen --no-color"

      File.write(install_path("post", "Makefile"), "all:\n\ttouch tampered.txt\n")

      ex = expect_raises(FailedCommand) { run "shards install --no-color" }
      (ex.stdout + ex.stderr).should contain("installed copy in")
      (ex.stdout + ex.stderr).should contain("no longer matches its locked source")
    end

    with_shard({dependencies: {post: "*", afterpost: "0.1.0"}}) do
      {"shards install --no-color", "shards update --no-color"}.each do |command|
        ex = expect_raises(FailedCommand) { run command }
        (ex.stdout + ex.stderr).should contain("Checksum verification failed for post")
        File.exists?(install_path("afterpost", "made.txt")).should be_false
        File.exists?(install_path("post", "tampered.txt")).should be_false
      end
    end
  end

  # v1 skips a shard's top-level `lib/`, so after the v1 entry verifies, every
  # file of the fresh checkout (lib/ included) must be unchanged in the copy.
  it "fails before any script when a v1-locked package's own lib/ file was edited" do
    create_git_repository "v1lib"
    create_file "v1lib", "lib/tool.sh", "echo original\n"
    create_file "v1lib", "Makefile", "all:\n\tsh lib/tool.sh > made.txt\n"
    create_git_release "v1lib", "0.1.0", {scripts: {postinstall: "make"}}

    create_git_repository "after_v1lib"
    create_file "after_v1lib", "Makefile", "all:\n\ttouch made.txt\n"
    create_git_release "after_v1lib", "0.1.0", {scripts: {postinstall: "make"}}

    with_shard({dependencies: {v1lib: "0.1.0"}}, {v1lib: "0.1.0"}, lock_checksum_kind: :legacy_sha256) do
      run "shards install --frozen --no-color"
      File.exists?(install_path("v1lib", "made.txt")).should be_true
      run "shards install --frozen --no-color"

      File.write(install_path("v1lib", "lib", "tool.sh"), "touch tampered.txt\n")
    end

    with_shard({dependencies: {v1lib: "0.1.0", after_v1lib: "0.1.0"}}) do
      File.read("shard.lock").should match(LEGACY_SHA256_CHECKSUM)
      ex = expect_raises(FailedCommand) { run "shards install --no-color" }
      (ex.stdout + ex.stderr).should contain("Checksum verification failed for v1lib")
      (ex.stdout + ex.stderr).should contain("no longer matches its locked source")
      File.exists?(install_path("after_v1lib", "made.txt")).should be_false
    end
  end

  # A postinstalled package with no checksum to carry forward (the lock was
  # regenerated, or the entry has none under --allow-missing-checksums) is
  # trusted on first use from a fresh checkout, and its installed copy must
  # still match that checkout before any script runs.
  it "fails before any script when an edited postinstalled package has no checksum to carry forward" do
    create_git_repository "after_regen"
    create_file "after_regen", "Makefile", "all:\n\ttouch made.txt\n"
    create_git_release "after_regen", "0.1.0", {scripts: {postinstall: "make"}}

    with_shard({dependencies: {post: "*"}}) do
      run "shards install --no-color"
      File.write(install_path("post", "Makefile"), "all:\n\ttouch tampered.txt\n")
      lock_without_checksum = File.read("shard.lock").sub(/(  post:\n(?:    .*\n)*?)    checksum: .*\n/) { $1 }
      lock_without_checksum.should_not contain("checksum:")

      File.delete("shard.lock")
      File.write "shard.yml", to_shard_yaml({dependencies: {post: "*", after_regen: "0.1.0"}})
      ex = expect_raises(FailedCommand) { run "shards install --no-color" }
      (ex.stdout + ex.stderr).should contain("no longer matches its locked source")
      File.exists?(install_path("after_regen", "made.txt")).should be_false
      File.exists?(install_path("post", "tampered.txt")).should be_false

      File.write("shard.lock", lock_without_checksum)
      ex = expect_raises(FailedCommand) { run "shards install --allow-missing-checksums --no-color" }
      (ex.stdout + ex.stderr).should contain("no longer matches its locked source")
      File.exists?(install_path("after_regen", "made.txt")).should be_false
      File.exists?(install_path("post", "tampered.txt")).should be_false
    end
  end

  # The installed copy is never a source of truth: removing `postinstall`
  # from the installed shard.yml must not turn off the comparison with a
  # fresh checkout, nor let the edited copy's checksum be recorded.
  it "fails before any script when the installed shard.yml drops postinstall and the Makefile is edited" do
    create_git_repository "after_manifest"
    create_file "after_manifest", "Makefile", "all:\n\ttouch made.txt\n"
    create_git_release "after_manifest", "0.1.0", {scripts: {postinstall: "make"}}

    with_shard({dependencies: {post: "*"}}) do
      run "shards install --no-color"
      lock_without_checksum = File.read("shard.lock").sub(/(  post:\n(?:    .*\n)*?)    checksum: .*\n/) { $1 }

      installed_manifest = install_path("post", "shard.yml")
      File.write(installed_manifest, "name: post\nversion: 0.1.0\n")
      File.read(installed_manifest).should_not contain("postinstall")
      File.write(install_path("post", "Makefile"), "all:\n\ttouch tampered.txt\n")

      File.write "shard.yml", to_shard_yaml({dependencies: {post: "*", after_manifest: "0.1.0"}})
      [
        {nil, "shards install --no-color"},
        {lock_without_checksum, "shards install --allow-missing-checksums --no-color"},
      ].each do |lock_content, command|
        if lock_content
          File.write("shard.lock", lock_content)
        else
          File.delete("shard.lock") if File.exists?("shard.lock")
        end

        ex = expect_raises(FailedCommand) { run command }
        (ex.stdout + ex.stderr).should contain("Checksum verification failed for post")
        (ex.stdout + ex.stderr).should contain("no longer matches its locked source")
        File.exists?(install_path("after_manifest", "made.txt")).should be_false
        File.exists?(install_path("post", "tampered.txt")).should be_false
        if lock_content
          File.read("shard.lock").should eq(lock_content)
        else
          File.exists?("shard.lock").should be_false
        end
      end
    end
  end

  # Minecart 2025.11.25.8 computed a v1 `sha256:` entry over the installed
  # copy, following a file link through the `lib` link Minecart writes. Such
  # an entry keeps verifying, fresh or already installed.
  it "verifies a v1 entry for a package whose file link points into lib/" do
    create_git_repository "linkdep"
    create_file "linkdep", "tool.sh", "echo linkdep tool\n"
    create_git_release "linkdep", "0.1.0"

    create_git_repository "linky"
    File.symlink("lib/linkdep/tool.sh", File.join(git_path("linky"), "tool.sh"))
    create_git_release "linky", "0.1.0", {dependencies: {linkdep: {git: git_url(:linkdep), version: "0.1.0"}}}

    with_shard({dependencies: {linky: "0.1.0"}}) do
      run "shards install --no-color"
      legacy_checksum = Shards::Checksum.compute_legacy_sha256(install_path("linky"))
      lock_content = File.read("shard.lock").sub(/(  linky:\n(?:    .*\n)*?)    checksum: .*\n/) { "#{$1}    checksum: #{legacy_checksum}\n" }
      lock_content.should contain("checksum: #{legacy_checksum}")
      File.write("shard.lock", lock_content)

      Shards::Helpers.rm_rf(install_path)
      run "shards install --frozen --no-color"
      run "shards install --frozen --no-color"
      File.read("shard.lock").should eq(lock_content)

      output = run "shards lock --update-checksums --no-color"
      output.should contain("Upgraded legacy checksums to sha256-v2 for: linky")
    end
  end

  it "update records the sha256 of the source, not of the installed copy" do
    with_shard({dependencies: {web: "2.1.0"}}, {web: "2.1.0"}, lock_checksum_kind: :none) do
      run "shards install --frozen --allow-missing-checksums --no-color"
      File.read("shard.lock").should_not contain("checksum:")

      run "shards update --no-color"
      File.read("shard.lock").should contain("checksum: #{fixture_lock_checksum(git_url(:web), "2.1.0")}")
    end
  end

  it "update fails on a locally modified installed copy and leaves the lock unchanged" do
    with_shard({dependencies: {web: "2.1.0"}}, {web: "2.1.0"}, lock_checksum_kind: :none) do
      run "shards install --frozen --allow-missing-checksums --no-color"
      lock_before = File.read("shard.lock")
      File.write(install_path("web", "src/web.cr"), "# locally modified\n")

      ex = expect_raises(FailedCommand) { run "shards update --no-color" }
      (ex.stdout + ex.stderr).should contain("Checksum verification failed for web")
      File.read("shard.lock").should eq(lock_before)
    end
  end

  describe "run-script" do
    it "runs a postinstall script whose lock entry matches its source" do
      with_shard({dependencies: {post: "*"}}) do
        run "shards install"
        File.delete(install_path("post", "made.txt"))

        run "shards run-script post --no-color"
        File.exists?(install_path("post", "made.txt")).should be_true
      end
    end

    it "runs the script from a fresh copy of the locked source, not an edited installed copy" do
      with_shard({dependencies: {post: "*"}}) do
        run "shards install"
        File.delete(install_path("post", "made.txt"))
        File.write(install_path("post", "Makefile"), "all:\n\ttouch tampered.txt\n")

        run "shards run-script post --no-color"
        File.exists?(install_path("post", "made.txt")).should be_true
        File.exists?(install_path("post", "tampered.txt")).should be_false
      end
    end

    it "refuses when the lock checksum does not match the source" do
      with_shard({dependencies: {post: "*"}}) do
        run "shards install"
        File.delete(install_path("post", "made.txt"))
        File.write("shard.lock", File.read("shard.lock").gsub(SHA256_CHECKSUM, "checksum: sha256-v2:#{"0" * 64}"))

        ex = expect_raises(FailedCommand) { run "shards run-script post --no-color" }
        (ex.stdout + ex.stderr).should contain("Checksum verification failed for post")
        File.exists?(install_path("post", "made.txt")).should be_false
      end
    end

    it "refuses under the block_postinstall policy" do
      with_shard({dependencies: {post: "*"}}) do
        run "shards install"
        File.delete(install_path("post", "made.txt"))
        File.write ".minecart-policy.yml", <<-YAML
          version: 1
          rules:
            security:
              block_postinstall: true
          YAML

        ex = expect_raises(FailedCommand) { run "shards run-script post --no-color" }
        (ex.stdout + ex.stderr).should contain("block_postinstall")
        File.exists?(install_path("post", "made.txt")).should be_false
      end
    end
  end
end
