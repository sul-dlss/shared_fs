# frozen_string_literal: true

module SharedFs
  # Polls a path until it no longer exists, backing off between polls until a deadline.
  class GoneWaiter < Waiter
    private

    # Lists the parent directory rather than checking the path, since an NFS client can answer a check
    # from cached attributes of a path that has been removed, but looks again when the directory is listed.
    # A symlink is checked for itself, not its target.
    # A missing parent directory means the path is gone, whatever the transient errors are.
    # @return [String, nil] the state of a path that still exists (or is stale), or nil if it is gone
    def observe
      'exists' if Dir.children(File.dirname(path)).include?(File.basename(path))
    rescue Errno::ENOENT
      nil
    rescue *config.transient_errors => e
      STATE_DESCRIPTIONS.fetch(e.class, e.class.name)
    end

    def ready_state
      'gone'
    end
  end
end
