# frozen_string_literal: true

module SharedFs
  # Polls a block until it returns a truthy result, for latency that appears other than as a file
  # (e.g., as an HTTP response), backing off between polls until a deadline.
  class BlockPoller < Poller
    # @param label [#to_s] identifies the poll in logs, NotReady messages, and the on_wait hook
    # @param config [Configuration]
    # @param block [Proc] returns a falsy value or raises SharedFs::NotYet while not ready
    def initialize(label, config:, &block)
      super(label, config:)
      @block = block
    end

    private

    # result is the block's last result, set by observe
    attr_reader :block, :result

    # Errors other than SharedFs::NotYet are raised.
    # @return [String, nil] how the block said it is not ready, or nil if it returned a truthy result
    def observe
      @result = block.call
      "block returned #{result.inspect}" unless result
    rescue NotYet => e
      e.state
    end
  end
end
