# frozen_string_literal: true

require 'logger'
require 'zeitwerk'

Zeitwerk::Loader.for_gem.setup

# Utilities for reading and writing files on shared file systems despite latency.
module SharedFs
  # Matches the basename of a temp file that SharedFs.write or SharedFs.copy is writing:
  # ".<destination basename>.shared_fs-<12 hex digits>.tmp", in the destination's directory.
  TEMP_FILE_PATTERN = AtomicWriter::TEMP_FILE_PATTERN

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

    # Polls a block until it returns a truthy result, for latency that appears other than as a file
    # (e.g., as an HTTP response), with the same policy, logging, and on_wait hook as wait_for.
    # @param label [#to_s] identifies the poll in logs, NotReady messages, and the on_wait hook
    # @param timeout [Numeric, nil] total seconds to wait (default the configured deadline)
    # @param overrides [Hash] other settings of Configuration that apply to this call only
    # @yieldreturn [Object] falsy if not ready yet (or raise SharedFs::NotYet)
    # @return [Object] the block's first truthy result
    # @raise [SharedFs::NotReady] if the block does not return a truthy result by the deadline
    # @raise [ArgumentError] if both timeout and deadline are given
    def poll(label: 'poll', timeout: nil, **overrides, &)
      raise ArgumentError, 'give timeout or deadline, not both' if timeout && overrides.key?(:deadline)

      overrides[:deadline] = timeout if timeout
      BlockPoller.new(label, config: config.with(**overrides), &).call
    end

    # Waits for a directory to exist and contain every expected file.
    # @param dir [String, Pathname]
    # @param files [Array<String>] the paths of the expected files, relative to the directory
    # @param overrides [Hash] settings of Configuration that apply to this call only (e.g., deadline: 300)
    # @return [String, Pathname] the directory, once it exists and contains every expected file
    # @raise [SharedFs::NotReady] if the directory is missing, or lacks an expected file, at the deadline
    def wait_for_dir(dir, files: [], **overrides)
      DirWaiter.new(dir, files:, config: config.with(**overrides)).call
    end

    # Waits for a path to no longer exist.
    # @param path [String, Pathname]
    # @param overrides [Hash] settings of Configuration that apply to this call only (e.g., deadline: 300)
    # @return [String, Pathname] the path, once it no longer exists
    # @raise [SharedFs::NotReady] if the path still exists at the deadline
    def wait_until_gone(path, **overrides)
      GoneWaiter.new(path, config: config.with(**overrides)).call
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

    # Creates a directory and any missing parents. EEXIST is success, since another process may
    # create the directory concurrently, unless something other than a directory is seen at the path.
    # @param dir [String, Pathname]
    # @return [String, Pathname] dir, once it exists
    def mkdir_p(dir)
      Directory.mkdir_p(dir)
    end

    # Lists a directory, skipping files that aren't really there: NFS silly-renamed files and
    # temp files that write or copy is writing (or left behind).
    # @param dir [String, Pathname]
    # @return [Array<String>] the names of the entries in dir, without . and ..
    def entries(dir)
      Directory.entries(dir)
    end
  end
end
