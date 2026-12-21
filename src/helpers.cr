{% if flag?(:win32) %}
  lib LibC
    struct LUID
      lowPart : DWORD
      highPart : Long
    end

    struct LUID_AND_ATTRIBUTES
      luid : LUID
      attributes : DWORD
    end

    struct TOKEN_PRIVILEGES
      privilegeCount : DWORD
      privileges : LUID_AND_ATTRIBUTES[1]
    end

    TOKEN_QUERY             = 0x0008
    TOKEN_ADJUST_PRIVILEGES = 0x0020

    TokenPrivileges = 3

    SE_PRIVILEGE_ENABLED = 0x00000002_u32

    fun OpenProcessToken(processHandle : HANDLE, desiredAccess : DWORD, tokenHandle : HANDLE*) : BOOL
    fun GetTokenInformation(tokenHandle : HANDLE, tokenInformationClass : Int, tokenInformation : Void*, tokenInformationLength : DWORD, returnLength : DWORD*) : BOOL
    fun LookupPrivilegeValueW(lpSystemName : LPWSTR, lpName : LPWSTR, lpLuid : LUID*) : BOOL
    fun AdjustTokenPrivileges(tokenHandle : HANDLE, disableAllPrivileges : BOOL, newState : TOKEN_PRIVILEGES*, bufferLength : DWORD, previousState : TOKEN_PRIVILEGES*, returnLength : DWORD*) : BOOL
  end
{% end %}

{% if flag?(:darwin) %}
  # From <sys/clonefile.h>: copy-on-write clones on APFS.
  private lib LibClonefile
    CLONE_NOFOLLOW = 0x0001_u32

    fun clonefile(src : LibC::Char*, dst : LibC::Char*, flags : UInt32) : LibC::Int
  end
{% end %}

