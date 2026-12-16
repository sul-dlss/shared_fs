# frozen_string_literal: true

require 'tmpdir'

RSpec.describe SharedFs, '.wait_for with expectations' do
  let(:dir) { Dir.mktmpdir }
  let(:path) { File.join(dir, 'file.txt') }
  let(:log) { StringIO.new }
  let(:on_sleep) { ->(_count) {} }
  let(:sleeper) { SharedFs::FakeSleeper.new { |count| on_sleep.call(count) } }
  # MD5 of 'complete', from `printf complete | md5sum`
  let(:digest) { 'd9a22d7a8178d5b42a8750123cbfe5b1' }

  before do
    described_class.configure do |config|
      config.logger = Logger.new(log)
      config.sleeper = sleeper
      config.clock = sleeper.clock
    end
  end

  after do
    described_class.reset_config!
    FileUtils.remove_entry(dir)
  end

  describe 'size:' do
    context 'when the file grows to the expected size after 3 polls' do
      before { File.write(path, 'a' * 1024) }

      let(:on_sleep) { ->(count) { File.write(path, 'a' * 5000) if count == 2 } }

      it 'returns the path' do
        expect(described_class.wait_for(path, size: 5000)).to eq(path)
        expect(sleeper.sleeps.size).to eq(2)
      end
    end

    context 'when the file never reaches the expected size' do
      before { File.write(path, 'a' * 1024) }

      it 'raises NotReady reporting the observed and expected sizes' do
        expect { described_class.wait_for(path, size: 5_000_000) }
          .to raise_error(SharedFs::NotReady, /: exists, size 1,024 of 5,000,000, after \d+ attempts over 120.0 s/)
      end
    end

    context 'when the file is missing' do
      it 'raises NotReady reporting it missing' do
        expect { described_class.wait_for(path, size: 5) }.to raise_error(SharedFs::NotReady, /: missing, after/)
      end
    end
  end

  describe 'md5:' do
    context 'when the file reaches the expected content after 3 polls' do
      before { File.write(path, 'partial') }

      let(:on_sleep) { ->(count) { File.write(path, 'complete') if count == 2 } }

      it 'returns the path' do
        expect(described_class.wait_for(path, md5: digest)).to eq(path)
        expect(sleeper.sleeps.size).to eq(2)
      end
    end

    context 'when the expected digest is in upper case' do
      before { File.write(path, 'complete') }

      it 'returns the path' do
        expect(described_class.wait_for(path, md5: digest.upcase)).to eq(path)
      end
    end

    context 'when the file never has the expected content' do
      before { File.write(path, 'partial') }

      it 'raises NotReady reporting the mismatch' do
        expect { described_class.wait_for(path, md5: digest) }
          .to raise_error(SharedFs::NotReady, /: exists, md5 mismatch, after \d+ attempts/)
      end
    end
  end

  describe 'size: and md5: combined' do
    context 'when the size matches but the content does not' do
      before { File.write(path, 'Complete') }

      it 'raises NotReady reporting the md5 mismatch' do
        expect { described_class.wait_for(path, size: 8, md5: digest) }
          .to raise_error(SharedFs::NotReady, /: exists, md5 mismatch, after/)
      end
    end

    context 'when the file reaches both after 3 polls' do
      before { File.write(path, 'partial') }

      let(:on_sleep) { ->(count) { File.write(path, 'complete') if count == 2 } }

      it 'returns the path' do
        expect(described_class.wait_for(path, size: 8, md5: digest)).to eq(path)
        expect(sleeper.sleeps.size).to eq(2)
      end
    end
  end

  describe 'a block' do
    before { File.write(path, 'partial') }

    context 'when the block returns falsy until the 3rd poll' do
      let(:on_sleep) { ->(count) { File.write(path, 'complete') if count == 2 } }

      it 'yields the path as a Pathname and returns the path' do
        expect(described_class.wait_for(path) { |p| p.read == 'complete' }).to eq(path)
        expect(sleeper.sleeps.size).to eq(2)
      end
    end

    context 'when the block always returns falsy' do
      it 'raises NotReady reporting what the block returned' do
        expect { described_class.wait_for(path) { nil } }
          .to raise_error(SharedFs::NotReady, /: exists, block returned nil, after \d+ attempts/)
      end
    end

    context 'when the block raises NotYet until the 3rd poll' do
      let(:on_sleep) { ->(count) { File.write(path, 'complete') if count == 2 } }

      it 'returns the path' do
        result = described_class.wait_for(path) { |p| p.read == 'complete' or raise SharedFs::NotYet }
        expect(result).to eq(path)
        expect(sleeper.sleeps.size).to eq(2)
      end
    end

    context 'when the block always raises NotYet with a message' do
      it 'raises NotReady reporting the message' do
        expect { described_class.wait_for(path) { raise SharedFs::NotYet, 'version 2 of 3' } }
          .to raise_error(SharedFs::NotReady, /: exists, not yet: version 2 of 3, after \d+ attempts/)
      end
    end

    context 'when the block always raises NotYet without a message' do
      it 'raises NotReady reporting not yet' do
        expect { described_class.wait_for(path) { raise SharedFs::NotYet } }
          .to raise_error(SharedFs::NotReady, /: exists, not yet, after \d+ attempts/)
      end
    end

    context 'when the block raises another error' do
      it 'raises the error on the first attempt' do
        expect { described_class.wait_for(path) { raise ArgumentError, 'bad XML' } }
          .to raise_error(ArgumentError, 'bad XML')
        expect(sleeper.sleeps).to be_empty
      end
    end

    context 'when the block raises another error after waiting' do
      it 'logs the wait, calls on_wait, and raises the error' do
        waits = []
        described_class.configure { |config| config.on_wait = ->(wait) { waits << wait } }
        calls = 0
        expect do
          described_class.wait_for(path) do
            calls += 1
            raise ArgumentError, 'bad XML' if calls == 3
          end
        end.to raise_error(ArgumentError)
        expect(log.string).to include("ERROR -- : #{path}: ArgumentError, after 3 attempts over")
        expect(waits.map(&:outcome)).to eq([:error])
      end
    end

    context 'when the block raises an error that is transient when opening the file' do
      it 'raises the error on the first attempt' do
        expect { described_class.wait_for(path) { raise Errno::ENOENT, 'other.txt' } }
          .to raise_error(Errno::ENOENT)
        expect(sleeper.sleeps).to be_empty
      end
    end

    context 'when the block raises NotYet with an empty message' do
      it 'raises NotReady reporting not yet' do
        expect { described_class.wait_for(path) { raise SharedFs::NotYet, '' } }
          .to raise_error(SharedFs::NotReady, /: exists, not yet, after \d+ attempts/)
      end
    end

    context 'when the file is missing' do
      before { File.delete(path) }

      it 'raises NotReady reporting it missing, without calling the block' do
        called = false
        expect { described_class.wait_for(path) { called = true } }
          .to raise_error(SharedFs::NotReady, /: missing, after/)
        expect(called).to be false
      end
    end

    context 'when combined with size:' do
      let(:on_sleep) { ->(count) { File.write(path, 'complete') if count == 2 } }

      it 'calls the block only once the size matches' do
        seen = []
        described_class.wait_for(path, size: 8) { |p| seen << p.read }
        expect(seen).to eq(['complete'])
      end
    end
  end
end
