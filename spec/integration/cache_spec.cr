require "./spec_helper"
require "../../src/store_locations"

private KEEP_ONLY_THIS_RUN = {"SHARDS_CACHE_TREES_MAX_DAYS" => "0"}

private def cache : String
  File.join(tmp_path, "limited-cache")
end

private def store_path(*parts : String) : String
  File.join(cache, "minecart-trees", *parts)
end

private def tree_id_of(shard : String, version : String) : String
  run("git -C #{Process.quote(git_path(shard))} rev-parse #{Process.quote("v#{version}^{tree}")}").strip
end

private def stored_tree_ids : Array(String)
  Dir.children(store_path("trees")).sort!
end

private def staging_entries : Array(String)
  Dir.exists?(store_path("staging")) ? Dir.children(store_path("staging")) : [] of String
end

# A project that depends on *shard* alone.
private def create_project(shard : String) : String
  directory = File.join(tmp_path, "limited-#{shard}")
  Shards::Helpers.rm_rf(directory)
  Dir.mkdir_p(directory)
  File.write(File.join(directory, "shard.yml"), to_shard_yaml({dependencies: {shard => "*"}}))
  directory
end

# A project whose one dependency is a path, so its installs use no stored tree.
private def create_path_only_project : String
  directory = File.join(tmp_path, "limited-path-only")
  Shards::Helpers.rm_rf(directory)
  Dir.mkdir_p(directory)
  File.write(File.join(directory, "shard.yml"), to_shard_yaml({dependencies: {web: {path: git_path("web")}}}))
  directory
end

private def should_hold_path_dependency(project : String) : Nil
  File.exists?(File.join(project, "lib", "web", "shard.yml")).should be_true
end

private def minecart(arguments : String, directory : String = tmp_path, settings = {} of String => String) : String
  Dir.cd(directory) { run "minecart #{arguments} --no-color", env: {"SHARDS_CACHE_PATH" => cache}.merge(settings) }
end

{% unless flag?(:windows) %}
  private def start_default_cache(command : String, report : String) : {Process, IO::Memory}
    settings = {
      "AGENTC_STORES_FILE"  => report,
      "SHARDS_CACHE_PATH"   => nil,
      "SHARDS_INSTALL_PATH" => "/",
      "XDG_CACHE_HOME"      => application_path,
      "HOME"                => application_path,
    }
    output = IO::Memory.new
    process = Process.new("minecart", command.split(' ') + ["--no-color"], env: settings,
      chdir: application_path, output: output, error: output)
    {process, output}
  end

  private def survey_cache(command : String, report : String) : String
    process, output = start_default_cache(command, report)
    process.wait.success?.should be_true
    output.to_s
  end
{% end %}

{% if flag?(:linux) || flag?(:darwin) %}
  # The oldest supported compiler returns a span for its monotonic clock.
  {% if Time.has_constant?(:Instant) %}
    private def report_lock_clock : Time::Instant
      Time.instant
    end
  {% else %}
    private def report_lock_clock : Time::Span
      Time.monotonic
    end
  {% end %}

  # Observe only this test's child. The open descriptor is a barrier:
  # the child has found the trusted file and the parent still owns it.
  private def opened_report_lock?(writer : Process, path : String) : Bool
    {% if flag?(:linux) %}
      directory = "/proc/#{writer.pid}/fd"
      lock = File.info(path)
      Dir.each_child(directory) do |name|
        entry = File.info?(File.join(directory, name))
        return true if entry && lock.same_file?(entry)
      end
      false
    {% else %}
      output = IO::Memory.new
      status = Process.run("/usr/sbin/lsof", ["-nP", "-p", writer.pid.to_s, "-Fn"], output: output)
      status.success? && output.to_s.lines.includes?("n#{File.realpath(path)}")
    {% end %}
  rescue File::NotFoundError
    false
  end

  private def with_waiting_cache_writer(report : String, & : String -> Nil) : Nil
    lock = "#{report}.lock"
    File.open(lock, "a", 0o600) do |owner|
      owner.flock_exclusive
      writer, output = start_default_cache("cache clear", report)
      begin
        deadline = report_lock_clock + 10.seconds
        until opened_report_lock?(writer, lock)
          fail "The cache writer must wait for the named report lock" if writer.terminated? || report_lock_clock >= deadline
          sleep 10.milliseconds
        end
        original = File.read(report)
        survey_cache("cache status", report).should contain("Source trees: 0")
        opened_report_lock?(writer, lock).should be_true
        File.read(report).should eq(original)
        yield lock
      ensure
        owner.flock_unlock
        writer.wait.success?.should be_true
        output.to_s.should contain("Source trees removed: 0")
      end
    end
  end
{% end %}

# Starts Minecart and returns the running process with its combined output.
private def start_minecart(arguments : Array(String), directory : String = tmp_path, settings = {} of String => String) : {Process, IO::Memory}
  output = IO::Memory.new
  env = {"CRYSTAL_PATH" => Shards::Specs.crystal_path, "SHARDS_CACHE_PATH" => cache}.merge(settings)
  {Process.new("minecart", arguments + ["--no-color"], env: env, chdir: directory, output: output, error: output), output}
end

private def should_succeed(started : {Process, IO::Memory}) : Nil
  process, output = started
  status = process.wait
  fail "minecart failed: #{output}" unless status.success?
end

private def should_hold_installed_copy(project : String, shard : String, version : String) : Nil
  stored = store_path("trees", tree_id_of(shard, version), "files")
  Shards::Checksum.compute(File.join(project, "lib", shard)).should eq(Shards::Checksum.compute(stored))
end

describe "Shards::Commands::Cache", tags: %w[git] do
  before_each { Shards::Helpers.rm_rf(cache) }

  describe "#run" do
    it "shows the number and size of the stored trees and the limits" do
      minecart("cache").should contain("Source trees: 0, 0.0B, in #{File.join(cache, "minecart-trees")}\n")
      minecart("install", create_project("web"))

      output = minecart("cache status")
      # The tree's directories, its files and its record, in blocks of 4096 bytes.
      output.should match(/^Source trees: 1, \d+\.\dkB, in /)
      output.should contain("Limits: 30 days without use, 5.0GB (SHARDS_CACHE_TREES_MAX_DAYS, SHARDS_CACHE_TREES_MAX_MB)")
      stored_tree_ids.should eq([tree_id_of("web", "2.1.0")])
    end

    context "at the boundary of a read-only lookup" do
      it "shows the explicit location without creating the missing directory" do
        File.exists?(cache).should be_false
        minecart("cache status").should contain("Source trees: 0, 0.0B, in #{File.join(cache, "minecart-trees")}")
        File.exists?(cache).should be_false
      end
    end

    context "just past the boundary of a status request" do
      it "refuses a trailing command before opening an absent cache" do
        error = expect_raises(FailedCommand) { minecart("cache status clear") }
        error.stdout.should contain("Unexpected argument for cache status: clear. Use: minecart cache [status|clear]")
        File.exists?(cache).should be_false
      end
    end

    {% unless flag?(:windows) %}
      {% if flag?(:linux) || flag?(:darwin) %}
        describe "default writer under a trusted registry lock" do
          it "reads the sibling's last settings after waiting for its lock" do
            report = File.join(application_path, "stores.json")
            File.write(report, %({"git":"/before"}))
            initial = File.info(report)
            with_waiting_cache_writer(report) do |_lock|
              File.info(report).same_file?(initial).should be_true
              File.read(report).should eq(%({"git":"/before"}))
              File.write(report, %({"git":"/after","minecart_trees":{"/other":"/saved"}}))
              File.info(report).same_file?(initial).should be_true
            end
            File.info(report).same_file?(initial).should be_false
            final = Shards::StoreLocations.from_json(File.read(report))
            final.json_unmapped["git"].as_s.should eq("/after")
            final.minecart_trees.should eq({"/other" => "/saved", "/" => File.join(application_path, "shards", "minecart-trees")})
          end

          context "just past the boundary of a trusted lock" do
            {"replace", "unlink", "change permissions"}.each do |event|
              it "preserves the report when we #{event} on a lock held across publication" do
                report = File.join(application_path, "stores.json")
                previous = %({"git":"/current"})
                File.write(report, previous)
                before = File.info(report)
                with_waiting_cache_writer(report) do |lock|
                  case event
                  when "replace"
                    original = File.info(lock)
                    File.rename(lock, "#{lock}.old")
                    File.write(lock, "")
                    File.info(lock).same_file?(original).should be_false
                  when "unlink"
                    File.delete(lock)
                    File.exists?(lock).should be_false
                  when "change permissions"
                    File.chmod(lock, 0o620)
                    (File.info(lock).permissions.value & 0o020).should eq(0o020)
                  end
                  File.info(report).same_file?(before).should be_true
                  File.read(report).should eq(previous)
                end
                File.info(report).same_file?(before).should be_true
                File.read(report).should eq(previous)
              end
            end
          end
        end
      {% end %}

      context "just past the boundary of a trusted registry lock" do
        it "finishes a default cache write while another process owns an untrusted lock" do
          report = File.join(application_path, "stores.json")
          lock = "#{report}.lock"
          File.write(report, "{}")
          original = File.info(report)
          File.open(lock, "a") do |other|
            other.chmod(0o622)
            other.flock_exclusive
            process, output = start_default_cache("cache clear", report)
            finished = Channel(Process::Status).new(1)
            spawn { finished.send(process.wait) }
            select
            when result = finished.receive
              result.success?.should be_true
              output.to_s.should contain("Source trees removed: 0")
            when timeout(5.seconds)
              other.flock_unlock
              finished.receive
              fail "A shared lock blocked the cache command"
            end
            File.info(report).same_file?(original).should be_true
          end
          File.read(report).should eq("{}")
        end
      end

      describe "status without an explicit cache" do
        {"cache", "cache status"}.each do |command|
          context "at the first survey" do
            it "leaves the settings and missing cache absent for #{command}" do
              report = File.join(application_path, "stores.json")
              survey_cache(command, report).should contain("Source trees: 0, 0.0B")
              File.exists?(report).should be_false
              File.exists?("#{report}.lock").should be_false
              File.exists?(File.join(application_path, "shards")).should be_false
            end
          end

          context "after an automatic writer" do
            it "preserves the previous report and its identity for #{command}" do
              report = File.join(application_path, "stores.json")
              previous = %({"git":"/shared","minecart_trees":{"/":"/previous"}})
              File.write(report, previous)
              Dir.mkdir_p(File.join(application_path, "shards", "minecart-trees"))
              original = File.info(report)
              survey_cache(command, report).should contain("Source trees: 0, 0.0B, in #{File.join(application_path, "shards", "minecart-trees")}")
              File.info(report).same_file?(original).should be_true
              File.read(report).should eq(previous)
              File.exists?("#{report}.lock").should be_false
            end
          end
        end
      end
    {% end %}
  end

  it "clears the stored trees, and the next install stores what it needs again" do
    project = create_project("web")
    minecart("cache clear").should contain("Source trees removed: 0, 0.0B")
    minecart("install", project)

    output = minecart("cache clear")
    output.should match(/^Source trees removed: 1, \d+\.\dkB$/m)
    output.should_not contain("kept")
    stored_tree_ids.should be_empty
    staging_entries.should be_empty

    minecart("install", project)
    stored_tree_ids.should eq([tree_id_of("web", "2.1.0")])
  end

  it "refuses an unknown subcommand" do
    error = expect_raises(FailedCommand) { minecart("cache prune") }
    error.stdout.should contain("Unknown cache subcommand: prune. Use: status, clear")
  end

  {"status", "clear"}.each do |subcommand|
    it "refuses an extra argument to #{subcommand} and touches no tree" do
      minecart("install", create_project("web"))
      {"web", "clear"}.each do |extra|
        error = expect_raises(FailedCommand) { minecart("cache #{subcommand} #{extra}") }
        error.stdout.should contain("Unexpected argument for cache #{subcommand}: #{extra}. Use: minecart cache [status|clear]")
        error.stdout.should_not contain("Source trees")
      end
      stored_tree_ids.should eq([tree_id_of("web", "2.1.0")])
    end

    it "refuses an unknown flag to #{subcommand} and touches no tree" do
      minecart("install", create_project("web"))
      {"#{subcommand} --dry-run", "--dry-run #{subcommand}", "#{subcommand} -n", "#{subcommand} -- --dry-run"}.each do |arguments|
        error = expect_raises(FailedCommand) { minecart("cache #{arguments}") }
        flag = arguments.includes?("--dry-run") ? "--dry-run" : "-n"
        error.stdout.should contain("Unknown option for cache: #{flag}. Use: minecart cache [status|clear]")
        error.stdout.should_not contain("Source trees")
      end
      stored_tree_ids.should eq([tree_id_of("web", "2.1.0")])
    end
  end

  it "refuses an unknown flag without a subcommand, and accepts the general options" do
    minecart("install", create_project("web"))
    error = expect_raises(FailedCommand) { minecart("cache --dry-run") }
    error.stdout.should contain("Unknown option for cache: --dry-run.")

    minecart("cache clear --verbose").should contain("Source trees removed: 1")
  end

  describe "limits after an install that uses no stored tree" do
    {"SHARDS_CACHE_TREES_MAX_DAYS", "SHARDS_CACHE_TREES_MAX_MB"}.each do |setting|
      it "removes every tree when #{setting} is zero" do
        {"install", "update"}.each do |command|
          minecart("install", create_project("web"))
          stored_tree_ids.size.should eq(1)
          project = create_path_only_project

          minecart(command, project, {setting => "0"}).should contain("Removing source trees from the cache that are past its limits")

          stored_tree_ids.should be_empty
          should_hold_path_dependency(project)
        end
      end
    end

    it "applies the default limits when a pass is due" do
      minecart("install", create_project("web"))
      File.touch(store_path("locks", "#{tree_id_of("web", "2.1.0")}.lock"), Time.utc - 30.days)
      project = create_path_only_project
      minecart("install", project)
      stored_tree_ids.size.should eq(1)

      File.touch(store_path("removal.lock"), Time.utc - 1.day)
      minecart("install", project)
      stored_tree_ids.should be_empty
    end

    it "succeeds without a store and creates none" do
      project = create_path_only_project
      minecart("install", project, KEEP_ONLY_THIS_RUN)
      should_hold_path_dependency(project)
      Dir.exists?(cache).should be_false

      Dir.mkdir_p(cache)
      minecart("install", project, KEEP_ONLY_THIS_RUN)
      Dir.children(cache).should be_empty
    end

    it "cleans only the cache it would use itself" do
      home = File.join(tmp_path, "limited-xdg")
      Shards::Helpers.rm_rf(home)
      Dir.mkdir_p(home)
      minecart("install", create_project("web"))
      File.rename(cache, File.join(home, "shards"))
      trees_path = File.join(home, "shards", "minecart-trees", "trees")
      project = create_path_only_project
      settings = KEEP_ONLY_THIS_RUN.merge({"XDG_CACHE_HOME" => home, "LOCALAPPDATA" => home})

      # The first choice does not exist yet, so its store is the empty one.
      minecart("install", project, settings)
      Dir.children(trees_path).size.should eq(1)

      # A first choice below a file can never exist: the next one is used.
      {% unless flag?(:win32) %}
        blocked = File.join(project, "shard.yml", "cache")
        minecart("install", project, settings.merge({"SHARDS_CACHE_PATH" => blocked}))
        Dir.children(trees_path).should be_empty
      {% end %}
    end
  end

  describe "limits after an install" do
    it "removes the trees of other projects at zero, and keeps its own" do
      web = create_project("web")
      pg = create_project("pg")
      minecart("install", web)
      minecart("install", pg)
      stored_tree_ids.size.should eq(2)

      minecart("install", pg, KEEP_ONLY_THIS_RUN).should contain("Removing source trees from the cache that are past its limits")
      stored_tree_ids.should eq([tree_id_of("pg", "0.3.0")])

      minecart("update", web, {"SHARDS_CACHE_TREES_MAX_MB" => "0"})
      stored_tree_ids.should eq([tree_id_of("web", "2.1.0")])
      should_hold_installed_copy(web, "web", "2.1.0")
    end

    it "removes a tree unused for 30 days in the install that adds another" do
      minecart("install", create_project("web"))
      minecart("install", create_project("pg"))
      File.touch(store_path("locks", "#{tree_id_of("web", "2.1.0")}.lock"), Time.utc - 30.days)
      File.touch(store_path("locks", "#{tree_id_of("pg", "0.3.0")}.lock"), Time.utc - 29.days)

      minecart("install", create_project("shoulda"))

      stored_tree_ids.should eq([tree_id_of("pg", "0.3.0"), tree_id_of("shoulda", "0.1.0")].sort!)
    end

    it "makes one pass a day while no tree is added" do
      web = create_project("web")
      minecart("install", web)
      minecart("install", create_project("pg"))
      pass_time = File.info(store_path("removal.lock")).modification_time
      pass_time.should be_close(Time.utc, 1.minute)
      File.touch(store_path("locks", "#{tree_id_of("pg", "0.3.0")}.lock"), Time.utc - 30.days)

      minecart("install", web)
      File.info(store_path("removal.lock")).modification_time.should eq(pass_time)
      stored_tree_ids.size.should eq(2)

      File.touch(store_path("removal.lock"), Time.utc - 1.day)
      minecart("install", web)
      stored_tree_ids.should eq([tree_id_of("web", "2.1.0")])
    end

    it "leaves the pass to the project's own run when a script runs the install" do
      web = create_project("web")
      minecart("install", web)
      minecart("install", create_project("pg"), KEEP_ONLY_THIS_RUN.merge({"MINECART_NESTED_INSTALL" => "outer"}))
      stored_tree_ids.size.should eq(2)

      minecart("install", web)
      File.info(store_path("removal.lock")).modification_time.should be_close(Time.utc, 1.minute)
    end

    it "refuses a wrong limit before it installs anything" do
      {"install", "update"}.each do |command|
        project = create_project("web")
        error = expect_raises(FailedCommand) { minecart(command, project, {"SHARDS_CACHE_TREES_MAX_DAYS" => "-1"}) }
        error.stdout.should contain("SHARDS_CACHE_TREES_MAX_DAYS must be a whole number of days from 0 to 65535, not \"-1\"")
        Dir.exists?(File.join(project, "lib")).should be_false
      end
    end
  end

  {% unless flag?(:win32) %}
    describe "between processes" do
      it "keeps a tree another process uses, then clears it once that process is done" do
        minecart("install", create_project("web"))
        File.open(store_path("locks", "#{tree_id_of("web", "2.1.0")}.lock"), "a") do |lock|
          lock.flock_shared
          minecart("cache clear").should contain("Source trees kept: 1, in use or not removable")
          stored_tree_ids.size.should eq(1)
        end

        minecart("cache clear").should_not contain("kept")
        stored_tree_ids.should be_empty
      end

      it "keeps every tree of a store it cannot write, and leaves an idle lock file" do
        minecart("install", create_project("web"))
        idle_lock_path = store_path("locks", "#{"a" * 40}.lock")
        File.touch(idle_lock_path, Time.utc - 2.days)
        list_of_directories = {store_path("trees"), store_path("locks"), store_path("staging")}
        list_of_directories.each { |directory| File.chmod(directory, 0o555) }
        begin
          minecart("cache clear").should contain("Source trees kept: 1, in use or not removable")
          File.exists?(idle_lock_path).should be_true
        ensure
          list_of_directories.each { |directory| File.chmod(directory, 0o755) }
        end

        minecart("cache clear")
        stored_tree_ids.should be_empty
        File.exists?(idle_lock_path).should be_false
      end

      it "lets an install that waits for a tree being removed store it again, also when the lock file goes" do
        web = create_project("web")
        minecart("install", web)
        lock_path = store_path("locks", "#{tree_id_of("web", "2.1.0")}.lock")

        {false, true}.each do |deletes_lock_file|
          installing = File.open(lock_path, "a") do |lock|
            lock.flock_exclusive
            started = start_minecart(["install"], web)
            sleep 1.second
            started[0].terminated?.should be_false
            Shards::Helpers.rm_rf(store_path("trees", tree_id_of("web", "2.1.0")))
            File.delete(lock_path) if deletes_lock_file
            started
          end

          should_succeed(installing)
          should_hold_installed_copy(web, "web", "2.1.0")
          File.exists?(lock_path).should be_true
          staging_entries.should be_empty
        end
      end

      it "lets installs that each keep only their own trees run beside clears" do
        list_of_projects = {"web", "pg", "shoulda"}.map { |shard| create_project(shard) }
        list_of_projects.each { |project| minecart("install", project) }

        3.times do
          list_of_runs = list_of_projects.to_a.flat_map do |project|
            Shards::Helpers.rm_rf(File.join(project, "lib"))
            [start_minecart(["install"], project, KEEP_ONLY_THIS_RUN), start_minecart(["cache", "clear"])]
          end
          list_of_runs.each { |started| should_succeed(started) }
          staging_entries.should be_empty
        end

        list_of_projects.each { |project| minecart("install", project) }
        should_hold_installed_copy(list_of_projects[0], "web", "2.1.0")
        should_hold_installed_copy(list_of_projects[1], "pg", "0.3.0")
        should_hold_installed_copy(list_of_projects[2], "shoulda", "0.1.0")
      end

      it "finishes a removal that was killed half way" do
        web = create_project("web")
        minecart("install", web)
        # Enough files that the removal is still running when it is killed.
        files_path = store_path("trees", tree_id_of("web", "2.1.0"), "files")
        20_000.times { |index| File.write(File.join(files_path, "extra#{index}"), "") }

        clearing, _output = start_minecart(["cache", "clear"])
        until clearing.terminated? || !staging_entries.empty?
          sleep 1.millisecond
        end
        clearing.signal(Signal::KILL)
        clearing.wait.success?.should be_false
        stored_tree_ids.should be_empty
        staging_entries.size.should eq(1)

        minecart("install", web, KEEP_ONLY_THIS_RUN)
        staging_entries.should be_empty
        stored_tree_ids.should eq([tree_id_of("web", "2.1.0")])
        should_hold_installed_copy(web, "web", "2.1.0")
      end
    end
  {% end %}
end
