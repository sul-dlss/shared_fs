# frozen_string_literal: true

module SharedFs
  # The policy for SharedFs calls: how long to wait, how to back off, what counts as "not ready yet",
  # and where to report waits. Set it globally with SharedFs.configure; override it per call.
  class Configuration
    SETTINGS = %i[deadline base_delay max_delay jitter transient_errors logger sleeper clock on_wait].freeze

    # @!attribute deadline
    #   @return [Numeric] total seconds to wait before raising SharedFs::NotReady (default 120)
    # @!attribute base_delay
    #   @return [Numeric] seconds of backoff after the first attempt, doubling after each attempt (default 0.5)
    # @!attribute max_delay
    #   @return [Numeric] the cap on the backoff, in seconds (default 15)
    # @!attribute jitter
    #   @return [Numeric] the fraction of each backoff that is randomized, from 0 (none) to 1 (all);
    #     the default, 0.5, sleeps between half and all of the backoff
    # @!attribute transient_errors
    #   @return [Array<Class>] the SystemCallError subclasses that mean "not ready yet" and are retried
    #     (default Errno::ENOENT and Errno::ESTALE); any other error is raised immediately
    # @!attribute logger
    #   @return [Logger] where waits are logged (default standard error)
    # @!attribute sleeper
    #   @return [#call] called with the number of seconds to sleep between attempts (default Kernel.sleep)
    # @!attribute clock
    #   @return [#call] returns the current time in seconds, for measuring elapsed time (default a monotonic clock)
    # @!attribute on_wait
    #   @return [#call, nil] called with a SharedFs::Wait for every call that had to wait (default none)
    attr_accessor(*(SETTINGS - [:jitter]))
    attr_reader :jitter

    # @param value [Numeric] from 0 to 1
    # @raise [ArgumentError] if the value is outside 0 to 1
    def jitter=(value)
      raise ArgumentError, "jitter must be from 0 to 1, not #{value.inspect}" unless (0..1).cover?(value)

      @jitter = value
    end

    def initialize
      @deadline = 120
      @base_delay = 0.5
      @max_delay = 15
      @jitter = 0.5
      @transient_errors = [Errno::ENOENT, Errno::ESTALE]
      @logger = Logger.new($stderr, progname: 'shared_fs')
      @sleeper = ->(seconds) { Kernel.sleep(seconds) }
      @clock = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
      @on_wait = nil
    end

    # @param overrides [Hash] settings to change, by name
    # @return [Configuration] a copy of this configuration with the overrides applied
    # @raise [ArgumentError] if an override is not a setting
    def with(**overrides)
      unknown = overrides.keys - SETTINGS
      raise ArgumentError, "unknown setting(s): #{unknown.join(', ')}" if unknown.any?

      dup.tap do |config|
        overrides.each { |setting, value| config.public_send(:"#{setting}=", value) }
      end
    end
  end
end
