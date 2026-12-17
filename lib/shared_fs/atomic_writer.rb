# frozen_string_literal: true

require 'fileutils'
require 'securerandom'

module SharedFs
  # Writes a file so that readers see either the old file or the complete new one, never a partial one:
  # writes go to a sibling temp file, which is fsynced and renamed over the destination,
  # and then the parent directory is fsynced so that the rename is durable.
  class AtomicWriter
    TEMP_FILE_PATTERN = /\A\..+\.shared_fs-[0-9a-f]{12}\.tmp\z/
    # Leaves room for the rest of the temp file name within the usual 255-byte limit on a name.
    MAX_TEMP_BASENAME_BYTES = 200
    # Errors from fsyncing a directory on file systems that don't support it.
    UNSUPPORTED_DIR_FSYNC_ERRORS = [Errno::EINVAL, Errno::ENOTSUP, Errno::EBADF].freeze

    # @param path [String, Pathname] the destination
    def initialize(path)
      @path = path
    end

    # @yieldparam io [File] the temp file to write to
    # @return [String, Pathname] the path
    def call(&)
      write_temp_file(&)
      File.rename(temp_path, path)
      @temp_created = false
      fsync_dir
      path
    ensure
      FileUtils.rm_f(temp_path) if @temp_created
    end

    private

    attr_reader :path

    def dir
      File.dirname(path)
    end

    def temp_path
      @temp_path ||= begin
        basename = File.basename(path).byteslice(0, MAX_TEMP_BASENAME_BYTES).scrub('')
        File.join(dir, ".#{basename}.shared_fs-#{SecureRandom.hex(6)}.tmp")
      end
    end

    def write_temp_file(&)
      File.open(temp_path, 'wbx') do |io|
        @temp_created = true
        write_durably(io, &)
      rescue Exception # rubocop:disable Lint/RescueException -- closes the file whatever the error, then re-raises it
        close_quietly(io)
        raise
      end
    end

    def write_durably(io)
      keep_mode(io)
      yield io
      io.flush
      io.fsync
    end

    # A new file gets the mode File.write would give it; a replaced file keeps its mode.
    def keep_mode(io)
      io.chmod(File.stat(path).mode & 0o7777)
    rescue Errno::ENOENT
      nil
    end

    # So that an error on close (e.g., a deferred NFS write error) doesn't hide the error being raised.
    def close_quietly(io)
      io.close
    rescue SystemCallError, IOError
      nil
    end

    def fsync_dir
      File.open(dir, &:fsync)
    rescue *UNSUPPORTED_DIR_FSYNC_ERRORS
      nil
    end
  end
end
