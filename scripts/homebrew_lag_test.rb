#!/usr/bin/ruby
# frozen_string_literal: true

require 'minitest/autorun'
require_relative 'homebrew_lag'

class HomebrewLagTest < Minitest::Test
  NOW = Time.utc(2026, 12, 21)
  SOURCE = '  url "https://github.com/crimson-knight/shards/releases/download/v2025.11.25.11/minecart-source-2025.11.25.11.tar.gz"'
  OLD = SOURCE.gsub('2025.11.25.11', '2025.11.25.10')
  BOTTLE = <<~RUBY_FORMULA
    bottle do
      root_url "https://github.com/amberframework/homebrew-amber_cli/releases/download/minecart-2025.11.25.11"
    end
  RUBY_FORMULA
  TITLE = 'Homebrew is behind Minecart 2025.11.25.11'
  LINK = 'https://github.com/crimson-knight/shards/blob/alpha/docs/RELEASE_CHECKLIST.md'

  def decide(formula, age: 172_801, titles: [], tag: 'v2025.11.25.11', published_at: (NOW - age).iso8601)
    HomebrewLag.decide(tag: tag, published_at: published_at, now: NOW,
                       formula: formula, open_titles: titles).to_a
  end

  def overdue(step)
    body = <<~BODY.chomp
      Minecart 2025.11.25.11 was published more than 48 hours ago. Missing Homebrew step: #{step}.

      Follow [steps 4–7 of the release checklist](#{LINK}).
    BODY
    ["Minecart 2025.11.25.11: behind: #{step}", 1, TITLE, body]
  end

  def test_exactly_48_hours
    assert_equal ['Minecart 2025.11.25.11: behind: bump (within 48 hours)', 0, nil, nil],
                 decide(OLD, age: 172_800)
  end

  def test_48_hours_and_one_second
    assert_equal overdue('bump'), decide(OLD, age: 172_801)
  end

  def test_older_source_even_with_current_bottle
    assert_equal overdue('bump'), decide("#{OLD}\n#{BOTTLE}")
  end

  def test_latest_without_bottle
    assert_equal overdue('bottle pins'), decide(SOURCE)
  end

  def test_latest_with_bottle
    assert_equal ['Minecart 2025.11.25.11: current', 0, nil, nil], decide("#{SOURCE}\n#{BOTTLE}")
  end

  def test_crlf_formula_with_its_bottle_block_is_current
    assert_equal ['Minecart 2025.11.25.11: current', 0, nil, nil], decide("#{SOURCE}\n#{BOTTLE}".gsub("\n", "\r\n"))
  end

  def test_any_matching_bottle_block_is_enough
    stale = BOTTLE.sub('2025.11.25.11', '2025.11.25.10_8')
    assert_equal ['Minecart 2025.11.25.11: current', 0, nil, nil], decide("#{SOURCE}\n#{stale}#{BOTTLE}")
  end

  def test_numeric_revision
    %w[_1 _8 _10].each do |suffix|
      assert_equal ['Minecart 2025.11.25.11: current', 0, nil, nil],
                   decide("#{SOURCE}\n#{BOTTLE.sub('2025.11.25.11', "2025.11.25.11#{suffix}")}")
    end
  end

  def test_bottle_root_requires_whole_version_and_revision
    %w[25.10_8 25.110 25x11 25.11_ 25.11_x 25.11_8x 25.11/].each do |ending|
      assert_equal overdue('bottle pins'), decide("#{SOURCE}\n#{BOTTLE.sub('2025.11.25.11', "2025.11.#{ending}")}"), ending
    end
  end

  def test_root_must_be_inside_a_bottle_block
    root = BOTTLE.lines[1]
    assert_equal overdue('bottle pins'), decide("#{SOURCE}\nbottle do\nend\n#{root}")
    assert_equal overdue('bottle pins'), decide("#{SOURCE}\n#{BOTTLE.sub('root_url', '# root_url')}")
  end

  def test_existing_open_issue
    assert_equal ['Minecart 2025.11.25.11: behind: bottle pins (issue already open)', 1, nil, nil],
                 decide(SOURCE, titles: ['Other', TITLE])
  end

  def test_only_an_exact_title_suppresses_creation
    assert_equal overdue('bump'), decide(OLD, titles: ["#{TITLE}0", TITLE.downcase])
  end

  def test_unreadable_formula
    [nil, '', '# ' + SOURCE, 'url "invalid"'].each do |formula|
      error = assert_raises(HomebrewLag::UnreadableInput) { decide(formula) }
      assert_equal 'Cannot read Formula/minecart.rb source URL', error.message
    end
  end

  def test_unreadable_release
    [nil, 'invalid'].each do |value|
      error = assert_raises(HomebrewLag::UnreadableInput) { decide(OLD, tag: value) }
      assert_equal 'Cannot read latest release tag', error.message
      error = assert_raises(HomebrewLag::UnreadableInput) { decide(OLD, published_at: value) }
      assert_equal 'Cannot read latest release published_at', error.message
    end
  end

  # Only the GitHub transport is replaced. Keep the issue list across runs.
  def setup
    @writes = []
    @release = '{"tag_name":"v2025.11.25.11","published_at":"2026-12-18T00:00:00Z"}'
    @formula = SOURCE
  end

  def github(*args)
    case args.first(2)
    when ['api', 'repos/crimson-knight/shards/releases/latest']
      @release
    when ['api', 'repos/amberframework/homebrew-amber_cli/contents/Formula/minecart.rb?ref=main']
      raise IOError, 'formula download failed' unless @formula

      @formula
    when ['api', 'repos/crimson-knight/shards/issues?state=open&per_page=100']
      assert_includes args, '--paginate'
      raise IOError, 'issue lookup failed' if @lookup_failed

      @writes.map { |write| write.fetch(5) }.join("\n")
    when ['issue', 'create']
      @writes << args
      'created'
    else
      flunk args.inspect
    end
  end

  def run_check(*args)
    status = nil
    out, err = capture_io do
      Time.stub(:now, NOW) do
        HomebrewLag.stub(:gh, method(:github)) { status = HomebrewLag.run(args) }
      end
    end
    [status, out, err]
  end

  def test_two_overdue_runs_create_one_issue
    message, _, title, body = overdue('bottle pins')
    assert_empty @writes
    assert_equal [1, "#{message}\ncreated\n", ''], run_check
    expected = [['issue', 'create', '-R', 'crimson-knight/shards', '--title', title, '--body', body]]
    assert_equal expected, @writes
    assert_equal [1, "#{message} (issue already open)\n", ''], run_check
    assert_equal expected, @writes
  end

  def test_dry_run_previews_without_writing
    message, _, title, body = overdue('bottle pins')
    assert_equal [1, "#{message}\nWould open: #{title}\n#{body}\n", ''], run_check('--dry-run')
    assert_empty @writes
  end

  def test_unreadable_formula_is_reported_on_stderr
    @formula = "class Minecart < Formula\nend\n"
    assert_equal [1, '', "Cannot read Formula/minecart.rb source URL\n"], run_check
    assert_empty @writes
  end

  def test_failed_download
    @formula = nil
    assert_equal [1, '', "formula download failed\n"], run_check
    assert_empty @writes
  end

  def test_failed_issue_lookup
    @lookup_failed = true
    assert_equal [1, '', "issue lookup failed\n"], run_check
    assert_empty @writes
  end

  def test_current_run_needs_no_issue_lookup
    @lookup_failed = true
    @formula = "#{SOURCE}\n#{BOTTLE}"
    assert_equal [0, "Minecart 2025.11.25.11: current\n", ''], run_check
    assert_empty @writes
  end

  def test_invalid_release_response
    @release = 'null'
    assert_equal [1, '', "Cannot read latest release\n"], run_check
    assert_empty @writes
    @release = '{'
    status, out, err = run_check
    assert_equal [1, ''], [status, out]
    assert_match(/\ACannot read latest release: \S/, err)
    assert_empty @writes
  end

  def test_misspelled_dry_run
    assert_equal [1, '', "Usage: ruby scripts/homebrew_lag.rb [--dry-run]\n"], run_check('--dryrun')
    assert_empty @writes
  end
end
