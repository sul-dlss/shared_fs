# frozen_string_literal: true

require 'digest'

module SharedFs
  # The state a file must reach for a wait to be over, beyond existing.
  class Expectation
    # Bytes read at a time when computing a digest
    CHUNK_SIZE = 1024 * 1024

    # @param size [Integer, nil] the expected size in bytes
    # @param md5 [String, nil] the expected MD5 digest, in hexadecimal
    # @param check_proc [Proc, nil] called with the path as a Pathname; returning falsy or raising
    #   SharedFs::NotYet means the file is not ready
    def initialize(size: nil, md5: nil, check_proc: nil)
      @size = size
      @md5 = md5&.downcase
      @check_proc = check_proc
    end

    # Checks the size, then (since it is costlier) the digest.
    # @param io [File] the file, opened
    # @return [String, nil] how the file's size or digest differs from the expected, or nil if they match
    def file_shortfall(io)
      return "size #{delimit(io.size)} of #{delimit(size)}" if size && io.size != size

      'md5 mismatch' if md5 && hexdigest(io) != md5
    end

    # Calls the check proc, if any. Errors other than SharedFs::NotYet are raised.
    # @param path [String, Pathname]
    # @return [String, nil] how the check failed, or nil if it passed (or there is none)
    def check_proc_shortfall(path)
      return unless check_proc

      result = check_proc.call(Pathname(path))
      "block returned #{result.inspect}" unless result
    rescue NotYet => e
      e.message.empty? || e.message == e.class.name ? 'not yet' : "not yet: #{e.message}"
    end

    private

    attr_reader :size, :md5, :check_proc

    # Reads in chunks, so that large files are not held in memory.
    def hexdigest(io)
      digest = Digest::MD5.new
      while (chunk = io.read(CHUNK_SIZE))
        digest.update(chunk)
      end
      digest.hexdigest
    end

    def delimit(number)
      number.to_s.reverse.scan(/\d{1,3}/).join(',').reverse
    end
  end
end
