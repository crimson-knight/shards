#!/usr/bin/ruby
# frozen_string_literal: true

# Compare GitHub's Latest release with the tap. Use --dry-run to preview an issue.
require 'json'
require 'open3'
require 'time'

module HomebrewLag
  REPO = 'crimson-knight/shards'
  FORMULA = 'repos/amberframework/homebrew-amber_cli/contents/Formula/minecart.rb?ref=main'
  CHECKLIST = "https://github.com/#{REPO}/blob/alpha/docs/RELEASE_CHECKLIST.md"
  GRACE = 48 * 60 * 60

  # Input that cannot be read is an error, reported on stderr like a failed download.
  class UnreadableInput < IOError; end
  Decision = Struct.new(:message, :status, :title, :body)

  # Inspect the tap's literal declarations without executing downloaded Ruby.
  def self.bottled?(formula, version)
    blocks = formula.scan(/^[ \t]*bottle[ \t]+do[ \t]*\r?$.*?^[ \t]*end\b/m)
    root = %r{^[ \t]*root_url[ \t]+(["'])[^"'\n]*/minecart-#{Regexp.escape(version)}(?:_\d+)?\1}
    blocks.any? { |block| block.match?(root) }
  end

  # Decide what to print, how to exit, and whether to propose an issue.
  def self.decide(tag:, published_at:, now:, formula:, open_titles:)
    version = tag.to_s[/\Av(\d{4}\.\d{2}\.\d{2}\.\d+)\z/, 1]
    raise UnreadableInput, 'Cannot read latest release tag' unless version

    begin
      published = Time.iso8601(published_at.to_s)
    rescue ArgumentError
      raise UnreadableInput, 'Cannot read latest release published_at'
    end
    url = formula.to_s[%r{^[ \t]*url[ \t]+(["'])(https?://[^"'\n]+/minecart-source-[\d.]+\.tar\.gz)\1}, 2]
    raise UnreadableInput, 'Cannot read Formula/minecart.rb source URL' unless url

    if !url.end_with?("/v#{version}/minecart-source-#{version}.tar.gz")
      step = 'bump'
    elsif !bottled?(formula, version)
      step = 'bottle pins'
    else
      return Decision.new("Minecart #{version}: current", 0)
    end

    message = "Minecart #{version}: behind: #{step}"
    return Decision.new("#{message} (within 48 hours)", 0) if now - published <= GRACE

    title = "Homebrew is behind Minecart #{version}"
    return Decision.new("#{message} (issue already open)", 1) if open_titles.include?(title)

    body = "Minecart #{version} was published more than 48 hours ago. " \
           "Missing Homebrew step: #{step}.\n\nFollow [steps 4–7 of the release checklist](#{CHECKLIST})."
    Decision.new(message, 1, title, body)
  end

  # A failed read must never look like an empty list of existing issues.
  def self.gh(*args)
    output, error, status = Open3.capture3('gh', *args)
    raise IOError, "gh #{args.first(2).join(' ')} failed: #{error.strip}" unless status.success?

    output
  end

  # The issues endpoint also lists pull requests. Inspect every page of open issues.
  def self.open_titles
    Enumerator.new do |titles|
      output = gh('api', "repos/#{REPO}/issues?state=open&per_page=100", '--paginate',
                  '--jq', '.[] | select(.pull_request == null) | .title')
      output.each_line { |line| titles << line.chomp }
    end
  end

  # Run the check with the same exit status in preview and scheduled runs.
  def self.run(args)
    unless args.empty? || args == ['--dry-run']
      warn 'Usage: ruby scripts/homebrew_lag.rb [--dry-run]'
      return 1
    end

    release = JSON.parse(gh('api', "repos/#{REPO}/releases/latest"))
    raise IOError, 'Cannot read latest release' unless release.is_a?(Hash)

    formula = gh('api', FORMULA, '-H', 'Accept: application/vnd.github.raw+json')
    result = decide(tag: release['tag_name'], published_at: release['published_at'],
                    now: Time.now, formula: formula, open_titles: open_titles)
    puts result.message
    if result.title
      if args == ['--dry-run']
        puts "Would open: #{result.title}", result.body
      else
        puts gh('issue', 'create', '-R', REPO, '--title', result.title, '--body', result.body)
      end
    end
    result.status
  rescue JSON::ParserError => e
    warn "Cannot read latest release: #{e.message}"
    1
  rescue IOError, SystemCallError => e
    warn e.message
    1
  end
end

exit HomebrewLag.run(ARGV) if $PROGRAM_NAME == __FILE__
