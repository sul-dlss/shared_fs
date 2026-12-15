# frozen_string_literal: true

require 'tmpdir'

RSpec.describe SharedFs, '.wait_for' do
  let(:dir) { Dir.mktmpdir }
  let(:path) { File.join(dir, 'file.txt') }
  let(:log) { StringIO.new }
  let(:waits) { [] }
  let(:on_sleep) { ->(_count) {} }
  let(:sleeper) { SharedFs::FakeSleeper.new { |count| on_sleep.call(count) } }

  before do
    described_class.configure do |config|
      config.logger = Logger.new(log)
      config.sleeper = sleeper
      config.clock = sleeper.clock
      config.on_wait = ->(wait) { waits << wait }
    end
  end

  after do
    described_class.reset_config!
    FileUtils.remove_entry(dir)
  end

  describe 'the on_wait hook' do
    context 'when the file exists' do
      before { File.write(path, 'content') }

      it 'is not called' do
        described_class.wait_for(path)
        expect(waits).to be_empty
      end
    end

    context 'when the file appears after waiting' do
      let(:on_sleep) { ->(count) { File.write(path, 'content') if count == 2 } }

      it 'is called with the path, attempts, elapsed time, and a ready outcome' do
        described_class.wait_for(path)
        expect(waits.size).to eq(1)
        expect(waits.first).to have_attributes(path:, attempts: 3, elapsed: sleeper.sleeps.sum, outcome: :ready,
                                               error: nil)
      end
    end

    context 'when the file never appears' do
      it 'is called with a not_ready outcome and the NotReady error' do
        expect { described_class.wait_for(path, deadline: 10) }.to raise_error(SharedFs::NotReady) do |error|
          expect(waits.first).to have_attributes(path:, attempts: sleeper.sleeps.size + 1, outcome: :not_ready,
                                                 error:)
          expect(waits.first.elapsed).to be_within(1e-9).of(10.0)
        end
      end
    end

    context 'when another error is raised after waiting' do
      before do
        calls = 0
        allow(File).to receive(:open).with(path).and_wrap_original do |original, *args, &block|
          calls += 1
          raise Errno::EACCES if calls == 2

          original.call(*args, &block)
        end
      end

      it 'is called with an error outcome and the error' do
        expect { described_class.wait_for(path) }.to raise_error(Errno::EACCES)
        expect(waits.first).to have_attributes(attempts: 2, outcome: :error, error: an_instance_of(Errno::EACCES))
      end
    end

    context 'when the deadline passes on the first attempt' do
      it 'is not called' do
        expect { described_class.wait_for(path, deadline: 0) }.to raise_error(SharedFs::NotReady)
        expect(waits).to be_empty
      end
    end

    context 'when another error is raised on the first attempt' do
      before { allow(File).to receive(:open).with(path).and_raise(Errno::EACCES) }

      it 'is not called' do
        expect { described_class.wait_for(path) }.to raise_error(Errno::EACCES)
        expect(waits).to be_empty
      end
    end

    context 'when the hook raises' do
      let(:on_sleep) { ->(_count) { File.write(path, 'content') } }

      it 'logs the error and still returns the path' do
        expect(described_class.wait_for(path, on_wait: ->(_wait) { raise 'metrics down' })).to eq(path)
        expect(log.string).to include("ERROR -- : #{path}: on_wait hook failed: RuntimeError: metrics down")
      end
    end
  end
end
