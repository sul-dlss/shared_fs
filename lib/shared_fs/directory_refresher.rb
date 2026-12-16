# frozen_string_literal: true

module SharedFs
  # Lists the directories on the way to a missing path, so that an NFS client checks with the server
  # rather than answering from a cached "not found" (a negative lookup), which can outlast any deadline.
  # Listing a directory is what makes the client look again: retrying an open or stat does not.
  class DirectoryRefresher
    # The most symlinks followed, as on Linux (MAXSYMLINKS), so that a loop of links ends
    MAX_SYMLINKS = 40

    # Lists the deepest existing ancestor of the path and each directory below it on the way to the path.
    # When a symlink on the way doesn't resolve, does the same along its target's path.
    # Best effort: a directory that can't be listed (e.g., EACCES, or removed meanwhile) is skipped.
    # @param path [String, Pathname] a path that was not found
    # @return [String] the path, expanded, with any symlink on the way that doesn't resolve replaced by
    #   its target, so that it names what is missing
    def call(path)
      refresh(File.expand_path(path), MAX_SYMLINKS)
    rescue SystemCallError # e.g., a link removed while being followed
      File.expand_path(path)
    end

    private

    def refresh(path, symlinks_left)
      link, names_after = descend(path)
      return path unless link && symlinks_left.positive?

      refresh(File.join(link_target(link), *names_after), symlinks_left - 1)
    end

    # Lists the deepest existing ancestor of the path and each directory below it, as far as they exist.
    # @return [Array(String, Array<String>), nil] the first symlink on the way that doesn't resolve,
    #   with the names that follow it in the path
    def descend(path)
      dir = deepest_existing_ancestor(path)
      list(dir)
      names = path.delete_prefix(dir).split('/').reject(&:empty?)
      names.each_with_index do |name, index|
        child = File.join(dir, name)
        return [child, names.drop(index + 1)] if !File.directory?(child) && File.symlink?(child)
        break unless File.directory?(child)

        list(dir = child)
      end
      nil
    end

    def deepest_existing_ancestor(path)
      dir = File.dirname(path)
      dir = File.dirname(dir) until File.directory?(dir)
      dir
    end

    # A relative target is relative to the directory that holds the link, as the link's parent really is.
    def link_target(link)
      File.expand_path(File.readlink(link), File.realpath(File.dirname(link)))
    end

    def list(dir)
      Dir.children(dir)
    rescue SystemCallError
      nil
    end
  end
end
