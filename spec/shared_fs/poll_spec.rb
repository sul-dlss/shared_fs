# frozen_string_literal: true

RSpec.describe SharedFs, '.poll' do
  let(:log) { StringIO.new }
  let(:waits) { [] }
  let(:sleeper) { SharedFs::FakeSleeper.new }
  let(:sleeps) { sleeper.sleeps }

  before do
    described_class.configure do |config|
      config.logger = Logger.new(log)
      config.sleeper = sleeper
      config.clock = sleeper.clock
      config.on_wait = ->(wait) { waits << wait }
    end
  end

  after { described_class.reset_config! }

  # @return [Proc] a block that returns each of the results in turn, then the last one
  def returning(*results)
    -> { results.size > 1 ? results.shift : results.first }
  end

  context 'when the block returns a truthy result at once' do
    it 'returns the result without sleeping, logging, or calling the hook' do
      expect(described_class.poll(timeout: 30) { { 'version' => 3 } }).to eq('version' => 3)
      expect(sleeps).to be_empty
      expect(log.string).to be_empty
      expect(waits).to be_empty
    end
  end

  context 'when the block returns falsy results before a truthy one' do
    it 'retries, returns the truthy result, and logs the wait by label' do
      result = described_class.poll(label: 'fetch bc123df4567 v3', timeout: 30, &returning(nil, false, 'content'))
      expect(result).to eq('content')
      expect(sleeps.size).to eq(2)
      expect(log.string).to include(
        "INFO -- : fetch bc123df4567 v3: ready, after 3 attempts over #{format('%.1f', sleeps.sum)} s"
      )
    end

    it 'calls the hook with the label, no path, and a ready outcome' do
      described_class.poll(label: 'fetch', timeout: 30, &returning(nil, 'content'))
      expect(waits.size).to eq(1)
      expect(waits.first).to have_attributes(label: 'fetch', path: nil, attempts: 2, elapsed: sleeps.sum,
                                             outcome: :ready, error: nil)
    end
  end

  context 'when the block raises SharedFs::NotYet before returning a truthy result' do
    it 'retries and returns the result' do
      calls = 0
      result = described_class.poll(timeout: 30) do
        calls += 1
        raise SharedFs::NotYet, 'version 2 of 3' if calls < 3

        'content'
      end
      expect(result).to eq('content')
      expect(sleeps.size).to eq(2)
    end
  end

  context 'when the block never returns a truthy result' do
    it 'raises NotReady by the timeout, naming the label and the last result' do
      expect { described_class.poll(label: 'fetch', timeout: 30) { nil } }
        .to raise_error(SharedFs::NotReady, /\Afetch: block returned nil, after \d+ attempts over 30\.0 s\z/)
      expect(sleeps.sum).to be_within(0.001).of(30)
    end

    it 'logs a warning and calls the hook with a not_ready outcome' do
      poll = -> { described_class.poll(label: 'fetch', timeout: 30) { false } }
      expect(&poll).to raise_error(SharedFs::NotReady) do |error|
        expect(log.string).to include("WARN -- : #{error.message}")
        expect(waits.first).to have_attributes(label: 'fetch', outcome: :not_ready, error:)
      end
    end
  end

  context 'when the block keeps raising SharedFs::NotYet' do
    it 'raises NotReady with the message of the last NotYet' do
      expect { described_class.poll(label: 'fetch', timeout: 30) { raise SharedFs::NotYet, 'version 2 of 3' } }
        .to raise_error(SharedFs::NotReady, /\Afetch: not yet: version 2 of 3, after/)
    end

    it 'reports "not yet" for a NotYet without a message' do
      expect { described_class.poll(label: 'fetch', timeout: 30) { raise SharedFs::NotYet } }
        .to raise_error(SharedFs::NotReady, /\Afetch: not yet, after/)
    end
  end

  context 'without a timeout' do
    it 'waits for the configured deadline' do
      expect { described_class.poll { nil } }.to raise_error(SharedFs::NotReady)
      expect(sleeps.sum).to be_within(0.001).of(120)
    end
  end

  context 'without a label' do
    it 'identifies the call as poll' do
      expect { described_class.poll(timeout: 1) { nil } }
        .to raise_error(SharedFs::NotReady, /\Apoll: block returned nil/)
    end
  end

  context 'with other settings' do
    it 'applies them to this call only' do
      expect { described_class.poll(timeout: 30, base_delay: 10, max_delay: 20, jitter: 0) { nil } }
        .to raise_error(SharedFs::NotReady)
      expect(sleeps).to eq([10, 20])
    end
  end

  context 'with both a timeout and a deadline' do
    it 'raises ArgumentError without calling the block' do
      expect { described_class.poll(timeout: 30, deadline: 60) { raise 'called' } }
        .to raise_error(ArgumentError, 'give timeout or deadline, not both')
    end
  end

  context 'when the block raises another error on the first attempt' do
    it 'raises it without retrying, logging, or calling the hook' do
      expect { described_class.poll(timeout: 30) { raise Errno::ENOENT } }.to raise_error(Errno::ENOENT)
      expect(sleeps).to be_empty
      expect(log.string).to be_empty
      expect(waits).to be_empty
    end
  end

  context 'when the block raises another error after waiting' do
    it 'raises it, logs it by label, and calls the hook with an error outcome' do
      calls = 0
      expect do
        described_class.poll(label: 'fetch', timeout: 30) do
          calls += 1
          raise IOError, 'connection reset' if calls == 2
        end
      end.to raise_error(IOError)
      expect(sleeps.size).to eq(1)
      expect(log.string).to include('ERROR -- : fetch: IOError, after 2 attempts')
      expect(waits.first).to have_attributes(label: 'fetch', attempts: 2, outcome: :error,
                                             error: an_instance_of(IOError))
    end
  end
end
