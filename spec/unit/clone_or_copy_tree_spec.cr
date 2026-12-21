require "./spec_helper"

private def source_tree : String
  File.join(tmp_path, "clone_tree_source")
end

private def destination_tree : String
  File.join(tmp_path, "clone_tree_destination")
end

# A small tree with what a shard can hold: nested files, an executable, an
# empty directory, and (off Windows) relative, absolute and dangling links.
private def write_source_tree : Nil
  Shards::Helpers.rm_rf(source_tree)
  Dir.mkdir_p(File.join(source_tree, "src", "nested"))
  Dir.mkdir_p(File.join(source_tree, "empty"))
  File.write(File.join(source_tree, "shard.yml"), "name: cloned\nversion: 1.0.0\n")
  File.write(File.join(source_tree, "src", "nested", "deep.cr"), "module Deep\nend\n")
  File.write(File.join(source_tree, "bin.sh"), "#!/bin/sh\n")
  File.chmod(File.join(source_tree, "bin.sh"), 0o755)
  {% unless flag?(:win32) %}
    File.symlink("src", File.join(source_tree, "src_link"))
    File.symlink("/absolute/elsewhere", File.join(source_tree, "absolute_link"))
    File.symlink("missing.cr", File.join(source_tree, "dangling_link"))
  {% end %}
end

private def entries_of(directory : String) : Array({String, String, String})
  list_of_entries = [] of {String, String, String}
  Dir.glob(File.join(directory, "**", "*"), match: File::MatchOptions::DotFiles).each do |path|
    relative = Path[path].relative_to(directory).to_s
    info = File.info(path, follow_symlinks: false)
    content = if info.symlink?
                "link:#{File.readlink(path)}"
              elsif info.directory?
                "directory"
              else
                File.read(path)
              end
    list_of_entries << {relative, info.permissions.to_s, content}
  end
  list_of_entries.sort!
end

