# frozen_string_literal: true

require 'tmpdir'

RSpec.describe SharedFs, '.wait_for_dir and .wait_until_gone' do
  let(:root) { File.realpath(Dir.mktmpdir) }
  let(:dir) { File.join(root, 'staged') }
  let(:waits) { [] }
  let(:on_sleep) { ->(_count) {} }
  let(:sleeper) { SharedFs::FakeSleeper.new { |count| on_sleep.call(count) } }

  before do
    described_class.configure do |config|
      config.logger = Logger.new(nil)
      config.sleeper = sleeper
      config.clock = sleeper.clock
      config.on_wait = ->(wait) { waits << wait }
    end
  end

  after do
    described_class.reset_config!
    FileUtils.remove_entry(root)
  end

  describe 'wait_for_dir' do
    context 'when the expected file appears after waiting' do
      let(:on_sleep) { ->(count) { File.write(File.join(dir, 'a.txt'), 'a') if count == 2 } }

      before { Dir.mkdir(dir) }

      it 'calls the on_wait hook with a ready outcome' do
        described_class.wait_for_dir(dir, files: ['a.txt'])
        expect(waits).to contain_exactly(having_attributes(path: dir, attempts: 3, outcome: :ready, error: nil))
      end
    end

    context 'when the directory never appears' do
      it 'honors a per-call deadline and calls the on_wait hook with a not_ready outcome' do
        expect { described_class.wait_for_dir(dir, deadline: 10) }.to raise_error(SharedFs::NotReady) do |error|
          expect(waits).to contain_exactly(having_attributes(path: dir, outcome: :not_ready, error:))
          expect(waits.first.elapsed).to be_within(1e-9).of(10.0)
        end
      end
    end

    it 'raises ArgumentError for an unknown setting' do
      expect { described_class.wait_for_dir(dir, bogus: 1) }.to raise_error(ArgumentError, /bogus/)
    end
  end

  describe 'wait_until_gone' do
    context 'when the path is removed after waiting' do
      let(:on_sleep) { ->(count) { Dir.rmdir(dir) if count == 2 } }

      before { Dir.mkdir(dir) }

      it 'calls the on_wait hook with a ready outcome' do
        described_class.wait_until_gone(dir)
        expect(waits).to contain_exactly(having_attributes(path: dir, attempts: 3, outcome: :ready, error: nil))
      end
    end

    context 'when the path persists' do
      before { Dir.mkdir(dir) }

      it 'honors a per-call deadline and calls the on_wait hook with a not_ready outcome' do
        expect { described_class.wait_until_gone(dir, deadline: 10) }.to raise_error(SharedFs::NotReady) do |error|
          expect(waits).to contain_exactly(having_attributes(path: dir, outcome: :not_ready, error:))
          expect(waits.first.elapsed).to be_within(1e-9).of(10.0)
        end
      end
    end

    it 'raises ArgumentError for an unknown setting' do
      expect { described_class.wait_until_gone(dir, bogus: 1) }.to raise_error(ArgumentError, /bogus/)
    end
  end
end
