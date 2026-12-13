require "./config"
require "./logger"
require "./errors"
require "./version"
require "./docs"
{% if flag?(:win32) %}
  # A managed server reads a blocking pipe. This short-lived relay follows
  # the input file opened by the launcher until the server exits.
  if ARGV.first? == "--forward-mcp-input"
    server_pid = ARGV[1]?.try(&.to_u32?)
    unless ARGV.size == 2 && server_pid && !server_pid.zero?
      STDERR.puts "Expected a positive server PID"
      exit 1
    end
    unless STDIN.info.file?
      STDERR.puts "Expected an input file"
      exit 1
    end
    buffer = Bytes.new(4096_u16)
    while Process.exists?(server_pid)
      bytes_read = STDIN.read(buffer).to_u16
      if bytes_read.zero?
        sleep 50.milliseconds
      else
        STDOUT.write(buffer[0, bytes_read])
        STDOUT.flush
      end
    end
    exit 0
  end
{% end %}
require "./cli"
