require "./spec_helper"
require "../../src/package"
require "../../src/script"
require "../../src/installed_copy_digests"
require "../support/count_tree_hashes"

private PACKAGE_ROOTS = %w[spec docs bench benchmarks scripts examples samples fixtures conformance fuzz spikes output .github spec_disabled active_record_analysis]

private def resolver(name)
  Shards::PathResolver.new(name, git_path(name))
end

private def git_resolver(name)
  Shards::GitResolver.new(name, git_path(name))
end

# A resolver that reads the tree id an earlier read of the mirror returned,
# as a run does when another install moves the tag in between.
private class TreeIdReadEarlierGitResolver < Shards::GitResolver
  class_property tree_id_read_earlier = ""

  def tree_hash_for(version : Shards::Version) : String
    TreeIdReadEarlierGitResolver.tree_id_read_earlier
  end
end

# Installs *package*, then reads its digest in a second install, which hashes
# the copy and records its stats.
private def install_and_record_stats(package : Shards::Package) : Nil
  Shards::InstalledCopyDigests.remember_during { package.install }
  Shards::InstalledCopyDigests.remember_during { package.computed_checksum }
end

module Shards
  describe Package do
    before_each do
      create_path_repository "library", "1.2.3"
      create_git_repository "repo", "0.1.2", "0.1.3"
    end

    describe "#install" do
      it "package contents keep the full source and verify every installed entry" do
        create_file "repo", ".minecart-exclude", "spec\ndocs\n"
        create_file "repo", "spec/data", "fixture"
        create_file "repo", "docs/guide", "manual"
        create_file "repo", File.join("src", "spec", "data"), "runtime"
        create_file "repo", File.join("spec", "nested", "data"), "nested fixture"
        create_file "repo", "special", "neighbor"
        create_git_release "repo", "0.1.4"
        package = Package.new("repo", git_resolver("repo"), version "0.1.4")
        digest = package.pristine_checksum
        package.install
        File.exists?(install_path("repo", "spec")).should be_false
        File.exists?(install_path("repo", "docs")).should be_false
        File.read(install_path("repo", "special")).should eq("neighbor")
        runtime = install_path("repo", "src/spec/data")
        File.read(runtime).should eq("runtime")
        package.computed_checksum.should eq(digest)
        package.installed_copy_matches_source?.should be_true
        File.write(runtime, "changed")
        package.installed_copy_matches_source?.should be_false
        File.delete(runtime)
        package.installed_copy_matches_source?.should be_false
        package.install
        File.write(install_path("repo", "extra"), "extra")
        package.installed_copy_matches_source?.should be_false
        package.install
        File.write(install_path("repo", ".minecart-exclude"), "src\n")
        package.installed_copy_matches_source?.should be_false
      end

      context "at the boundary of one exclusion" do
        it "keeps an omitted fixture in the source checksum" do
          create_file "repo", ".minecart-exclude", "spec"
          create_file "repo", "spec/data", "one"
          create_git_commit "repo"
          create_git_tag "repo", "v0.1.4"
          create_file "repo", "spec/data", "two"
          create_git_commit "repo"
          create_git_tag "repo", "v0.1.5"
          first = Package.new("repo", git_resolver("repo"), version "0.1.4")
          second = Package.new("repo", git_resolver("repo"), version "0.1.5")
          first.install
          File.exists?(install_path("repo", "spec")).should be_false
          first.computed_checksum.should_not eq(second.pristine_checksum)
        end
      end

      context "at the boundary of all development roots" do
        {"\n" => 137_u8, "\r\n" => 152_u8}.each do |separator, bytes|
          it "accepts all fifteen roots in #{bytes} bytes" do
            declaration = PACKAGE_ROOTS.join(separator) + separator
            declaration.bytesize.should eq(bytes)
            create_file "repo", ".minecart-exclude", declaration
            PACKAGE_ROOTS.each { |root| create_file "repo", File.join(root, "data"), root }
            create_file "repo", "src/docs/about", "runtime"
            create_git_release "repo", "0.1.4"
            package = Package.new("repo", git_resolver("repo"), version "0.1.4")
            digest = package.pristine_checksum
            package.install
            PACKAGE_ROOTS.each { |root| File.exists?(install_path("repo", root)).should be_false }
            File.read(install_path("repo", "src/docs/about")).should eq("runtime")
            package.computed_checksum.should eq(digest)
            package.installed_copy_matches_source?.should be_true
          end
        end

        it "accepts a missing declared folder without discarding a similarly named file" do
          create_file "repo", ".minecart-exclude", "docs"
          create_file "repo", "docs.txt", "needed"
          create_git_release "repo", "0.1.4"
          package = Package.new("repo", git_resolver("repo"), version "0.1.4")
          package.install
          File.read(install_path("repo", "docs.txt")).should eq("needed")
          package.installed_copy_matches_source?.should be_true
        end
      end

      context "just past the boundary of a declaration" do
        {
          "a sixteenth line" => PACKAGE_ROOTS.join("\n") + "\nspec\n",
          "a 153rd byte"     => PACKAGE_ROOTS.join("\r\n") + "\r\nx",
          "an empty line"    => "spec\n\ndocs",
          "an invalid byte"  => "spec\n" + String.new(Bytes[0xff]),
        }.each do |label, declaration|
          it "refuses #{label} before removing a single root" do
            create_file "repo", ".minecart-exclude", declaration
            create_file "repo", "spec/data", "fixture"
            create_git_release "repo", "0.1.4"
            package = Package.new("repo", git_resolver("repo"), version "0.1.4")
            expect_raises(Error, "Invalid .minecart-exclude") { package.install }
            File.read(install_path("repo", "spec/data")).should eq("fixture")
          end
        end

        it "refuses a directory where the declaration should be" do
          create_file "repo", ".minecart-exclude/list", "spec"
          create_file "repo", "spec/data", "fixture"
          create_git_release "repo", "0.1.4"
          package = Package.new("repo", git_resolver("repo"), version "0.1.4")
          expect_raises(Error, "Invalid .minecart-exclude") { package.install }
          File.read(install_path("repo", "spec/data")).should eq("fixture")
        end

        it "validates a declaration before keeping a postinstall copy complete" do
          create_file "repo", ".minecart-exclude", "spec\nsrc"
          create_file "repo", "spec/data", "fixture"
          create_git_release "repo", "0.1.4", {scripts: {postinstall: "true"}}
          package = Package.new("repo", git_resolver("repo"), version "0.1.4")
          expect_raises(Error, "Invalid .minecart-exclude") { package.install }
          File.read(install_path("repo", "spec/data")).should eq("fixture")
        end
      end

      it "accepts an older install with the declaration and the whole source tree" do
        create_file "repo", ".minecart-exclude", "spec"
        create_file "repo", "spec/data", "fixture"
        create_git_release "repo", "0.1.4"
        source = git_resolver("repo")
        package = Package.new("repo", source, version "0.1.4")
        source.install_sources(package.version, package.install_path)
        File.read(install_path("repo", "spec/data")).should eq("fixture")
        full = package.pristine_checksum
        package.computed_checksum.should eq(full)
        package.installed_copy_matches_source?.should be_true
        File.write(install_path("repo", "spec/data"), "edited")
        package.installed_copy_matches_source?.should be_false
        package.install
        File.exists?(install_path("repo", "spec")).should be_false
        package.computed_checksum.should eq(full)
      end

      it "earns the full digest after trimming, forgets on reinstall and stops at script start" do
        create_file "repo", ".minecart-exclude", "spec"
        create_file "repo", "spec/data", "fixture"
        create_file "repo", "src/kept", "runtime"
        create_git_release "repo", "0.1.4"
        package = Package.new("repo", git_resolver("repo"), version "0.1.4")
        path = package.install_path
        kept = File.join(path, "src/kept")
        digest = package.pristine_checksum
        InstalledCopyDigests.remembered?(path).should be_false
        InstalledCopyDigests.remember_during do
          package.install
          InstalledCopyDigests.remembered?(path).should be_false
          File.exists?(File.join(path, "spec")).should be_false
          File.write(kept, "tampered")
          InstalledCopyDigests.remembered?(path).should be_false
          package.installed_copy_matches_source?.should be_false
          package.computed_checksum.should eq(Checksum.compute(path))
          package.computed_checksum.should_not eq(digest)
          InstalledCopyDigests.remembered?(path).should be_true
          package.install
          package.install_path.should eq(path)
          File.read(kept).should eq("runtime")
          InstalledCopyDigests.remembered?(path).should be_false
          InstalledCopyDigests.remember_during do
            InstalledCopyDigests.remembered?(path).should be_false
            package.computed_checksum.should eq(digest)
            InstalledCopyDigests.remembered?(path).should be_true
          end
          InstalledCopyDigests.remembered?(path).should be_true
          package.installed_copy_matches_source?.should be_true
          InstalledCopyDigests.stop_remembering
          InstalledCopyDigests.remembered?(path).should be_false
          File.write(kept, "script changed this")
          package.installed_copy_matches_source?.should be_false
          InstalledCopyDigests.remembered?(path).should be_false
        end
        InstalledCopyDigests.remembered?(path).should be_false
        InstalledCopyDigests.remember_during do
          package.installed_copy_matches_source?.should be_false
          package.install
          InstalledCopyDigests.remembered?(path).should be_false
          package.computed_checksum.should eq(digest)
          InstalledCopyDigests.remembered?(path).should be_true
        end
        InstalledCopyDigests.remembered?(path).should be_false
      end

      it "checks the retained path through a rename, move, move with replacement and restoration" do
        create_file "repo", ".minecart-exclude", "spec"
        create_file "repo", "spec/data", "fixture"
        create_file "repo", "src/kept", "runtime"
        create_git_release "repo", "0.1.4"
        package = Package.new("repo", git_resolver("repo"), version "0.1.4")
        package.install
        original = install_path("repo", "src/kept")
        renamed = install_path("repo", "src/renamed")
        moved = install_path("repo", "kept")
        package.installed_copy_matches_source?.should be_true
        File.rename(original, renamed)
        package.installed_copy_matches_source?.should be_false
        File.rename(renamed, original)
        package.installed_copy_matches_source?.should be_true
        File.rename(original, moved)
        package.installed_copy_matches_source?.should be_false
        File.write(original, "replacement")
        package.installed_copy_matches_source?.should be_false
        File.delete(original)
        File.rename(moved, original)
        package.installed_copy_matches_source?.should be_true
        File.delete(original)
        File.write(original, "runtime")
        package.installed_copy_matches_source?.should be_true
      end

      it "keeps the complete tree without a rule" do
        create_file "repo", "spec/data", "fixture"
        create_git_release "repo", "0.1.4"
        package = Package.new("repo", git_resolver("repo"), version "0.1.4")
        package.install
        File.read(install_path("repo", "spec/data")).should eq("fixture")
      end

      context "just past the boundary of valid root names" do
        it "refuses traversal" do
          create_file "repo", ".minecart-exclude", "../spec"
          create_git_release "repo", "0.1.4"
          package = Package.new("repo", git_resolver("repo"), version "0.1.4")
          expect_raises(Error, "Invalid .minecart-exclude") { package.install }
        end
      end

      ["", "specs", "spec\nspec", "spec\n../src", "src", "s" * 257].each do |invalid|
        it "rejects the invalid rule #{invalid.inspect} before trimming" do
          create_file "repo", ".minecart-exclude", invalid
          create_file "repo", "spec/data", "fixture"
          create_git_release "repo", "0.1.4"
          package = Package.new("repo", git_resolver("repo"), version "0.1.4")
          expect_raises(Error, "Invalid .minecart-exclude") { package.install }
          File.read(install_path("repo", "spec/data")).should eq("fixture")
        end
      end

      {% unless flag?(:win32) %}
        it "refuses a symlink declaration" do
          File.symlink("shard.yml", File.join(git_path("repo"), ".minecart-exclude"))
          create_git_release "repo", "0.1.4"
          package = Package.new("repo", git_resolver("repo"), version "0.1.4")
          expect_raises(Error, "Invalid .minecart-exclude") { package.install }
        end
      {% end %}

      it "keeps postinstall inputs and v1 copies complete" do
        create_file "repo", ".minecart-exclude", "spec"
        create_file "repo", "spec/data", "fixture"
        create_git_release "repo", "0.1.4"
        create_git_release "repo", "0.1.5", {scripts: {postinstall: "true"}}
        legacy = Package.new("repo", git_resolver("repo"), version("0.1.4"), checksum: "sha256:" + "a" * 64)
        legacy.install
        File.read(install_path("repo", "spec/data")).should eq("fixture")
        scripted = Package.new("repo", git_resolver("repo"), version "0.1.5")
        scripted.install
        File.read(install_path("repo", "spec/data")).should eq("fixture")
      end

      it "keeps a path dependency intact" do
        create_file "library", ".minecart-exclude", "spec"
        create_file "library", "spec/data", "fixture"
        Package.new("library", resolver("library"), version "1.2.3").install
        File.read(install_path("library", "spec/data")).should eq("fixture")
      end
    end

    it "installs" do
      package = Package.new("library", resolver("library"), version "1.2.3")
      package.installed?.should be_false
      package.install
      package.installed?.should be_true
    end

    it "reads spec from the source, never from an edited installed copy" do
      package = Package.new("repo", git_resolver("repo"), version "0.1.2")
      package.install

      File.open(install_path("repo", "shard.yml"), "a") do |f|
        f.puts "license: FOO"
      end

      package.spec.license.should_not eq("FOO")
      package.installed_spec.license.should eq("FOO")
    end

    it "fallback to resolver to read the installed spec" do
      package = Package.new("repo", git_resolver("repo"), version "0.1.2")
      package.install
      File.delete install_path("repo", "shard.yml")
      package.installed_spec.version.should eq(version "0.1.2")
    end

    it "reads spec from resolver if not installed" do
      package = Package.new("repo", git_resolver("repo"), version "0.1.3")
      package.install

      package = Package.new("repo", git_resolver("repo"), version "0.1.2")
      package.spec.original_version.should eq(version "0.1.2")
    end

    it "different version is not installed" do
      package = Package.new("library", resolver("library"), version "1.2.3")
      package.install

      package2 = Package.new("library", resolver("library"), version "2.0.0")
      package2.installed?.should be_false
    end

    it "different resolver is not installed" do
      package = Package.new("library", resolver("library"), version "1.2.3")
      package.install

      package2 = Package.new("library", resolver("foo"), version "1.2.3")
      package2.installed?.should be_false
    end

    it "not installed if missing target" do
      package = Package.new("library", resolver("library"), version "1.2.3")
      package.install

      Shards::Helpers.rm_rf(install_path("library"))
      package.installed?.should be_false
    end

    it "cleanups target before installing" do
      Dir.mkdir_p(install_path)
      File.touch(install_path("library"))
      package = Package.new("library", resolver("library"), version "1.2.3")
      package.install

      File.symlink?(install_path("library")).should be_true
    end
    describe "#computed_checksum with stat records" do
      it "keeps the store's digest of a fresh copy, so the first check hashes nothing" do
        InstalledCopyDigests.remember_during do
          package = Package.new("repo", git_resolver("repo"), version "0.1.2")
          package.install
          Checksum.count_of_tree_hashes = 0_u32

          package.computed_checksum.should eq(package.pristine_checksum)
          {% unless flag?(:win32) %}
            Checksum.count_of_tree_hashes.should eq(0)
          {% end %}
        end
      end

      {% unless flag?(:win32) %}
        it "asks for no stats of a fresh copy in the install that wrote it, and hashes it once a script started" do
          InstalledCopyDigests.remember_during do
            package = Package.new("repo", git_resolver("repo"), version "0.1.2")
            EntryStat.list_of_stated_paths.clear
            package.install
            Checksum.list_of_stat_compared_paths.clear

            2.times { package.computed_checksum.should eq(package.pristine_checksum) }
            EntryStat.list_of_stated_paths.should_not be_empty
            EntryStat.list_of_stated_paths.none?(&.starts_with?(package.install_path)).should be_true
            Checksum.list_of_stat_compared_paths.should_not contain(package.install_path)

            Checksum.count_of_tree_hashes = 0_u32
            InstalledCopyDigests.stop_remembering
            package.computed_checksum
            Checksum.count_of_tree_hashes.should eq(1)
          end
        end

        it "hashes a fresh copy in full when a script has run in this lib before" do
          InstalledCopyDigests.remember_during do
            Dir.mkdir_p(install_path)
            InstalledCopyStats.in_install_path.record_that_a_dependency_script_runs
            package = Package.new("repo", git_resolver("repo"), version "0.1.2")
            package.install
            Checksum.count_of_tree_hashes = 0_u32

            package.computed_checksum.should eq(package.pristine_checksum)
            Checksum.count_of_tree_hashes.should eq(1)
          end
        end

        it "hashes an unchanged copy in full in the next install, and reads its record in the ones after" do
          package = Package.new("repo", git_resolver("repo"), version "0.1.2")
          InstalledCopyDigests.remember_during { package.install }
          digest = Checksum.compute(package.install_path)

          {1, 0, 0}.each do |expected_count_of_hashes|
            Checksum.count_of_tree_hashes = 0_u32
            InstalledCopyDigests.remember_during do
              Package.new("repo", git_resolver("repo"), version "0.1.2").computed_checksum.should eq(digest)
            end
            Checksum.count_of_tree_hashes.should eq(expected_count_of_hashes)
          end
        end

        it "drops the record of a copy it writes again, so the next install hashes the new copy" do
          package = Package.new("repo", git_resolver("repo"), version "0.1.2")
          install_and_record_stats(package)
          InstalledCopyDigests.remember_during { package.install }

          Checksum.count_of_tree_hashes = 0_u32
          InstalledCopyDigests.remember_during { package.computed_checksum }
          Checksum.count_of_tree_hashes.should eq(1)
        end
      {% end %}

      it "catches a change made to a fresh copy before its stats were ever recorded" do
        package = Package.new("repo", git_resolver("repo"), version "0.1.2")
        InstalledCopyDigests.remember_during { package.install }
        digest = Checksum.compute(package.install_path)
        path = install_path("repo", "shard.yml")
        modified_at = File.info(path).modification_time

        File.write(path, File.read(path).sub("name", "nome"))
        File.utime(modified_at, modified_at, path)

        InstalledCopyDigests.remember_during do
          package.computed_checksum.should_not eq(digest)
          package.installed_copy_matches_source?.should be_false
        end
      end

      describe "when the copy changed after its stats were recorded" do
        it "hashes in full after bytes were appended, then records the new stats" do
          package = Package.new("repo", git_resolver("repo"), version "0.1.2")
          install_and_record_stats(package)
          digest = Checksum.compute(package.install_path)

          File.open(install_path("repo", "shard.yml"), "a", &.print("license: MIT\n"))
          Checksum.count_of_tree_hashes = 0_u32
          edited = InstalledCopyDigests.remember_during { package.computed_checksum }

          edited.should_not eq(digest)
          edited.should eq(Checksum.compute(package.install_path))
          Checksum.count_of_tree_hashes = 0_u32
          InstalledCopyDigests.remember_during { package.computed_checksum }.should eq(edited)
          {% unless flag?(:win32) %}
            Checksum.count_of_tree_hashes.should eq(0)
          {% end %}
        end

        it "hashes in full after same-size bytes were written and the old modification time set back" do
          package = Package.new("repo", git_resolver("repo"), version "0.1.2")
          install_and_record_stats(package)
          digest = Checksum.compute(package.install_path)
          path = install_path("repo", "shard.yml")
          original = File.read(path)
          modified_at = File.info(path).modification_time

          File.write(path, original.sub("name", "nome"))
          File.utime(modified_at, modified_at, path)

          InstalledCopyDigests.remember_during { package.computed_checksum }.should_not eq(digest)
        end

        it "hashes in full after a file was added, and after one was removed" do
          package = Package.new("repo", git_resolver("repo"), version "0.1.2")
          install_and_record_stats(package)
          digest = Checksum.compute(package.install_path)

          File.write(install_path("repo", "added.cr"), "")
          added = InstalledCopyDigests.remember_during { package.computed_checksum }
          added.should_not eq(digest)
          added.should eq(Checksum.compute(package.install_path))

          File.delete(install_path("repo", "added.cr"))
          File.delete(install_path("repo", "shard.yml"))
          removed = InstalledCopyDigests.remember_during { package.computed_checksum }
          removed.should eq(Checksum.compute(package.install_path))
          removed.should_not eq(digest)
        end
      end

      it "hashes in full outside an install, once a script started, and for a package whose script ran" do
        package = Package.new("repo", git_resolver("repo"), version "0.1.2")
        install_and_record_stats(package)

        Checksum.count_of_tree_hashes = 0_u32
        package.computed_checksum
        Checksum.count_of_tree_hashes.should eq(1)

        InstalledCopyDigests.remember_during do
          InstalledCopyDigests.stop_remembering
          package.computed_checksum
          package.computed_checksum
        end
        Checksum.count_of_tree_hashes.should eq(3)

        Shards.postinstall_info.shards["repo"] = PostinstallInfo::Entry.new("script", has_run: true)
        begin
          InstalledCopyDigests.remember_during { package.computed_checksum }
          Checksum.count_of_tree_hashes.should eq(4)
        ensure
          Shards.postinstall_info.shards.delete("repo")
        end
      end

      it "hashes in full once any dependency's postinstall script has run in this install directory" do
        package = Package.new("repo", git_resolver("repo"), version "0.1.2")
        install_and_record_stats(package)

        Shards.postinstall_info.shards["other"] = PostinstallInfo::Entry.new("script", has_run: true)
        begin
          Checksum.count_of_tree_hashes = 0_u32
          InstalledCopyDigests.remember_during { package.computed_checksum }
          Checksum.count_of_tree_hashes.should eq(1)
        ensure
          Shards.postinstall_info.shards.delete("other")
        end

        Shards.postinstall_info.shards["other"] = PostinstallInfo::Entry.new("script", has_run: false)
        begin
          Checksum.count_of_tree_hashes = 0_u32
          InstalledCopyDigests.remember_during { package.computed_checksum }
          {% unless flag?(:win32) %}
            Checksum.count_of_tree_hashes.should eq(0)
          {% end %}
        ensure
          Shards.postinstall_info.shards.delete("other")
        end
      end

      it "keeps hashing in full after a script ran, even once its postinstall record is reset or removed" do
        package = Package.new("repo", git_resolver("repo"), version "0.1.2")
        install_and_record_stats(package)
        Script.run(package.install_path, "true", "postinstall", "other")

        # A changed script command resets the record; a discarded package
        # deletes it. Neither clears the mark the run left.
        Shards.postinstall_info.shards["other"] = PostinstallInfo::Entry.new("changed", has_run: false)
        begin
          Checksum.count_of_tree_hashes = 0_u32
          InstalledCopyDigests.remember_during { package.computed_checksum }
          InstalledCopyDigests.remember_during { package.computed_checksum }
          Checksum.count_of_tree_hashes.should eq(2)
        ensure
          Shards.postinstall_info.shards.delete("other")
        end

        Checksum.count_of_tree_hashes = 0_u32
        InstalledCopyDigests.remember_during { package.computed_checksum }
        Checksum.count_of_tree_hashes.should eq(1)
      end

      {% if flag?(:darwin) %}
        it "refuses to reinstall over an entry it cannot remove, and records nothing" do
          package = Package.new("repo", git_resolver("repo"), version "0.1.2")
          install_and_record_stats(package)
          stats_path = File.join(Shards.install_path, INSTALLED_COPY_STATS_FILENAME)
          File.read(stats_path).should contain(%("repo"))
          planted = install_path("repo", "planted", "kept.cr")
          Dir.mkdir_p(File.dirname(planted))
          File.write(planted, "# planted\n")
          Process.run("chflags", ["uchg", planted]).success?.should be_true
          begin
            expect_raises(PathNotRemoved) do
              InstalledCopyDigests.remember_during { package.install }
            end
            File.read(stats_path).should_not contain(%("repo"))
          ensure
            Process.run("chflags", ["nouchg", planted])
          end
        end
      {% end %}

      it "drops the record when Minecart removes or rewrites the copy" do
        package = Package.new("repo", git_resolver("repo"), version "0.1.2")
        install_and_record_stats(package)
        stats_path = File.join(Shards.install_path, INSTALLED_COPY_STATS_FILENAME)
        {% unless flag?(:win32) %}
          File.read(stats_path).should contain(%("repo"))
        {% end %}

        package.discard_installation

        File.read(stats_path).should_not contain(%("repo")) if File.exists?(stats_path)
      end
    end

    describe "#pristine_checksum" do
      it "takes a Git source's digest from the tree store, extracting the tree once" do
        package = Package.new("repo", git_resolver("repo"), version "0.1.2")
        package.install
        digest = package.pristine_checksum.should_not be_nil
        digest.should eq(Checksum.compute(package.install_path))

        tree_id = git_resolver("repo").tree_hash_for(version "0.1.2")
        stored = File.join(TreeStore.in_cache.files_path(tree_id), "shard.yml")
        stored_before = File.info(stored)

        Package.new("repo", git_resolver("repo"), version "0.1.2").pristine_checksum.should eq(digest)
        File.info(stored).same_file?(stored_before).should be_true
      end

      {% unless flag?(:win32) %}
        it "checks the source out to a temporary directory when the cache cannot be written" do
          package = Package.new("repo", git_resolver("repo"), version "0.1.2")
          package.install
          digest = package.pristine_checksum
          store_root = TreeStore.in_cache.root
          Helpers.rm_rf(store_root)
          Dir.mkdir_p(store_root)
          File.chmod(store_root, 0o555)
          begin
            Package.new("repo", git_resolver("repo"), version "0.1.2").pristine_checksum.should eq(digest)
            Dir.children(store_root).should be_empty
          ensure
            File.chmod(store_root, 0o755)
          end
        end
      {% end %}

      it "stores the content of the tree id it read, even when the tag moved after that read" do
        source = git_path("repo")
        tree_id_read_earlier = run("git -C #{Process.quote(source)} rev-parse #{Process.quote("v0.1.2^{tree}")}").strip
        GitResolver.new("repo", source).tree_hash_for(version "0.1.2").should eq(tree_id_read_earlier)
        create_file "repo", "moved.cr", "# only after the tag moved\n"
        create_git_commit "repo", "move the tag"
        run "git -C #{Process.quote(source)} tag -f v0.1.2"

        TreeIdReadEarlierGitResolver.tree_id_read_earlier = tree_id_read_earlier
        resolver = TreeIdReadEarlierGitResolver.new("repo", source)
        # Another install moves the tag in the shared cache meanwhile.
        GitResolver.new("repo", source).tree_hash_for(version "0.1.2").should_not eq(tree_id_read_earlier)
        resolver.with_verified_tree(version "0.1.2") do |tree|
          tree.record.tree_id.should eq(tree_id_read_earlier)
          File.exists?(File.join(tree.files_path, "moved.cr")).should be_false
          tree.list_of_entry_paths.should_not contain("moved.cr")
        end
      end

      {% unless flag?(:win32) %}
        it "verifies the stored tree once per install, and at every check outside one or after a script" do
          package = Package.new("repo", git_resolver("repo"), version "0.1.2")
          package.install
          files_path = TreeStore.in_cache.files_path(git_resolver("repo").tree_hash_for(version "0.1.2"))
          Checksum.list_of_stat_compared_paths.clear

          InstalledCopyDigests.remember_during do
            digest = package.pristine_checksum
            package.installed_copy_matches_source?.should be_true
            Package.new("repo", git_resolver("repo"), version "0.1.2").pristine_checksum.should eq(digest)
            Checksum.list_of_stat_compared_paths.count(files_path).should eq(1)

            InstalledCopyDigests.stop_remembering
            package.pristine_checksum.should eq(digest)
            Checksum.list_of_stat_compared_paths.count(files_path).should eq(2)
          end

          package.pristine_checksum
          package.pristine_checksum
          Checksum.list_of_stat_compared_paths.count(files_path).should eq(4)
        end

        it "reuses the tree an install just copied for that install's checks" do
          InstalledCopyDigests.remember_during do
            package = Package.new("repo", git_resolver("repo"), version "0.1.2")
            package.install
            files_path = TreeStore.in_cache.files_path(git_resolver("repo").tree_hash_for(version "0.1.2"))
            Checksum.list_of_stat_compared_paths.clear
            package.pristine_checksum.should eq(Checksum.compute(package.install_path))
            package.installed_copy_matches_source?.should be_true
            Checksum.list_of_stat_compared_paths.should_not contain(files_path)
          end
        end
      {% end %}

      it "keeps the store's digest for the source when the installed copy is edited" do
        package = Package.new("repo", git_resolver("repo"), version "0.1.2")
        package.install
        digest = package.pristine_checksum

        File.write(install_path("repo", "edited.txt"), "edited")

        package.pristine_checksum.should eq(digest)
        package.installed_copy_matches_source?.should be_false
      end
    end

    describe "#computed_checksum" do
      context "at the boundary of a projected package" do
        it "checks every retained file and includes the omitted fixture in the lock" do
          create_file "repo", ".minecart-exclude", "spec"
          create_file "repo", "spec/data", "fixture"
          create_git_release "repo", "0.1.4"
          package = Package.new("repo", git_resolver("repo"), version "0.1.4")
          package.install
          File.exists?(install_path("repo", "spec")).should be_false
          package.computed_checksum.should eq(package.pristine_checksum)
        end
      end

      context "just past the boundary of an intact package" do
        it "fails comparison when an extra file appears" do
          create_file "repo", ".minecart-exclude", "spec"
          create_file "repo", "spec/data", "fixture"
          create_git_release "repo", "0.1.4"
          package = Package.new("repo", git_resolver("repo"), version "0.1.4")
          package.install
          File.write(install_path("repo", "extra"), "extra")
          package.computed_checksum.should_not eq(package.pristine_checksum)
          package.installed_copy_matches_source?.should be_false
        end
      end

      it "hashes the copy afresh on every call outside an install" do
        package = Package.new("repo", git_resolver("repo"), version "0.1.2")
        package.install
        digest_before = package.computed_checksum

        File.write(install_path("repo", "edited.txt"), "edited")

        package.computed_checksum.should_not eq(digest_before)
        InstalledCopyDigests.remembered?(package.install_path).should be_false
      end

      it "reuses the digest during an install until Minecart writes the copy again" do
        InstalledCopyDigests.remember_during do
          package = Package.new("repo", git_resolver("repo"), version "0.1.2")
          package.install
          # The copy came from a tree the store verified and its stats were
          # just recorded, so its digest is remembered from the start. Windows
          # keeps no stats and hashes the copy at the first check.
          InstalledCopyDigests.remembered?(package.install_path).should eq({{ !flag?(:win32) }})

          digest_after_install = package.computed_checksum.should_not be_nil
          digest_after_install.should eq(Checksum.compute(package.install_path))
          InstalledCopyDigests.remembered?(package.install_path).should be_true
          # No script ran and Minecart did not write the copy, so the
          # remembered digest is what the checks read.
          File.write(install_path("repo", "edited.txt"), "edited")
          package.computed_checksum.should eq(digest_after_install)
          package.compute_checksum.should eq(digest_after_install)

          package.install
          File.exists?(install_path("repo", "edited.txt")).should be_false
          package.computed_checksum.should eq(digest_after_install)
          Checksum.compute(package.install_path).should eq(digest_after_install)
        end
      end

      it "hashes the copy afresh on every read once a script started, passing or failing" do
        InstalledCopyDigests.remember_during do
          package = Package.new("repo", git_resolver("repo"), version "0.1.2")
          package.install
          digest_after_install = package.computed_checksum

          # The edits stand in for what a script, or a process it leaves
          # running, may write. The scripts run Git, which every platform's
          # runner has on its path, and exit.
          File.write(install_path("repo", "by_script.txt"), "passed")
          package.computed_checksum.should eq(digest_after_install)
          Script.run(install_path("repo"), "git --version", "postinstall", "repo")
          InstalledCopyDigests.remembering?.should be_false
          digest_after_passing_script = package.computed_checksum
          digest_after_passing_script.should_not eq(digest_after_install)
          InstalledCopyDigests.remembered?(package.install_path).should be_false

          File.write(install_path("repo", "by_script.txt"), "written after the script")
          package.computed_checksum.should_not eq(digest_after_passing_script)

          expect_raises(Script::Error, "Failed postinstall of repo") do
            Script.run(install_path("repo"), "git no-such-command", "postinstall", "repo")
          end
          InstalledCopyDigests.remembered?(package.install_path).should be_false
        end
      end

      it "stops remembering when the project's lock is handed to a script" do
        InstalledCopyDigests.remember_during do
          package = Package.new("repo", git_resolver("repo"), version "0.1.2")
          package.install
          package.computed_checksum
          InstalledCopyDigests.remembered?(package.install_path).should be_true

          HandProjectLockToScript.new(package, [package]).perform { }

          InstalledCopyDigests.remembering?.should be_false
          InstalledCopyDigests.remembered?(package.install_path).should be_false
        end
      end

      it "returns nil for a removed copy, even with its digest remembered" do
        InstalledCopyDigests.remember_during do
          package = Package.new("repo", git_resolver("repo"), version "0.1.2")
          package.install
          package.computed_checksum.should_not be_nil
          InstalledCopyDigests.remembered?(package.install_path).should be_true

          Shards::Helpers.rm_rf(package.install_path)

          package.computed_checksum.should be_nil
        end
      end

      it "keeps the legacy algorithm for a legacy sha256 entry" do
        InstalledCopyDigests.remember_during do
          package = Package.new("repo", git_resolver("repo"), version "0.1.2")
          package.install
          package.checksum = "sha256:#{"0" * 64}"

          package.compute_checksum.should eq(Checksum.compute_legacy_sha256(package.install_path))
          package.compute_checksum.should_not eq(package.computed_checksum)
        end
      end
    end
  end
end
