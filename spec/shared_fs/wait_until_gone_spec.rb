# frozen_string_literal: true

require 'tmpdir'

RSpec.describe SharedFs, '.wait_until_gone' do
  let(:root) { File.realpath(Dir.mktmpdir) }
  let(:path) { File.join(root, 'staged') }
  let(:log) { StringIO.new }
  let(:on_sleep) { ->(_count) {} }
  let(:sleeper) { SharedFs::FakeSleeper.new { |count| on_sleep.call(count) } }
  let(:sleeps) { sleeper.sleeps }

  before do
    described_class.configure do |config|
      config.logger = Logger.new(log)
      config.sleeper = sleeper
      config.clock = sleeper.clock
    end
  end

  after do
    described_class.reset_config!
    FileUtils.remove_entry(root)
  end

  context 'when the path does not exist' do
    it 'returns the path without sleeping or logging' do
      expect(described_class.wait_until_gone(path)).to eq(path)
      expect(sleeps).to be_empty
      expect(log.string).to be_empty
    end
  end

  context 'when the parent directory does not exist' do
    let(:path) { File.join(root, 'missing', 'staged') }

    it 'returns the path without sleeping' do
      expect(described_class.wait_until_gone(path)).to eq(path)
      expect(sleeps).to be_empty
    end
  end

  context 'when the parent directory does not exist and ENOENT is not a transient error' do
    let(:path) { File.join(root, 'missing', 'staged') }

    it 'returns the path' do
      expect(described_class.wait_until_gone(path, transient_errors: [Errno::ESTALE])).to eq(path)
    end
  end

  context 'when the directory is removed after 3 polls' do
    let(:on_sleep) { ->(count) { FileUtils.rm_r(path) if count == 2 } }

    before do
      Dir.mkdir(path)
      File.write(File.join(path, 'file.txt'), 'content')
    end

    it 'returns the path and logs the wait' do
      expect(described_class.wait_until_gone(path)).to eq(path)
      expect(sleeps.size).to eq(2)
      expect(log.string).to include("INFO -- : #{path}: gone, after 3 attempts over")
    end
  end

  context 'when the path persists' do
    before { File.write(path, 'content') }

    it 'raises NotReady at the deadline' do
      expect { described_class.wait_until_gone(path) }
        .to raise_error(SharedFs::NotReady, /\A#{path}: exists, after \d+ attempts over 120.0 s\z/)
      expect(log.string).to include("WARN -- : #{path}: exists, after")
    end
  end

  context 'when the path is a symlink whose target does not exist' do
    before { File.symlink(File.join(root, 'missing'), path) }

    it 'waits for the symlink itself to be removed' do
      expect { described_class.wait_until_gone(path, deadline: 1) }.to raise_error(SharedFs::NotReady, /: exists,/)
    end
  end

  context 'when listing the parent directory is stale at first' do
    before do
      allow(Dir).to receive(:children).and_call_original
      calls = 0
      allow(Dir).to receive(:children).with(root).and_wrap_original do |original, *args|
        calls += 1
        raise Errno::ESTALE if calls == 1

        original.call(*args)
      end
    end

    it 'retries and returns the path' do
      expect(described_class.wait_until_gone(path)).to eq(path)
      expect(sleeps.size).to eq(1)
    end
  end

  context 'when listing the parent directory fails for another reason' do
    before do
      allow(Dir).to receive(:children).and_call_original
      allow(Dir).to receive(:children).with(root).and_raise(Errno::EACCES)
    end

    it 'raises the error on the first attempt' do
      expect { described_class.wait_until_gone(path) }.to raise_error(Errno::EACCES)
      expect(sleeps).to be_empty
    end
  end
end
