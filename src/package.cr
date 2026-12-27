require "file_utils"
require "./checksum"
require "./helpers"
require "./hand_project_lock_to_script"
require "./installed_copy_digests"
require "./installed_copy_stats"

module Shards
  class Package
    getter name : String
    getter resolver : Resolver
    getter version : Version
    getter is_override : Bool
    property checksum : String?
    # The `sha256-v2:` digest of the installed copy when it was first verified
    # in this run; scripts may run only while the copy still matches it.
    property first_verified_digest : String?
    @spec : Spec?
    @installed_spec : Spec?

    def initialize(@name, @resolver, @version, @is_override = false, @checksum : String? = nil)
    end

    def_equals @name, @resolver, @version

    def report_version
      resolver.report_version(version)
    end

    # The manifest of this version as its source (the resolver) has it. An
    # installed copy can be edited, so whether a package has scripts, what it
    # depends on and what it installs are always read from here.
    def spec
      @spec ||= resolver.spec(version)
    end

    # The installed copy's manifest, for commands that only report on what is
    # installed (`list`, `check`, `licenses`, `sbom`, `compliance-report`).
    # Nothing that decides what runs or what is locked reads it.
    def installed_spec : Spec
      @installed_spec ||= installed? ? read_installed_spec : spec
    end

    private def read_installed_spec
      path = File.join(install_path, SPEC_FILENAME)
      unless File.exists?(path)
        return resolver.spec(version)
      end

      begin
        spec = Spec.from_file(path)
        spec.version = version
        spec
      rescue error : ParseError
        error.resolver = resolver
        raise error
      end
    end

    def installed?
      return false unless File.exists?(install_path)
      if installed = Shards.info.installed[name]?
        installed.resolver == resolver && installed.version == version
      else
        false
      end
    end

    def install_path
      File.join(Shards.install_path, name)
    end

    # The checksum of the installed copy, computed with the algorithm of the
    # recorded checksum so any lock entry can be compared with it. A legacy
    # `git-tree:` entry is checked against the Git mirror's tree id instead.
    def compute_checksum : String?
      return nil unless File.exists?(install_path)

      recorded = checksum
      if recorded && recorded.starts_with?(LEGACY_GIT_TREE_PREFIX)
        return resolver.checksum_for(version)
      end
      if recorded && Checksum.legacy_sha256?(recorded)
        return Checksum.compute_legacy_sha256(install_path)
      end

      computed_checksum
    end

    # The current (`sha256-v2:`) checksum over the installed files. Callers
    # record it right after installation, before any postinstall script can
    # change the directory. During an install the digest is computed once and
    # reused until `#install` writes this copy again or a script runs (see
    # `InstalledCopyDigests`). A missing copy returns nil.
    def computed_checksum : String?
      path = install_path
      return nil unless File.exists?(path)

      InstalledCopyDigests.digest_of(path) { digest_of_installed_copy(path) }
    end

    private DECLARATION       = ".minecart-exclude"
    private DEVELOPMENT_ROOTS = %w[spec docs bench benchmarks scripts examples samples fixtures conformance fuzz spikes output .github spec_disabled active_record_analysis]

    # Reads only a regular declaration from a fresh copy or the verified source.
    private def development_roots(directory : String) : Array(String)
      path = File.join(directory, DECLARATION)
      declaration_info = File.info?(path, follow_symlinks: false)
      return [] of String unless declaration_info
      raise Error.new("Invalid .minecart-exclude") unless declaration_info.file? && declaration_info.size <= 256_u16
      list_of_roots = File.read(path).lines
      unless !list_of_roots.empty? && list_of_roots.uniq.size == list_of_roots.size &&
             list_of_roots.all? { |root| DEVELOPMENT_ROOTS.includes?(root) }
        raise Error.new("Invalid .minecart-exclude")
      end
      list_of_roots
    end

    # Legacy v1 follows links, and postinstall scripts can need any source file.
    private def keeps_full_tree? : Bool
      recorded = checksum
      return true if recorded && Checksum.legacy_sha256?(recorded)
      spec.scripts.has_key?("postinstall")
    end

    # Checks all installed bytes against the subset declared by the trusted source.
    # Only an exact match stands for the full digest, including omitted fixtures.
    private def checked_package_digest(source : GitResolver, path : String) : String
      actual = Checksum.compute(path)
      source.with_verified_tree(version) do |tree|
        list_of_roots = development_roots(tree.files_path)
        list_of_paths = tree.list_of_entry_paths.reject do |relative|
          # Checksum builds relative paths with File.join on the host platform.
          list_of_roots.includes?(Path.new(relative).parts.first)
        end
        expected = Checksum.compute_entries(tree.files_path, list_of_paths)
        expected == actual ? tree.digest : actual
      end
    end

    # The digest of the installed copy at *path*. While its stat record may
    # vouch for it (see `#stats_may_vouch?`) and every entry still reports
    # its recorded stats, the recorded digest; otherwise the copy is hashed
    # in full, and its record replaced when records may vouch.
    private def digest_of_installed_copy(path : String) : String
      source = resolver
      if source.is_a?(GitResolver) && File.exists?(File.join(path, DECLARATION)) && !keeps_full_tree?
        return checked_package_digest(source, path)
      end
      return Checksum.compute(path) unless stats_may_vouch?

      stat_records = InstalledCopyStats.in_install_path
      if digest = stat_records.digest_if_unchanged(name, path)
        return digest
      end

      tree_digest = Checksum.compute_with_stats(path)
      stat_records.record(name, tree_digest.digest, tree_digest.list_of_entry_stats)
      tree_digest.digest
    end

    # A stat record vouches for a fetched copy only during an install, before
    # any script starts in it, and only while no dependency script has ever
    # run in this install directory: neither the mark `Script.run` leaves in
    # the record file nor a postinstall record says one ran. A script, or a
    # process it leaves running, can reach every copy and the record file
    # through the shared `lib` link, in this run or a later one, so once any
    # script has run every check hashes in full, as before stat records
    # existed. Outside an install every check hashes.
    private def stats_may_vouch? : Bool
      return false if resolver.is_a?(PathResolver)
      return false unless InstalledCopyDigests.remembering?
      return false if Shards.postinstall_info.shards.each_value.any?(&.has_run)

      !InstalledCopyStats.in_install_path.a_dependency_script_has_run?
    end

    # The current (`sha256-v2:`) checksum of the files a fresh install of this
    # version writes, so postinstall output in the installed copy never enters
    # the checksum. A Git source's digest comes from the tree store, which
    # hashes each tree once; other sources are written to a temporary
    # directory and hashed there. Path dependencies are hashed where they are,
    # because their source is the directory itself.
    def pristine_checksum : String?
      source = resolver
      return computed_checksum if source.is_a?(PathResolver)
      return source.verified_tree_record(version).digest if source.is_a?(GitResolver)

      with_pristine_sources { |directory| Checksum.compute(directory) }
    end

    # The checksum of a fresh install of this version, computed with the
    # algorithm that produced *expected*, so a lock entry of any kind can be
    # compared with the source it names.
    def source_checksum_like(expected : String) : String?
      return resolver.checksum_for(version) if expected.starts_with?(LEGACY_GIT_TREE_PREFIX)
      return pristine_checksum unless Checksum.legacy_sha256?(expected)

      if resolver.is_a?(PathResolver)
        return nil unless File.exists?(install_path)
        return Checksum.compute_legacy_sha256(install_path)
      end

      with_pristine_sources(as_installed: true) { |directory| Checksum.compute_legacy_sha256(directory) }
    end

    # True when the installed copy matches a fresh copy of this version
    # (for a Git source, the tree store's verified tree)
    # under the `sha256-v2:` entry rules (mode, bytes, symlinks by link text;
    # a real top-level `lib/` included). Callers first verify the lock entry
    # against that copy under the entry's own rules. A package whose
    # source declares a postinstall script may also hold files the source
    # does not have (its script's output); every other installed copy is
    # compared against the whole checkout. VCS metadata directories and the
    # `lib` link Minecart writes are skipped on both sides. This is a
    # best-effort check: local write access is outside the threat model.
    # That covers the cache (the Git mirror and the tree store, whose records
    # are trusted while their entries keep their stats) and `lib/.shards.stats`
    # (trusted only while no dependency script has ever run here; see
    # `#stats_may_vouch?`).
    def installed_copy_matches_source? : Bool
      return true if resolver.is_a?(PathResolver)
      return false unless File.exists?(install_path)

      list_of_paths, source = source_entry_paths_and_digest
      installed = spec.scripts["postinstall"]? ? Checksum.compute_entries(install_path, list_of_paths) : computed_checksum
      installed == source
    end

    # The relative paths and the `sha256-v2:` digest of a fresh install of
    # this version: from the tree store for a Git source, from a temporary
    # checkout for any other.
    private def source_entry_paths_and_digest : {Array(String), String}
      source = resolver
      if source.is_a?(GitResolver)
        record = source.verified_tree_record(version)
        {record.list_of_entry_paths, record.digest}
      else
        with_pristine_sources { |directory| {Checksum.entry_paths(directory), Checksum.compute(directory)} }
      end
    end

    # Writes a fresh copy of this version to a temporary directory and yields
    # it. With *as_installed*, the copy also gets the `lib` link an install
    # writes (to the project install path), because a v1 `sha256:` entry was
    # computed over an installed copy and follows file links through it.
    private def with_pristine_sources(*, as_installed = false, & : String -> T) : T forall T
      directory = File.tempname("minecart-checksum-#{name}")
      begin
        resolver.install_sources(version, directory)
        if as_installed
          lib_path = File.join(directory, INSTALL_DIR)
          unless File.exists?(lib_path) || File.symlink?(lib_path)
            # A link to a missing directory would be hashed as a file by v1.
            Dir.mkdir_p(Shards.install_path)
            File.symlink(File.expand_path(Shards.install_path), lib_path)
          end
        end
        yield directory
      ensure
        Helpers.rm_rf(directory) if File.exists?(directory)
      end
    end

    def install
      Log.with_context do
        Log.context.set package: name
        digest_of_copied_tree : String? = nil

        begin
          # A copy is written only where nothing is left: an entry that
          # cannot be removed raises `PathNotRemoved` instead of ending up
          # inside the new copy.
          cleanup_install_directory
          Helpers.rm_rf!(install_path)

          # install the shard:
          source = resolver
          if source.is_a?(GitResolver)
            digest_of_copied_tree = source.install_verified_sources(version, install_path)
            list_of_roots = development_roots(install_path)
            unless list_of_roots.empty? || keeps_full_tree?
              list_of_roots.each { |root| Helpers.rm_rf!(File.join(install_path, root)) }
              # The installed subset earns the full digest only after comparison.
              digest_of_copied_tree = nil
            end
            # link the project's lib path as the shard's lib path, so the
            # dependency can access transitive dependencies:
            install_lib_path
          else
            source.install_sources(version, install_path)
            install_lib_path unless source.is_a?(PathResolver)
          end
        ensure
          InstalledCopyDigests.forget(install_path)
        end
        remember_digest_of_fresh_copy(digest_of_copied_tree) if digest_of_copied_tree
      end

      Shards.info.installed[name] = self
      Shards.info.save
    end

    # The copy was just written from a tree the store verified, so it holds
    # the store's bytes and digest (the `lib` link is not hashed). This
    # install keeps that digest until a script starts. No stats are recorded,
    # because reading them takes a walk over every entry of the fresh clone. A
    # copy without a record is hashed in full by the next install that checks
    # it, which records its stats when they may vouch (see `#stats_may_vouch?`).
    private def remember_digest_of_fresh_copy(digest : String) : Nil
      {% unless flag?(:win32) %}
        InstalledCopyDigests.digest_of(install_path) { digest } if stats_may_vouch?
      {% end %}
    end

    private def install_lib_path
      lib_path = File.join(install_path, Shards::INSTALL_DIR)
      # A shard may ship its own `lib` entry, even a link to a missing path.
      return if File.exists?(lib_path) || File.symlink?(lib_path)

      Log.debug { "Link #{Shards.install_path} to #{lib_path}" }
      Dir.mkdir_p(File.dirname(lib_path))
      target = Checksum::INSTALLED_LIB_LINK_TARGET
      File.symlink(target, lib_path)
    end

    protected def cleanup_install_directory
      InstalledCopyStats.in_install_path.forget(name)
      Log.debug { "rm -rf #{Process.quote(install_path)}" }
      Shards::Helpers.rm_rf(install_path)
    end

    # True while the installed copy is where an install put it: a real directory
    # for a fetched package, and a live link for a path dependency.
    def installed_copy_in_place? : Bool
      return File.exists?(install_path) if resolver.is_a?(PathResolver)

      info = File.info?(install_path, follow_symlinks: false)
      !info.nil? && info.directory?
    end

    # Removes the installed copy together with its `.shards.info` entry and its
    # postinstall record, so the next install fetches, verifies and builds it
    # again instead of reusing what a failed run left behind. Raises
    # `PathNotRemoved` when the copy is still there. The removal runs even when
    # a record fails to write, so a failed save cannot leave the copy behind.
    def discard_installation : Nil
      begin
        Shards.info.installed.delete(name)
        Shards.info.save

        postinstall_records = Shards.postinstall_info
        if postinstall_records.shards.delete(name)
          postinstall_records.save
        end
        InstalledCopyStats.in_install_path.forget(name)
      ensure
        Log.debug { "rm -rf #{Process.quote(install_path)}" }
        Shards::Helpers.rm_rf!(install_path)
      end
    end

    # Runs the postinstall script when it is due. Returns true when a script ran
    # (callers then check what it may have changed), false otherwise. The
    # script gets the project's locked packages for any install it runs.
    def postinstall(list_of_project_packages : Array(Package)) : Bool
      return false unless installed?
      return false unless command = spec.scripts["postinstall"]?

      if Shards.skip_postinstall?
        Log.info { "Postinstall of #{name}: #{command} (skipped)" }
        return false
      end

      script_hash = PostinstallInfo.hash_script(command)
      info = Shards.postinstall_info

      if entry = info.shards[name]?
        if entry.has_run && entry.script_hash == script_hash
          # Already run and unchanged, skip silently
          return false
        elsif entry.has_run && entry.script_hash != script_hash
          Log.warn { "Postinstall script for #{name} has changed." }
          Log.warn { "  Run `minecart run-script #{name}` to execute it." }
          info.shards[name] = PostinstallInfo::Entry.new(script_hash, has_run: false)
          info.save
          return false
        end
      end

      Log.info { "Postinstall of #{name}: #{command}" }
      HandProjectLockToScript.new(self, list_of_project_packages).perform do |env|
        Script.run(install_path, command, "postinstall", name, env)
      end
      info.shards[name] = PostinstallInfo::Entry.new(script_hash, has_run: true)
      info.save
      true
    rescue ex : Script::Error
      cleanup_install_directory
      raise ex
    end

    def run_script(name, skip)
      if installed? && (command = spec.scripts[name]?)
        if !skip
          Log.info { "#{name.capitalize} of #{self.name}: #{command}" }
          Script.run(install_path, command, name, self.name)
        else
          Log.info { "#{name.capitalize} of #{self.name}: #{command} (skipped)" }
        end
      end
    end

    def install_executables
      return if !installed? || spec.executables.empty? || Shards.skip_executables?

      Dir.mkdir_p(Shards.bin_path)

      Log.with_context do
        Log.context.set package: name
        spec.executables.each do |name|
          exe_name = find_executable_file(Path[install_path], name)
          unless exe_name
            raise Shards::Error.new("Could not find executable #{name.inspect} for #{@name.inspect}")
          end
          Log.debug { "Install #{exe_name}" }
          source = File.join(install_path, exe_name)
          destination = File.join(Shards.bin_path, File.basename(exe_name))

          if File.exists?(destination)
            next if File.same?(destination, source)
            File.delete(destination)
          end

          begin
            File.link(source, destination)
          rescue File::Error
            FileUtils.cp(source, destination)
          end
        end
      end
    end

    def find_executable_file(install_path, name)
      each_executable_path(name) do |path|
        return path if File.exists?(install_path.join(path))
      end
    end

    private def each_executable_path(name, &)
      exe = Shards::Helpers.exe(name)
      yield Path["bin", exe]
      yield Path["bin", name] unless name == exe
    end

    def to_yaml(builder)
      Dependency.new(name, resolver, version).to_yaml(builder)
    end

    def to_s(io)
      io << name << " (" << report_version << ")"
    end
  end
end
