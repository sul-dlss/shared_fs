# frozen_string_literal: true

module SharedFs
  # A sleeper for tests: records sleeps instead of sleeping, and advances a fake clock by each one,
  # so that deadlines pass without real time passing.
  #
  # @example
  #   sleeper = SharedFs::FakeSleeper.new
  #   SharedFs.configure do |config|
  #     config.sleeper = sleeper
  #     config.clock = sleeper.clock
  #   end
  class FakeSleeper
    # @return [Array<Numeric>] the seconds of each sleep, in order
    attr_reader :sleeps

    # @yieldparam count [Integer] the number of sleeps so far, after each sleep
    #   (e.g., to create a file partway through a wait)
    def initialize(&after_sleep)
      @sleeps = []
      @now = 0.0
      @after_sleep = after_sleep
    end

    # Records a sleep and advances the clock.
    # @param seconds [Numeric]
    def call(seconds)
      sleeps << seconds
      @now += seconds
      @after_sleep&.call(sleeps.size)
    end

    # @return [#call] a clock that returns the total seconds slept
    def clock
      -> { @now }
    end
  end
end
