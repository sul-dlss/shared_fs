# frozen_string_literal: true

require 'logger'
require 'zeitwerk'

Zeitwerk::Loader.for_gem.setup

# Utilities for reading and writing files on shared file systems despite latency.
module SharedFs
  # Matches the basename of a temp file that SharedFs.write or SharedFs.copy is writing:
  # ".<destination basename>.shared_fs-<12 hex digits>.tmp", in the destination's directory.
  TEMP_FILE_PATTERN = /\A\..+\.shared_fs-[0-9a-f]{12}\.tmp\z/

  class << self
    # @return [Configuration] the global policy for SharedFs calls
    def config
      @config ||= Configuration.new
    end

    # Changes the global policy for SharedFs calls.
    # @yieldparam config [Configuration]
    def configure
      yield config
    end

    # Restores the default policy (e.g., after a spec changes it).
    def reset_config!
      @config = nil
    end

    # Waits for a file to exist and reach an expected state.
    # @param path [String, Pathname]
    # @param size [Integer, nil] the expected size in bytes
    # @param md5 [String, nil] the expected MD5 digest, in hexadecimal
    # @param overrides [Hash] settings of Configuration that apply to this call only (e.g., deadline: 300)
    # @yieldparam path [Pathname] the path, once the file exists and meets any size and md5 expectations
    # @yieldreturn [Object] falsy if the file is not ready yet (or raise SharedFs::NotYet)
    # @return [String, Pathname] the path, once the file exists and meets the expectations
    # @raise [SharedFs::NotReady] if the file does not reach the expected state by the deadline
    def wait_for(path, size: nil, md5: nil, **overrides, &check_proc)
      Waiter.new(path, config: config.with(**overrides), expectation: Expectation.new(size:, md5:, check_proc:)).call
    end

    # Writes a file atomically.
    # @param path [String, Pathname]
    # @yieldparam io [File] the temp file to write to
    # @return [String, Pathname] the path, once the file is written
    def write(path, &)
      AtomicWriter.new(path).call(&)
    end

    # Copies a file atomically, in the same way as write.
    # @param src [String, Pathname]
    # @param dest [String, Pathname] the destination file (not a directory)
    # @return [String, Pathname] dest, once the copy is written
    def copy(src, dest)
      File.open(src, 'rb') do |source|
        write(dest) { |io| IO.copy_stream(source, io) }
      end
    end
  end
end
