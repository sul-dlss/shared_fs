# frozen_string_literal: true

require 'zeitwerk'

Zeitwerk::Loader.for_gem.setup

# Utilities for reading and writing files on shared file systems despite latency.
module SharedFs
end
