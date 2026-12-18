# frozen_string_literal: true

module SharedFs
  # Raised by a wait_for or poll block to say it is not ready yet, so the wait goes on.
  # Its message, if any, is reported as the last observed state.
  class NotYet < StandardError
    # @return [String] the state reported for this error: "not yet", followed by its message, if any
    def state
      message.empty? || message == self.class.name ? 'not yet' : "not yet: #{message}"
    end
  end
end
