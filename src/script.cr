require "./installed_copy_digests"

module Shards
  module Script
    class Error < Error
    end

    # Runs *command* in *path*. The script can reach every installed copy
    # through the shared `lib` link, so every remembered digest is forgotten
    # once it ends, whether it passed or failed.
    def self.run(path, command, script_name, dependency_name, env : Hash(String, String?)? = nil)
      Dir.cd(path) do
        output = IO::Memory.new
        status = Process.run(command, shell: true, env: env, output: output, error: output)
        raise Error.new("Failed #{script_name} of #{dependency_name} on #{command}:\n#{output.to_s.rstrip}") unless status.success?
      end
    ensure
      InstalledCopyDigests.forget_every_digest
    end
  end
end
