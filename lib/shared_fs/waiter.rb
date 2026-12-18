# frozen_string_literal: true

module SharedFs
  # Polls a path until the file exists and meets an expectation, backing off between polls until a deadline.
  # Subclasses wait for other states (e.g., DirWaiter, GoneWaiter) by overriding #observe.
  class Waiter < Poller
    # How a path that is not ready is described, by error; other transient errors are described by class name
    STATE_DESCRIPTIONS = { Errno::ENOENT => 'missing', Errno::ESTALE => 'stale' }.freeze

    # @param path [String, Pathname]
    # @param config [Configuration]
    # @param expectation [Expectation] the state the file must reach
    def initialize(path, config:, expectation: Expectation.new)
      super(path, config:)
      @path = path
      @expectation = expectation
    end

    private

    attr_reader :path, :expectation

    # @return [String, Pathname] the path, as given
    def result
      path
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
      transient_state(e)
    end

    # @return [String] the state of a path for which a transient error was raised, refreshing a missing one
    def transient_state(error)
      error.is_a?(Errno::ENOENT) ? refresh_missing : STATE_DESCRIPTIONS.fetch(error.class, error.class.name)
    end

    # Lists the directories on the way to a missing file, so that the next poll isn't answered from
    # a cached "not found".
    # @return [String] the state of the missing file, naming the target of a symlink that doesn't resolve
    def refresh_missing
      missing = STATE_DESCRIPTIONS.fetch(Errno::ENOENT)
      target = DirectoryRefresher.new.call(path)
      target ? "#{missing} symlink target #{target}" : missing
    end
  end
end
