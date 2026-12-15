# frozen_string_literal: true

module SharedFs
  # Raised by a SharedFs.wait_for block to mean "not ready yet", so the file is polled again.
  # Its message, if any, describes the state (e.g., in SharedFs::NotReady).
  class NotYet < StandardError
    def initialize(message = 'not yet')
      super
    end
  end
end
