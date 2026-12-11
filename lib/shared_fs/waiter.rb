# frozen_string_literal: true

module SharedFs
  # Polls a path until the file exists, backing off between polls until a deadline.
  class Waiter
    DEADLINE = 120 # seconds
    BASE_DELAY = 0.5 # seconds
    MAX_DELAY = 15 # seconds
    # Errors that mean the file is not there yet, mapped to the state they describe
    NOT_READY_ERRORS = { Errno::ENOENT => 'missing', Errno::ESTALE => 'stale' }.freeze

    def initialize(path, logger:, sleeper:)
      @path = path
      @logger = logger
      @sleeper = sleeper
    end

    # @return the path, once the file exists
    # @raise [SharedFs::NotReady] if the file does not exist by the deadline
    def call
      @started_at = now
      @attempts = 0
      poll
    rescue SystemCallError => e
      logger.error(describe(e.class.name)) if attempts > 1
      raise
    end

    private

    attr_reader :path, :logger, :sleeper, :attempts

    def poll
      loop do
        @attempts += 1
        state = observe
        return return_ready if state.nil?

        remaining = DEADLINE - elapsed
        raise_not_ready(state) unless remaining.positive?
        sleeper.call([delay, remaining].min)
      end
    end

    # Opens the file, since NFS revalidates cached attributes on open.
    # @return [String, nil] the state of a file that is not ready, or nil if it is ready
    def observe
      File.open(path) { nil }
    rescue *NOT_READY_ERRORS.keys => e
      NOT_READY_ERRORS.fetch(e.class)
    end

    # Exponential backoff with "equal jitter": between half and all of the backoff, so delays still grow.
    def delay
      backoff = [BASE_DELAY * (2**(attempts - 1)), MAX_DELAY].min
      (backoff / 2) + Random.rand(backoff / 2)
    end

    def return_ready
      logger.info(describe('ready')) if attempts > 1
      path
    end

    def raise_not_ready(state)
      message = describe(state)
      logger.warn(message)
      raise NotReady, message
    end

    def describe(state)
      "#{path}: #{state}, after #{attempts} attempts over #{format('%.1f', elapsed)} s"
    end

    def elapsed
      now - @started_at
    end

    def now
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
  end
end
