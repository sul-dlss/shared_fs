# frozen_string_literal: true

require 'tmpdir'

RSpec.describe SharedFs, '.wait_for' do
  let(:dir) { Dir.mktmpdir }
  let(:path) { File.join(dir, 'file.txt') }
  let(:log) { StringIO.new }
  let(:sleeps) { [] }
  let(:clock) { [100.0] }
  let(:on_sleep) { ->(_count) {} }

  before do
    allow(Process).to receive(:clock_gettime).and_call_original
    allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC) { clock[0] }
    described_class.logger = Logger.new(log)
    described_class.sleeper = lambda do |seconds|
      sleeps << seconds
      clock[0] += seconds
      on_sleep.call(sleeps.size)
    end
  end

  after do
    described_class.logger = nil
    described_class.sleeper = nil
    FileUtils.remove_entry(dir)
  end

  context 'when the file exists' do
    before { File.write(path, 'content') }

    it 'returns the path without sleeping or logging' do
      expect(described_class.wait_for(path)).to eq(path)
      expect(sleeps).to be_empty
      expect(log.string).to be_empty
    end
  end

  context 'when the file appears after 3 polls' do
    let(:on_sleep) { ->(count) { File.write(path, 'content') if count == 2 } }

    it 'returns the path and logs the wait' do
      expect(described_class.wait_for(path)).to eq(path)
      expect(sleeps.size).to eq(2)
      expect(log.string).to include("INFO -- : #{path}: ready, after 3 attempts over #{format('%.1f', sleeps.sum)} s")
    end
  end

  context 'when opening the file is stale at first' do
    before do
      File.write(path, 'content')
      calls = 0
      allow(File).to receive(:open).with(path).and_wrap_original do |original, *args, &block|
        calls += 1
        raise Errno::ESTALE if calls == 1

        original.call(*args, &block)
      end
    end

    it 'retries and returns the path' do
      expect(described_class.wait_for(path)).to eq(path)
      expect(sleeps.size).to eq(1)
    end
  end

  context 'when the file stays stale' do
    before { allow(File).to receive(:open).with(path).and_raise(Errno::ESTALE) }

    it 'raises NotReady naming the stale state' do
      expect { described_class.wait_for(path) }.to raise_error(SharedFs::NotReady, /: stale, after/)
    end
  end

  context 'when opening the file fails for another reason' do
    before { allow(File).to receive(:open).with(path).and_raise(Errno::EACCES) }

    it 'raises the error on the first attempt' do
      expect { described_class.wait_for(path) }.to raise_error(Errno::EACCES)
      expect(sleeps).to be_empty
    end
  end

  context 'when opening the file fails for another reason after waiting' do
    before do
      calls = 0
      allow(File).to receive(:open).with(path).and_wrap_original do |original, *args, &block|
        calls += 1
        raise Errno::EACCES if calls == 3

        original.call(*args, &block)
      end
    end

    it 'logs the wait and raises the error' do
      expect { described_class.wait_for(path) }.to raise_error(Errno::EACCES)
      expect(log.string).to include("ERROR -- : #{path}: Errno::EACCES, after 3 attempts over")
    end
  end

  context 'when the file never appears' do
    it 'raises NotReady at the deadline, giving state, attempts, and elapsed time' do
      expect { described_class.wait_for(path) }.to raise_error(SharedFs::NotReady) do |error|
        message = "#{path}: missing, after #{sleeps.size + 1} attempts over 120.0 s"
        expect(error.message).to eq(message)
        expect(log.string).to include("WARN -- : #{message}")
      end
      expect(sleeps.sum).to be_within(1e-9).of(120.0)
    end

    it 'backs off exponentially with jitter, capped, until the deadline' do
      srand(1234)
      expect { described_class.wait_for(path) }.to raise_error(SharedFs::NotReady)

      # Backoff doubles from 0.5 s, with each sleep jittered to between half and all of it, up to 15 s.
      backoff_sleeps = sleeps[0..-2] # the last sleep is cut short by the deadline
      backoffs = backoff_sleeps.each_index.map { |i| [0.5 * (2**i), 15].min }
      backoff_sleeps.zip(backoffs).each do |slept, backoff|
        expect(slept).to be_between(backoff / 2, backoff)
      end
      expect(backoff_sleeps).not_to eq(backoffs)
      expect(sleeps.max).to be <= 15
      expect(sleeps.sum).to be_within(1e-9).of(120.0)
    end
  end
end
