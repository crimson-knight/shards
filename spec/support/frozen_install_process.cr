# Exercise the real command and its process-wide resolver cache together.
# Keep the CLI's global install state separate from the resolver suite.
require "../unit/spec_helper"
require "../../src/commands/install"

private def first_pin : Shards::Version
  version("0.1.0+git.commit.#{git_commits(:pin)[1]}")
end

private def next_pin : Shards::Version
  version("0.2.0+git.commit.#{git_commits(:pin).first}")
end

private def with_frozen_project(valid_digest : Bool = true, & : Shards::Commands::Install, Shards::GitResolver, Shards::GitResolver ->) : Nil
  create_git_repository "pin", "0.1.0", "0.2.0"
  create_git_repository "other", "0.1.0", "0.2.0"
  Dir.cd(tmp_path) do
    File.write "shard.yml", <<-YAML
      name: example
      version: 0.1.0
      dependencies:
        pin:
          git: #{git_url(:pin)}
          commit: #{git_commits(:pin).first}
        other:
          git: #{git_url(:other)}
          version: 0.2.0
      YAML
    pin = Shards::Resolver.find_resolver("git", "pin", git_url(:pin))
    other = Shards::Resolver.find_resolver("git", "other", git_url(:other))
    raise "Expected a Git resolver" unless pin.is_a?(Shards::GitResolver)
    raise "Expected a Git resolver" unless other.is_a?(Shards::GitResolver)
    expected = valid_digest ? Shards::Checksum.compute(git_path(:pin)) : "sha256-v2:#{"0" * 64}"
    Shards::Lock.write([
      Shards::Package.new("pin", pin, next_pin, checksum: expected),
      Shards::Package.new("other", other, version("0.2.0"), checksum: Shards::Checksum.compute(git_path(:other))),
    ], nil, "shard.lock")

    previous = Shards.frozen?
    Shards.frozen = true
    begin
      yield Shards::Commands::Install.new(tmp_path), pin, other
    ensure
      Shards.frozen = previous
    end
  end
end

private def assert_restored_selections(pin : Shards::GitResolver, other : Shards::GitResolver) : Nil
  File.read(File.join(pin.local_path, "shallow")).strip.should eq(git_commits(:pin).first)
  File.read(File.join(other.local_path, "shallow")).strip.should eq(git_commits(:other).first)
  pin.versions_for(Shards::Any).should eq([first_pin])
  pin.spec(first_pin).original_version.should eq(version("0.1.0"))
  File.read(File.join(pin.local_path, "shallow")).lines.sort!.should eq(git_commits(:pin).sort)
  other.versions_for(Shards::Any).should eq(versions(["0.1.0", "0.2.0"]))
  # Free of its lock, the resolver lists every release and fetches none of them.
  File.read(File.join(other.local_path, "shallow")).strip.should eq(git_commits(:other).first)
end

describe Shards::Commands::Install, tags: %w[git] do
  describe "#run" do
    it "leaves both resolvers free to resolve versions after a frozen install" do
      with_frozen_project do |command, pin, other|
        Dir.exists?(pin.local_path).should be_false
        Dir.exists?(other.local_path).should be_false
        command.run
        Shards.info.installed["pin"].version.should eq(next_pin)
        Shards.info.installed["other"].version.should eq(version("0.2.0"))
        pin.versions_for(Shards::Any).should eq(versions(["0.1.0", "0.2.0"]))
        other.versions_for(Shards::Any).should eq(versions(["0.1.0", "0.2.0"]))
      end
    end

    context "at the boundary of an existing selection" do
      it "restores an earlier pin and an unrestricted resolver after success" do
        with_frozen_project do |command, pin, other|
          pin.use_locked_version(first_pin)
          pin.versions_for(Shards::Any).should eq([first_pin])
          Dir.exists?(other.local_path).should be_false
          command.run
          Shards.info.installed["pin"].version.should eq(next_pin)
          assert_restored_selections(pin, other)
        end
      end
    end

    context "just past the boundary of a matching checksum" do
      it "restores both shared resolvers after checksum failure" do
        with_frozen_project(valid_digest: false) do |command, pin, other|
          pin.use_locked_version(first_pin)
          pin.versions_for(Shards::Any).should eq([first_pin])
          Dir.exists?(other.local_path).should be_false
          expected = "sha256-v2:#{"0" * 64}"
          digest = Shards::Checksum.compute(git_path(:pin))
          expect_raises(Shards::ChecksumMismatch, "Checksum verification failed for pin.\n  Expected: #{expected}\n  Got:      #{digest}") do
            command.run
          end
          assert_restored_selections(pin, other)
        end
      end
    end
  end
end
