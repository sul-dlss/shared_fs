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

    # Waits for a file to exist.
    # @param path [String, Pathname]
    # @param overrides [Hash] settings of Configuration that apply to this call only (e.g., deadline: 300)
    # @return [String, Pathname] the path, once the file exists
    # @raise [SharedFs::NotReady] if the file does not exist by the deadline
    def wait_for(path, **overrides)
      Waiter.new(path, config: config.with(**overrides)).call
    end
  end
end
