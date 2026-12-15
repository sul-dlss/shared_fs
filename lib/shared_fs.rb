# frozen_string_literal: true

require 'logger'
require 'zeitwerk'

Zeitwerk::Loader.for_gem.setup

# Utilities for reading and writing files on shared file systems despite latency.
module SharedFs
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
    # @yieldparam path [Pathname] the path, once the file exists and meets any size and md5 expectations
    # @yieldreturn [Object] a falsy value if the file is not ready
    # @param overrides [Hash] settings of Configuration that apply to this call only (e.g., deadline: 300)
    # @return [String, Pathname] the path, once the file is ready
    # @raise [SharedFs::NotReady] if the file is not ready by the deadline
    def wait_for(path, size: nil, md5: nil, **overrides, &)
      Waiter.new(path, config: config.with(**overrides), expectation: Expectation.new(size:, md5:, &)).call
    end
  end
end
