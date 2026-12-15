# frozen_string_literal: true

require 'tmpdir'

RSpec.describe SharedFs, '.configure' do
  let(:dir) { Dir.mktmpdir }
  let(:path) { File.join(dir, 'file.txt') }
  let(:sleeper) { SharedFs::FakeSleeper.new }

  before do
    described_class.configure do |config|
      config.logger = Logger.new(File::NULL)
      config.sleeper = sleeper
      config.clock = sleeper.clock
    end
  end

  after do
    described_class.reset_config!
    FileUtils.remove_entry(dir)
  end

  it 'logs to standard error by default' do
    described_class.reset_config!
    expect { described_class.config.logger.warn('a message') }.to output(/WARN -- shared_fs: a message/).to_stderr
  end

  it 'changes the deadline of wait_for' do
    described_class.configure { |config| config.deadline = 10 }

    expect { described_class.wait_for(path) }.to raise_error(SharedFs::NotReady, /over 10.0 s/)
    expect(sleeper.sleeps.sum).to be_within(1e-9).of(10.0)
  end

  it 'changes the backoff of wait_for' do
    described_class.configure do |config|
      config.base_delay = 1
      config.max_delay = 3
      config.jitter = 0
    end

    expect { described_class.wait_for(path) }.to raise_error(SharedFs::NotReady)
    expect(sleeper.sleeps.first(4)).to eq([1, 2, 3, 3])
  end

  it 'rejects jitter outside 0 to 1' do
    expect { described_class.configure { |config| config.jitter = 1.5 } }.to raise_error(ArgumentError, /jitter/)
    expect { described_class.wait_for(path, jitter: -0.1) }.to raise_error(ArgumentError, /jitter/)
  end

  it 'applies per-call overrides to that call only' do
    expect { described_class.wait_for(path, deadline: 5) }.to raise_error(SharedFs::NotReady, /over 5.0 s/)
    expect { described_class.wait_for(path) }.to raise_error(SharedFs::NotReady, /over 120.0 s/)
    expect(described_class.config.deadline).to eq(120)
  end

  it 'rejects an override that is not a setting' do
    expect { described_class.wait_for(path, timeout: 5) }.to raise_error(ArgumentError, /timeout/)
  end

  context 'when an errno is added to the transient errors' do
    before do
      described_class.configure { |config| config.transient_errors += [Errno::EIO] }
      calls = 0
      allow(File).to receive(:open).with(path).and_wrap_original do |original, *args, &block|
        calls += 1
        raise Errno::EIO if calls == 1

        original.call(*args, &block)
      end
      File.write(path, 'content')
    end

    it 'retries the error' do
      expect(described_class.wait_for(path)).to eq(path)
      expect(sleeper.sleeps.size).to eq(1)
    end
  end

  context 'when an added transient errno persists' do
    before do
      allow(File).to receive(:open).with(path).and_raise(Errno::EIO)
    end

    it 'raises NotReady naming the error' do
      expect { described_class.wait_for(path, transient_errors: [Errno::EIO]) }
        .to raise_error(SharedFs::NotReady, /: Errno::EIO, after/)
    end
  end
end
