# module Shards::Helpers

## Class Methods

### `clone_or_copy_file(source_path : String, destination_path : String) : Bool`

Writes *destination_path* as a copy of the regular file *source_path*,
replacing any file or link already there (a link is replaced, not
written through). On macOS the copy is an APFS clone,
which shares the source's blocks until either file changes; where the
volume cannot clone (another volume, HFS+, another OS) it is a plain copy
with the same bytes. Returns true when the copy is a clone.

### `clone_or_copy_tree(source_directory : String, destination_directory : String) : Bool`

Writes the tree at *source_directory* (a real directory, never a link)
to *destination_directory*: files with their bytes and mode, symlinks
with their link text (never followed), directories with their mode. On
APFS the whole tree is one copy-on-write clone, which shares every block
with the source until either side changes, so the copy takes almost no
space; elsewhere (another volume, HFS+, Linux, Windows) each entry is
copied. Apple's clonefile(2) page discourages cloning directories because
a large tree is cloned in one uninterruptible call; a shard's source tree
is small, and one call is what makes a project's copy nearly free. The
destination must be missing or an empty directory (which is replaced), so
a copy never mixes with entries already there. Returns true when the
copy is a clone.

### `developer_mode?`

### `exe(name)`

### `list_install_entries(install_path : String) : Set(String)`

The names in the install directory, without the regular files Minecart
itself keeps there. A folder or link carrying one of those names counts as
an entry, because it can hold code.

### `privilege_enabled?(privilege_name : String) : Bool`

### `restore_owner_access(directory : String) : Nil`

Gives the owner read, write and search access to a real directory, so what
it holds can be listed and removed. Leaves symlinks and their targets alone.

### `restore_owner_listing_access(directory : String) : Nil`

Gives the owner read and search access to a real directory, and only when it
lacks them. Listing needs nothing more, so a read-only directory keeps its mode.

### `rm_rf(path : String) : Nil`

### `rm_rf!(path : String) : Nil`

Same as `rm_rf`, and raises `PathNotRemoved` when the path is still there
afterward, so a caller can say "removed" and mean it.

### `rm_rf_children(dir : String) : Nil`

