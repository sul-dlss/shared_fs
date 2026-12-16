# frozen_string_literal: true

module SharedFs
  # Raised by a wait_for block to say the file is not ready yet, so the wait goes on.
  # Its message, if any, is reported as the last observed state.
  class NotYet < StandardError; end
end
