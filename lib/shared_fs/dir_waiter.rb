# frozen_string_literal: true

module SharedFs
  # Polls a directory until it exists and contains every expected file, backing off between polls until a deadline.
  class DirWaiter < Waiter
    # The most missing files named in the state of a directory that lacks some
    MAX_LISTED_MISSING = 10

    # @param dir [String, Pathname]
    # @param files [Array<String>] the paths of the expected files, relative to the directory
    # @param config [Configuration]
    def initialize(dir, files:, config:)
      super(dir, config:)
      @files = files.map(&:to_s).uniq
    end

    private

    attr_reader :files

    # Lists the directory (and any subdirectories that hold expected files), since listing a directory
    # is what makes an NFS client look again for entries it has cached as missing.
    # @return [String, nil] the state of a directory that is missing, stale, or lacks expected files,
    #   or nil if it is ready
    def observe
      children = { '.' => Dir.children(path) }
      missing = files.reject { |file| present?(file, children) }
      describe_missing(missing) if missing.any?
    rescue *config.transient_errors => e
      transient_state(e)
    end

    # @param file [String] the path of an expected file, relative to the directory
    # @param children [Hash{String => Array<String>, nil}] the entries of each directory listed so far,
    #   by path relative to the directory, or nil for one that is missing
    # @return [Boolean] whether the file is listed in its directory
    def present?(file, children)
      subdir = File.dirname(file)
      children[subdir] = list_subdir(subdir) unless children.key?(subdir)
      children[subdir]&.include?(File.basename(file))
    end

    # A missing subdirectory's ancestors are listed, as a missing file's are by wait_for. A missing
    # subdirectory just means its files are missing; other errors (e.g., ESTALE) are raised to #observe.
    # @return [Array<String>, nil] the entries of the subdirectory, or nil if it is missing
    def list_subdir(subdir)
      subdir_path = File.join(path, subdir)
      Dir.children(subdir_path)
    rescue Errno::ENOENT
      DirectoryRefresher.new.call(subdir_path)
      nil
    end

    # @param missing [Array<String>] the expected files that are not listed
    # @return [String] the state of the directory, naming up to MAX_LISTED_MISSING missing files

    def describe_missing(missing)
      listed = missing.first(MAX_LISTED_MISSING).join(', ')
      listed += ", and #{missing.size - MAX_LISTED_MISSING} more" if missing.size > MAX_LISTED_MISSING
      "exists, missing #{missing.size} of #{files.size} files: #{listed}"
    end
  end
end
