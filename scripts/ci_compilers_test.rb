# frozen_string_literal: true

require "yaml"
require "rubygems"
require "minitest/autorun"
require "pty"
require "tmpdir"
require "open3"

class CICompilersTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def read_yaml(path)
    YAML.safe_load(File.read(File.join(ROOT, path)))
  end

  def requirement(manifest)
    Gem::Requirement.new(*manifest.fetch("crystal").split(","))
  end

  def test_missing_constraint
    error = assert_raises(KeyError) { requirement({}) }
    assert_equal 'key not found: "crystal"', error.message
  end

  def test_supported_versions
    supported = requirement(read_yaml("shard.yml"))
    refute supported.satisfied_by?(Gem::Version.new("1.15.0"))
    assert supported.satisfied_by?(Gem::Version.new("1.15.1"))
    assert supported.satisfied_by?(Gem::Version.new("1.999.999"))
    refute supported.satisfied_by?(Gem::Version.new("2.0.0"))
  end

  def test_sync_compares_the_rebased_upstream_commit
    steps = read_yaml(".github/workflows/upstream-sync.yml").fetch("jobs").fetch("sync").fetch("steps")
    validation = steps.find { |step| step["id"] == "compatibility" }
    assert_equal '${{ steps.check.outputs.upstream_head }}', validation.fetch("env").fetch("UPSTREAM_REF")
    # Execute the actual sync guard with a local fetch result and a stand-in
    # for the expensive compatibility build.
    script = validation.fetch("run").dup
    assert script.sub!("./scripts/validate_amber_cli_compatibility.sh | tee /tmp/compatibility.log",
                       'echo "validated $UPSTREAM_REF"')
    fetched = "a" * 40
    stub = 'git() { test "$*" = "rev-parse upstream/master" && echo "$FETCHED"; }'
    [fetched, "b" * 40, "", nil].each do |ref|
      env = { "UPSTREAM_REF" => ref, "FETCHED" => fetched }
      out, err, status = Open3.capture3(env, "bash", "-e", "-c", "#{stub}\n#{script}")
      if ref == fetched
        assert status.success?, err
        assert_equal "validated #{fetched}\n", out
      else
        assert_equal 1, status.exitstatus
        assert_empty out
        assert_equal "Expected the fetched upstream commit\n", err
      end
    end
  end

  def test_matrix_covers_the_dependency_floor_and_both_channels
    matrix = read_yaml(".github/workflows/ci.yml").fetch("jobs").fetch("test").fetch("strategy").fetch("matrix")
    assert_equal %w[latest nightly], matrix.fetch("crystal").sort
    linux = matrix.fetch("include").select { |job| job.fetch("os").start_with?("ubuntu-") }
    assert_equal %w[1.15.1 crystal-alpha], linux.map { |job| job.fetch("crystal") }.sort
    minimum = Gem::Version.new("1.15.1")
    read_yaml("shard.yml").fetch("dependencies").each_key do |name|
      assert requirement(read_yaml("lib/#{name}/shard.yml")).satisfied_by?(minimum), name
    end
  end
end

if ARGV.delete("--check-colors")
  class ColorDefaultsTest < Minitest::Test
    def test_default_log_format
      binary = File.expand_path("../bin/minecart", __dir__)
      Dir.mktmpdir do |project|
        File.write(File.join(project, "shard.yml"), <<~YAML)
          name: example
          version: 1.0.0
          dependencies:
            sample:
              path: ../sample
        YAML
        # Exercise the CLI's own logger with real terminal and pipe descriptors.
        [
          ["xterm", nil, true, true, true],
          ["xterm", "", true, true, true],
          ["xterm", "1", true, true, false],
          ["dumb", nil, true, true, false],
          ["xterm", nil, false, true, false],
          ["xterm", nil, true, false, false]
        ].each do |term, no_color, out_tty, err_tty, terminal_format|
          PTY.open do |master, slave|
            IO.pipe do |reader, writer|
              env = { "TERM" => term, "NO_COLOR" => no_color }
              pid = Process.spawn(env, binary, "check", chdir: project,
                                  out: out_tty ? slave : writer, err: err_tty ? slave : writer)
              _, status = Process.wait2(pid)
              assert_equal 1, status.exitstatus
              output = out_tty ? master : reader
              assert IO.select([output], nil, nil, 5), "Missing diagnostic"
              message = output.readpartial(4096).gsub(/\e\[[0-9;]*m/, "")
              assert_includes message, "Missing shard.lock"
              assert_equal !terminal_format, message.include?("E: Missing shard.lock"), env.inspect
            end
          end
        end
      end
    end
  end
end
