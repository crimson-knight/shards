require 'tmpdir'
require_relative 'kit'

Dir.mktmpdir do |dir|
  path = File.join(dir, 'fixture.ttf')
  check = lambda do |message|
    begin
      Kit.verify_font(path, 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad')
    rescue RuntimeError => e
      raise unless e.message == message
    else
      raise 'Expected font verification to fail' if message
    end
  end
  check.call("Missing font: #{path}")
  File.binwrite(path, 'abc')
  check.call(nil)
  File.binwrite(path, 'abd')
  check.call("Font checksum mismatch: #{path}")
end
puts 'Verified valid, missing and modified font inputs.'
