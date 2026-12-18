# frozen_string_literal: true

module SharedFs
  # Polls until something is ready, backing off between polls until a deadline, and logs and reports
  # calls that had to wait. Subclasses say what is observed and what is returned once it is ready.
  class Poller
    # The level at which each outcome of a call that had to wait is logged
    LOG_LEVELS = { ready: :info, not_ready: :warn, error: :error }.freeze

    # @param label [#to_s] identifies the call in logs, NotReady messages, and the on_wait hook
    # @param config [Configuration]
    def initialize(label, config:)
      @label = label
      @config = config
    end

    # @return [Object] the result, once ready
    # @raise [SharedFs::NotReady] if not ready by the deadline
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

    attr_reader :label, :config, :attempts

    # @return [String, nil] the state of something that is not ready, or nil if it is ready
    def observe
      raise NotImplementedError
    end

    # @return [Object] the value to return once ready (called only after observe returns nil)
    def result
      raise NotImplementedError
    end

    # @return [String, Pathname, nil] the path waited for, if any, as given to the on_wait hook
    def path; end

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
      report(:ready, ready_state) if attempts > 1
      result
    end

    # @return [String] how a call that had to wait is described once it is ready
    def ready_state
      'ready'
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
      call_hook(Wait.new(label:, path:, attempts:, elapsed: seconds, outcome:, error:)) if attempts > 1
    end

    # A failing hook (e.g., metrics being unavailable) is logged rather than failing the call.
    def call_hook(wait)
      config.on_wait&.call(wait)
    rescue StandardError => e
      config.logger.error("#{label}: on_wait hook failed: #{e.class}: #{e.message}")
    end

    def describe(state, seconds)
      "#{label}: #{state}, after #{attempts} attempts over #{format('%.1f', seconds)} s"
    end

    def elapsed
      config.clock.call - @started_at
    end
  end
end
