require "./installed_copy_digests"
require "./installed_copy_stats"

module Shards
  module Script
    class Error < Error
    end

    # Runs *command* in *path*. The script, and anything it leaves running,
    # can reach every installed copy through the shared `lib` link, so the
    # install stops remembering digests before it starts, and the install
    # directory's stat records stop vouching for any copy, for good.
    def self.run(path, command, script_name, dependency_name, env : Hash(String, String?)? = nil)
      InstalledCopyDigests.stop_remembering
      InstalledCopyStats.in_install_path.record_that_a_dependency_script_runs
      Dir.cd(path) do
        output = IO::Memory.new
        status = Process.run(command, shell: true, env: env, output: output, error: output)
        raise Error.new("Failed #{script_name} of #{dependency_name} on #{command}:\n#{output.to_s.rstrip}") unless status.success?
      end
    end
  end
end