module Shards
  describe Helpers do
    describe ".clone_or_copy_tree" do
      before_each do
        write_source_tree
        Helpers.rm_rf(destination_tree)
      end

      it "writes every file, mode, empty directory and link text of the tree" do
        cloned = Helpers.clone_or_copy_tree(source_tree, destination_tree)

        entries_of(destination_tree).should eq(entries_of(source_tree))
        Checksum.compute(destination_tree).should eq(Checksum.compute(source_tree))
        {% if flag?(:darwin) %}
          cloned.should be_true
        {% else %}
          cloned.should be_false
        {% end %}
      end

      {% unless flag?(:win32) %}
        it "copies links as links, never following them" do
          Helpers.clone_or_copy_tree(source_tree, destination_tree)

          File.symlink?(File.join(destination_tree, "src_link")).should be_true
          File.readlink(File.join(destination_tree, "absolute_link")).should eq("/absolute/elsewhere")
          File.symlink?(File.join(destination_tree, "dangling_link")).should be_true
          File.exists?(File.join(destination_tree, "dangling_link")).should be_false
        end
      {% end %}

      it "leaves the source unchanged when the copy is edited" do
        Helpers.clone_or_copy_tree(source_tree, destination_tree)
        digest = Checksum.compute(source_tree)

        File.open(File.join(destination_tree, "shard.yml"), "a", &.print("license: MIT\n"))
        File.write(File.join(destination_tree, "src", "nested", "deep.cr"), "edited")
        File.delete(File.join(destination_tree, "bin.sh"))

        Checksum.compute(source_tree).should eq(digest)
        File.read(File.join(source_tree, "shard.yml")).should_not contain("license")
      end

      it "replaces an empty directory at the destination" do
        Dir.mkdir_p(destination_tree)

        Helpers.clone_or_copy_tree(source_tree, destination_tree)

        entries_of(destination_tree).should eq(entries_of(source_tree))
      end

      it "refuses a directory that already holds entries and leaves it alone" do
        Dir.mkdir_p(File.join(destination_tree, "src"))
        File.write(File.join(destination_tree, "src", "stale.cr"), "stale")

        expect_raises(File::AlreadyExistsError) do
          Helpers.clone_or_copy_tree(source_tree, destination_tree)
        end
        Dir.children(destination_tree).should eq(["src"])
        File.read(File.join(destination_tree, "src", "stale.cr")).should eq("stale")
      end

      {% unless flag?(:win32) %}
        it "refuses a link to a directory as the source and writes nothing" do
          link = File.join(tmp_path, "clone_tree_source_link")
          File.delete?(link)
          File.symlink(source_tree, link)

          expect_raises(File::Error, "Not a directory") do
            Helpers.clone_or_copy_tree(link, destination_tree)
          end
          File.info?(destination_tree, follow_symlinks: false).should be_nil
        end
      {% end %}

      it "refuses a regular file as the source and writes nothing" do
        expect_raises(File::Error, "Not a directory") do
          Helpers.clone_or_copy_tree(File.join(source_tree, "shard.yml"), destination_tree)
        end
        File.info?(destination_tree, follow_symlinks: false).should be_nil
      end

      it "refuses a file at the destination and leaves it alone" do
        File.write(destination_tree, "a file")

        expect_raises(File::AlreadyExistsError) do
          Helpers.clone_or_copy_tree(source_tree, destination_tree)
        end
        File.read(destination_tree).should eq("a file")
      end

      it "raises for a missing source and leaves nothing at the destination" do
        expect_raises(File::NotFoundError) do
          Helpers.clone_or_copy_tree(File.join(tmp_path, "missing_tree"), destination_tree)
        end
        File.exists?(destination_tree).should be_false
      end

      {% if flag?(:darwin) %}
        it "copies entry by entry to a volume that cannot clone" do
          image = File.join(tmp_path, "hfs-#{Process.pid}.dmg")
          mount_point = File.join(tmp_path, "hfs-#{Process.pid}")
          Dir.mkdir_p(mount_point)
          created = Process.run("hdiutil", ["create", "-quiet", "-size", "4m", "-fs", "HFS+", "-volname", "MinecartSpec", image]).success?
          attached = created && Process.run("hdiutil", ["attach", "-quiet", "-nobrowse", "-mountpoint", mount_point, image]).success?
          pending!("hdiutil cannot attach a disk image here") unless attached
          begin
            destination = File.join(mount_point, "copied")

            Helpers.clone_or_copy_tree(source_tree, destination).should be_false

            entries_of(destination).should eq(entries_of(source_tree))
          ensure
            Process.run("hdiutil", ["detach", "-quiet", "-force", mount_point])
            File.delete?(image)
          end
        end

        describe ".clone_or_copy_file" do
          it "copies a file to a volume that cannot clone, with the same bytes" do
            image = File.join(tmp_path, "hfs-file-#{Process.pid}.dmg")
            mount_point = File.join(tmp_path, "hfs-file-#{Process.pid}")
            Dir.mkdir_p(mount_point)
            created = Process.run("hdiutil", ["create", "-quiet", "-size", "4m", "-fs", "HFS+", "-volname", "MinecartSpec", image]).success?
            attached = created && Process.run("hdiutil", ["attach", "-quiet", "-nobrowse", "-mountpoint", mount_point, image]).success?
            pending!("hdiutil cannot attach a disk image here") unless attached
            begin
              source = File.join(source_tree, "bin.sh")
              destination = File.join(mount_point, "bin.sh")

              Helpers.clone_or_copy_file(source, destination).should be_false

              File.read(destination).should eq(File.read(source))
              File.info(destination).permissions.should eq(File.info(source).permissions)
            ensure
              Process.run("hdiutil", ["detach", "-quiet", "-force", mount_point])
              File.delete?(image)
            end
          end
        end
      {% end %}
    end
  end
end
