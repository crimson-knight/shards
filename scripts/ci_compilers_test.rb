# frozen_string_literal: true

require "yaml"
require "rubygems"
require "minitest/autorun"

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
