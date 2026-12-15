# frozen_string_literal: true

module SharedFs
  # Raised when a file has not reached the expected state by the deadline.
  class NotReady < StandardError; end
end
