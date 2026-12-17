# frozen_string_literal: true

module SharedFs
  # Polls a path until the file exists and meets an expectation, backing off between polls until a deadline.
  class Waiter
    # How a not-ready file is described, by error; other transient errors are described by class name
    STATE_DESCRIPTIONS = { Errno::ENOENT => 'missing', Errno::ESTALE => 'stale' }.freeze
    # The level at which each outcome of a call that had to wait is logged
    LOG_LEVELS = { ready: :info, not_ready: :warn, error: :error }.freeze

    # @param path [String, Pathname]
    # @param config [Configuration]
    # @param expectation [Expectation] the state the file must reach
    def initialize(path, config:, expectation: Expectation.new)
      @path = path
      @config = config
      @expectation = expectation
    end

    # @return the path, once the file exists and meets the expectation
    # @raise [SharedFs::NotReady] if the file does not reach the expected state by the deadline
    def call
      @attempts = 0
      @started_at = config.clock.call
      poll
    rescue NotReady
      raise
    rescue StandardError => e
      report(:error, e.class.name, error: e) if attempts > 1
      raise
    end

    private

    attr_reader :path, :config, :expectation, :attempts

    def poll
      loop do
        @attempts += 1
        state = observe
        return return_ready if state.nil?

        remaining = config.deadline - elapsed
        raise_not_ready(state) unless remaining.positive?
        config.sleeper.call([delay, remaining].min)
      end
    end

    # The block is checked outside the rescue, so that errors it raises are not taken for transient ones.
    # @return [String, nil] the state of a file that is not ready, or nil if it is ready
    def observe
      state = observe_file
      return state if state

      shortfall = expectation.check_proc_shortfall(path)
      "exists, #{shortfall}" if shortfall
    end

    # Opens the file, since NFS revalidates cached attributes on open.
    # @return [String, nil] the state of a file that is missing, stale, or the wrong size or digest
    def observe_file
      shortfall = File.open(path) { |io| expectation.file_shortfall(io) }
      "exists, #{shortfall}" if shortfall
    rescue *config.transient_errors => e
      e.is_a?(Errno::ENOENT) ? refresh_missing : STATE_DESCRIPTIONS.fetch(e.class, e.class.name)
    end

    # Lists the directories on the way to a missing file, so that the next poll isn't answered from
    # a cached "not found".
    # @return [String] the state of the missing file, naming the target of a symlink that doesn't resolve
    def refresh_missing
      missing = STATE_DESCRIPTIONS.fetch(Errno::ENOENT)
      target = DirectoryRefresher.new.call(path)
      target ? "#{missing} symlink target #{target}" : missing
    end

    # Exponential backoff with jitter: the jittered fraction of the backoff is randomized.
    # With the default jitter (0.5), delays are between half and all of the backoff, so they still grow.
    def delay
      jittered = (backoff * config.jitter).to_f
      backoff - jittered + (jittered.positive? ? Random.rand(jittered) : 0)
    end

    def backoff
      [config.base_delay * (2**(attempts - 1)), config.max_delay].min
    end

    def return_ready
      report(:ready, 'ready') if attempts > 1
      path
    end

    def raise_not_ready(state)
      seconds = elapsed
      error = NotReady.new(describe(state, seconds))
      report(:not_ready, state, error:, seconds:)
      raise error
    end

    # Logs the outcome and, if the call had to wait, calls the on_wait hook.
    def report(outcome, state, error: nil, seconds: elapsed)
      config.logger.public_send(LOG_LEVELS.fetch(outcome), describe(state, seconds))
      call_hook(Wait.new(path:, attempts:, elapsed: seconds, outcome:, error:)) if attempts > 1
    end

    # A failing hook (e.g., metrics being unavailable) is logged rather than failing the call.
    def call_hook(wait)
      config.on_wait&.call(wait)
    rescue StandardError => e
      config.logger.error("#{path}: on_wait hook failed: #{e.class}: #{e.message}")
    end

    def describe(state, seconds)
      "#{path}: #{state}, after #{attempts} attempts over #{format('%.1f', seconds)} s"
    end

    def elapsed
      config.clock.call - @started_at
    end
  end
end
