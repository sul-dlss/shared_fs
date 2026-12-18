# frozen_string_literal: true

module SharedFs
  # Directory helpers that tolerate shared file system quirks.
  module Directory
    # Matches the basename of a file that an NFS client has renamed because it was deleted while open
    # (a "silly rename"); the client removes it once the file is closed.
    NFS_SILLY_RENAME_PATTERN = /\A\.nfs/

    module_function

    # Creates a directory and any missing parents. EEXIST is success, since another process
    # (on this host or another) may create the directory concurrently, unless something
    # other than a directory is seen at the path.
    # @param dir [String, Pathname]
    # @return [String, Pathname] dir
    def mkdir_p(dir)
      mkdir(dir)
    rescue Errno::ENOENT
      mkdir_p(File.dirname(dir))
      mkdir(dir)
    end

    # @param dir [String, Pathname]
    # @return [Array<String>] the names of the entries in dir, without . and .., .nfs* files,
    #   or temp files that SharedFs.write or SharedFs.copy is writing
    def entries(dir)
      Dir.children(dir).grep_v(NFS_SILLY_RENAME_PATTERN).grep_v(AtomicWriter::TEMP_FILE_PATTERN)
    end

    def mkdir(dir)
      Dir.mkdir(dir)
      dir
    rescue Errno::EEXIST
      raise unless directory_or_unseen?(dir)

      dir
    end

    # An NFS client can cache that a path doesn't exist after another host has created it,
    # so a path that can't be seen at all after EEXIST is taken to be the directory.
    def directory_or_unseen?(dir)
      File.stat(dir).directory?
    rescue Errno::ENOENT, Errno::ESTALE
      !File.symlink?(dir)
    end
    private_class_method :mkdir, :directory_or_unseen?
  end
end
