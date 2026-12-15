# frozen_string_literal: true

require 'logger'
require 'zeitwerk'

Zeitwerk::Loader.for_gem.setup

# Utilities for reading and writing files on shared file systems despite latency.
module SharedFs
  class << self
    attr_writer :logger, :sleeper

    # @return [Logger] where waits are logged; defaults to standard error
    def logger
      @logger ||= Logger.new($stderr, progname: 'shared_fs')
    end

    # @return [#call] called with the number of seconds to sleep between polls;
    #   replace it (e.g., in specs) to avoid really sleeping
    def sleeper
      @sleeper ||= ->(seconds) { Kernel.sleep(seconds) }
    end

    # Waits for a file to exist.
    # @param path [String, Pathname]
    # @return [String, Pathname] the path, once the file exists
    # @raise [SharedFs::NotReady] if the file does not exist by the deadline
    def wait_for(path)
      Waiter.new(path, logger:, sleeper:).call
    end
  end
end
