# frozen_string_literal: true

require 'fileutils'
require 'securerandom'

module SharedFs
  # Writes a file so that readers see either the old file or the complete new one, never a partial one:
  # writes go to a sibling temp file, which is fsynced and renamed over the destination,
  # and then the parent directory is fsynced so that the rename is durable.
  class AtomicWriter
    def initialize(path)
      @path = path
    end

    # @yieldparam io [File] the temp file to write to
    # @return [String, Pathname] the path
    def call(&)
      renamed = false
      write_temp_file(&)
      File.rename(temp_path, path)
      renamed = true
      fsync_dir
      path
    ensure
      FileUtils.rm_f(temp_path) unless renamed
    end

    private

    attr_reader :path

    def dir
      File.dirname(path)
    end

    def temp_path
      @temp_path ||= File.join(dir, ".#{File.basename(path)}.shared_fs-#{SecureRandom.hex(6)}.tmp")
    end

    def write_temp_file
      File.open(temp_path, 'wbx') do |io|
        keep_mode(io)
        yield io
        io.flush
        io.fsync
      end
    end

    # A new file gets the mode File.write would give it; a replaced file keeps its mode.
    def keep_mode(io)
      io.chmod(File.stat(path).mode & 0o7777)
    rescue Errno::ENOENT
      nil
    end

    def fsync_dir
      File.open(dir, &:fsync)
    end
  end
end