module Shards::Helpers
  def self.rm_rf(path : String) : Nil
    # TODO: delete this and use https://github.com/crystal-lang/crystal/pull/9903
    if !File.symlink?(path) && Dir.exists?(path)
      restore_owner_access(path)
      Dir.each_child(path) do |entry|
        src = File.join(path, entry)
        rm_rf(src)
      end
      Dir.delete(path)
    else
      begin
        File.delete(path)
      rescue ex : File::AccessDeniedError
        # chmod follows a symlink, which would change the mode of its target.
        raise ex if File.symlink?(path)

        # To be able to delete read-only files (e.g. ones under .git/) on Windows.
        File.chmod(path, 0o666)
        File.delete(path)
      end
    end
  rescue File::Error
  end

  # Same as `rm_rf`, and raises `PathNotRemoved` when the path is still there
  # afterward, so a caller can say "removed" and mean it.
  def self.rm_rf!(path : String) : Nil
    rm_rf(path)
    raise PathNotRemoved.new(path) if File.info?(path, follow_symlinks: false)
  end

  # Gives the owner read, write and search access to a real directory, so what
  # it holds can be listed and removed. Leaves symlinks and their targets alone.
  def self.restore_owner_access(directory : String) : Nil
    info = File.info?(directory, follow_symlinks: false)
    return unless info && info.directory?
    return if info.permissions.includes?(File::Permissions::OwnerAll)

    File.chmod(directory, info.permissions | File::Permissions::OwnerAll)
  rescue File::Error
  end

  # Gives the owner read and search access to a real directory, and only when it
  # lacks them. Listing needs nothing more, so a read-only directory keeps its mode.
  def self.restore_owner_listing_access(directory : String) : Nil
    info = File.info?(directory, follow_symlinks: false)
    return unless info && info.directory?

    listing_access = File::Permissions::OwnerRead | File::Permissions::OwnerExecute
    return if info.permissions.includes?(listing_access)

    File.chmod(directory, info.permissions | listing_access)
  rescue File::Error
  end

  # The names in the install directory, without the regular files Minecart
  # itself keeps there. A folder or link carrying one of those names counts as
  # an entry, because it can hold code.
  def self.list_install_entries(install_path : String) : Set(String)
    list_of_entries = Set(String).new
    return list_of_entries unless Dir.exists?(install_path)

    restore_owner_listing_access(install_path)
    Dir.each_child(install_path) do |entry_name|
      entry_info = File.info?(File.join(install_path, entry_name), follow_symlinks: false)
      next if entry_info && entry_info.file? && INSTALL_STATE_ENTRIES.includes?(entry_name)

      list_of_entries << entry_name
    end
    list_of_entries
  end

  def self.rm_rf_children(dir : String) : Nil
    Dir.each_child(dir) do |child|
      rm_rf(File.join(dir, child))
    end
  end

  def self.exe(name)
    {% if flag?(:win32) %}
      name + ".exe"
    {% else %}
      name
    {% end %}
  end

  def self.privilege_enabled?(privilege_name : String) : Bool
    {% if flag?(:win32) %}
      if LibC.LookupPrivilegeValueW(nil, privilege_name.to_utf16, out privilege_luid) == 0
        return false
      end

      # if the process token already has the privilege, and the privilege is already enabled,
      # we don't need to do anything else
      if LibC.OpenProcessToken(LibC.GetCurrentProcess, LibC::TOKEN_QUERY, out token) != 0
        begin
          LibC.GetTokenInformation(token, LibC::TokenPrivileges, nil, 0, out len)
          buf = Pointer(UInt8).malloc(len).as(LibC::TOKEN_PRIVILEGES*)
          LibC.GetTokenInformation(token, LibC::TokenPrivileges, buf, len, out _)
          privileges = Slice.new(pointerof(buf.value.@privileges).as(LibC::LUID_AND_ATTRIBUTES*), buf.value.privilegeCount)
          # if the process token doesn't have the privilege, there is no way
          # `AdjustTokenPrivileges` could grant or enable it
          privilege = privileges.find(&.luid.== privilege_luid)
          return false unless privilege
          return true if privilege.attributes.bits_set?(LibC::SE_PRIVILEGE_ENABLED)
        ensure
          LibC.CloseHandle(token)
        end
      end

      if LibC.OpenProcessToken(LibC.GetCurrentProcess, LibC::TOKEN_ADJUST_PRIVILEGES, out adjust_token) != 0
        new_privileges = LibC::TOKEN_PRIVILEGES.new(
          privilegeCount: 1,
          privileges: StaticArray[
            LibC::LUID_AND_ATTRIBUTES.new(
              luid: privilege_luid,
              attributes: LibC::SE_PRIVILEGE_ENABLED,
            ),
          ],
        )
        if LibC.AdjustTokenPrivileges(adjust_token, 0, pointerof(new_privileges), 0, nil, nil) != 0
          return true if WinError.value.error_success?
        end
      end

      false
    {% else %}
      raise NotImplementedError.new("Shards::Helpers.privilege_enabled?")
    {% end %}
  end

  def self.developer_mode? : Bool
    {% if flag?(:win32) %}
      key = %q(SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock).to_utf16
      !!Crystal::System::WindowsRegistry.open?(LibC::HKEY_LOCAL_MACHINE, key) do |handle|
        value = uninitialized LibC::DWORD
        name = "AllowDevelopmentWithoutDevLicense".to_utf16
        bytes = Slice.new(pointerof(value), 1).to_unsafe_bytes
        type, len = Crystal::System::WindowsRegistry.get_raw(handle, name, bytes) || return false
        return type.dword? && len == sizeof(typeof(value)) && value != 0
      end
    {% else %}
      raise NotImplementedError.new("Shards::Helpers.developer_mode?")
    {% end %}
  end

  # Writes *destination_path* as a copy of the regular file *source_path*,
  # replacing any file or link already there (a link is replaced, not
  # written through). On macOS the copy is an APFS clone,
  # which shares the source's blocks until either file changes; where the
  # volume cannot clone (another volume, HFS+, another OS) it is a plain copy
  # with the same bytes. Returns true when the copy is a clone.
  def self.clone_or_copy_file(source_path : String, destination_path : String) : Bool
    File.delete(destination_path) if File.info?(destination_path, follow_symlinks: false)
    return true if clone(source_path, destination_path)

    File.copy(source_path, destination_path)
    false
  end

  # Writes the tree at *source_directory* (a real directory, never a link)
  # to *destination_directory*: files with their bytes and mode, symlinks
  # with their link text (never followed), directories with their mode. On
  # APFS the whole tree is one copy-on-write clone, which shares every block
  # with the source until either side changes, so the copy takes almost no
  # space; elsewhere (another volume, HFS+, Linux, Windows) each entry is
  # copied. Apple's clonefile(2) page discourages cloning directories because
  # a large tree is cloned in one uninterruptible call; a shard's source tree
  # is small, and one call is what makes a project's copy nearly free. The
  # destination must be missing or an empty directory (which is replaced), so
  # a copy never mixes with entries already there. Returns true when the
  # copy is a clone.
  def self.clone_or_copy_tree(source_directory : String, destination_directory : String) : Bool
    source_info = File.info(source_directory, follow_symlinks: false)
    unless source_info.directory?
      raise File::Error.new("Not a directory", file: source_directory)
    end

    if destination_info = File.info?(destination_directory, follow_symlinks: false)
      unless destination_info.directory? && Dir.empty?(destination_directory)
        raise File::AlreadyExistsError.new("Destination is not an empty directory", file: destination_directory)
      end
      Dir.delete(destination_directory)
    end

    return true if clone(source_directory, destination_directory)

    copy_tree(source_directory, destination_directory)
    false
  end

  # Copies one entry to the missing *destination_path*, cloning it where
  # the volume allows.
  private def self.clone_or_copy_entry(source_path : String, destination_path : String) : Nil
    return if clone(source_path, destination_path)

    info = File.info(source_path, follow_symlinks: false)
    if info.directory?
      copy_tree(source_path, destination_path)
    elsif info.symlink?
      File.symlink(File.readlink(source_path), destination_path)
    else
      File.copy(source_path, destination_path)
    end
  end

  # Copies the directory *source_directory* to the missing
  # *destination_directory*, entry by entry.
  private def self.copy_tree(source_directory : String, destination_directory : String) : Nil
    Dir.mkdir(destination_directory, File.info(source_directory).permissions.value)
    Dir.each_child(source_directory) do |entry|
      clone_or_copy_entry(File.join(source_directory, entry), File.join(destination_directory, entry))
    end
  end

  # Clones *source_path* (a file, a symlink or a whole directory tree) to the
  # missing *destination_path* on APFS. Returns false where the volume or the
  # platform cannot clone; clonefile(2) is atomic, so a failed call leaves
  # nothing at the destination.
  private def self.clone(source_path : String, destination_path : String) : Bool
    {% if flag?(:darwin) %}
      LibClonefile.clonefile(source_path.check_no_null_byte, destination_path.check_no_null_byte, LibClonefile::CLONE_NOFOLLOW) == 0
    {% else %}
      false
    {% end %}
  end
end
