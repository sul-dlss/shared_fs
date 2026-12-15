# frozen_string_literal: true

module SharedFs
  # A call that had to wait, as given to the on_wait hook.
  # @!attribute path
  #   @return [String, Pathname] the path waited for
  # @!attribute attempts
  #   @return [Integer] the number of attempts made
  # @!attribute elapsed
  #   @return [Float] the seconds spent waiting
  # @!attribute outcome
  #   @return [Symbol] :ready, :not_ready (SharedFs::NotReady was raised), or :error (another error was raised)
  # @!attribute error
  #   @return [Exception, nil] the error raised, if the outcome is not :ready
  Wait = Data.define(:path, :attempts, :elapsed, :outcome, :error)
end
