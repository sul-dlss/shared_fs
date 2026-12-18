# frozen_string_literal: true

module SharedFs
  # A call that had to wait, as given to the on_wait hook.
  # @!attribute label
  #   @return [#to_s] what was waited for: the path, for wait_for; the label, for poll
  # @!attribute path
  #   @return [String, Pathname, nil] the path waited for, for wait_for; nil for poll
  # @!attribute attempts
  #   @return [Integer] the number of attempts made
  # @!attribute elapsed
  #   @return [Float] the seconds spent waiting
  # @!attribute outcome
  #   @return [Symbol] :ready, :not_ready (SharedFs::NotReady was raised), or :error (another error was raised)
  # @!attribute error
  #   @return [Exception, nil] the error raised, if the outcome is not :ready
  Wait = Data.define(:label, :path, :attempts, :elapsed, :outcome, :error)
end
