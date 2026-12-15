# frozen_string_literal: true

require 'digest'
require 'pathname' # rubocop:disable Lint/RedundantRequireStatement -- not loaded by default in Ruby 3.4

module SharedFs
  # The state a file must reach for SharedFs.wait_for to return.
  class Expectation
    # Bytes read at a time when computing a digest, so large files are not read into memory at once
    CHUNK_SIZE = 1024 * 1024

    # @param size [Integer, nil] the expected size in bytes
    # @param md5 [String, nil] the expected MD5 digest, in hexadecimal
    # @param block [#call, nil] called with the path as a Pathname; a falsy result, or raising SharedFs::NotYet,
    #   means "not ready"
    def initialize(size: nil, md5: nil, &block)
      @size = size
      @md5 = md5&.downcase
      @block = block
    end

    # Checks the cheapest expectations first, stopping at the first that is not met.
    # @param file [File] the file, opened for reading
    # @return [String, nil] the state of a file that is not ready, or nil if it is ready
    def unmet_state(file)
      check_size(file) || check_md5(file) || check_block(file)
    end

    private

    attr_reader :size, :md5, :block

    def check_size(file)
      observed = file.size
      "exists, size #{delimit(observed)} of #{delimit(size)}" if size && observed != size
    end

    def check_md5(file)
      return unless md5

      observed = digest(file)
      "md5 mismatch (expected #{md5}, got #{observed})" unless observed == md5
    end

    def check_block(file)
      return unless block

      result = block.call(Pathname(file.path))
      "block returned #{result.inspect}" unless result
    rescue NotYet => e
      e.message
    end

    def digest(file)
      hasher = Digest::MD5.new
      while (chunk = file.read(CHUNK_SIZE))
        hasher << chunk
      end
      hasher.hexdigest
    end

    def delimit(number)
      number.to_s.reverse.scan(/\d{1,3}/).join(',').reverse
    end
  end
end
