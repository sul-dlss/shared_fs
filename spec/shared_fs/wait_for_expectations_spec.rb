# frozen_string_literal: true

require 'digest'
require 'tmpdir'

RSpec.describe SharedFs, '.wait_for' do
  let(:dir) { Dir.mktmpdir }
  let(:path) { File.join(dir, 'file.txt') }
  let(:log) { StringIO.new }
  let(:on_sleep) { ->(_count) {} }
  let(:sleeper) { SharedFs::FakeSleeper.new { |count| on_sleep.call(count) } }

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
    context 'when the file grows to the expected size after 2 polls' do
      before { File.write(path, 'con') }

      let(:on_sleep) { ->(count) { File.write(path, 'content') if count == 1 } }

      it 'returns the path' do
        expect(described_class.wait_for(path, size: 7)).to eq(path)
        expect(sleeper.sleeps.size).to eq(1)
      end
    end

    context 'when the file never reaches the expected size' do
      before { File.write(path, 'x' * 1024) }

      it 'raises NotReady giving the observed and expected sizes' do
        expect { described_class.wait_for(path, size: 5_000_000) }
          .to raise_error(SharedFs::NotReady, /: exists, size 1,024 of 5,000,000, after \d+ attempts over 120.0 s\z/)
      end
    end
  end

  describe 'md5:' do
    let(:digest) { '9a0364b9e99bb480dd25e1f0284c8555' } # MD5 of "content"

    context 'when the file gets the expected content after 2 polls' do
      before { File.write(path, 'partial') }

      let(:on_sleep) { ->(count) { File.write(path, 'content') if count == 1 } }

      it 'returns the path' do
        expect(described_class.wait_for(path, md5: digest)).to eq(path)
        expect(sleeper.sleeps.size).to eq(1)
      end
    end

    context 'when the expected digest is in upper case' do
      before { File.write(path, 'content') }

      it 'returns the path without waiting' do
        expect(described_class.wait_for(path, md5: digest.upcase)).to eq(path)
        expect(sleeper.sleeps).to be_empty
      end
    end

    context 'when the file never gets the expected content' do
      before { File.write(path, 'other') }

      it 'raises NotReady reporting the mismatch' do
        expect { described_class.wait_for(path, md5: digest) }
          .to raise_error(SharedFs::NotReady,
                          /: md5 mismatch \(expected #{digest}, got 795f3202b17cb6bc3d4b771d8c6c9eaf\), after/)
      end
    end
  end

  describe 'a block' do
    before { File.write(path, '<a>') }

    let(:complete) { ->(pathname) { pathname.read.end_with?('</a>') } }

    context 'when the block is truthy after 2 polls' do
      let(:on_sleep) { ->(count) { File.write(path, '<a></a>') if count == 1 } }

      it 'yields the path as a Pathname and returns the path' do
        yielded = []
        expect(described_class.wait_for(path) do |pathname|
          (yielded << pathname) && complete.call(pathname)
        end).to eq(path)
        expect(yielded).to eq([Pathname(path)] * 2)
        expect(sleeper.sleeps.size).to eq(1)
      end
    end

    context 'when the block stays falsy' do
      it 'raises NotReady naming the block result' do
        expect { described_class.wait_for(path, &complete) }
          .to raise_error(SharedFs::NotReady, /: block returned false, after/)
      end
    end

    context 'when the block raises NotYet with a message' do
      it 'retries, then raises NotReady giving the message' do
        expect { described_class.wait_for(path) { raise SharedFs::NotYet, 'unclosed tag' } }
          .to raise_error(SharedFs::NotReady, /: unclosed tag, after/)
        expect(sleeper.sleeps).not_to be_empty
      end
    end

    context 'when the block raises NotYet without a message' do
      let(:on_sleep) { ->(count) { File.write(path, '<a></a>') if count == 1 } }

      it 'retries until the block succeeds' do
        result = described_class.wait_for(path) { |pathname| complete.call(pathname) || raise(SharedFs::NotYet) }
        expect(result).to eq(path)
        expect(sleeper.sleeps.size).to eq(1)
      end

      it 'raises NotReady describing the state as not yet' do
        expect { described_class.wait_for(path, deadline: 1) { raise SharedFs::NotYet } }
          .to raise_error(SharedFs::NotReady, /: not yet, after/)
      end
    end

    context 'when the block raises a transient error' do
      it 'retries, as for a missing file' do
        expect { described_class.wait_for(path) { raise Errno::ESTALE } }
          .to raise_error(SharedFs::NotReady, /: stale, after/)
        expect(sleeper.sleeps).not_to be_empty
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
      it 'logs the wait, calls the on_wait hook, and raises the error' do
        waits = []
        attempts = 0
        expect do
          described_class.wait_for(path, on_wait: ->(wait) { waits << wait }) do
            attempts += 1
            attempts < 3 ? false : raise(ArgumentError, 'bad XML')
          end
        end.to raise_error(ArgumentError, 'bad XML')
        expect(log.string).to include("ERROR -- : #{path}: ArgumentError, after 3 attempts over")
        expect(waits.map(&:outcome)).to eq([:error])
      end
    end
  end

  describe 'combined expectations' do
    let(:digest) { '9a0364b9e99bb480dd25e1f0284c8555' } # MD5 of "content"

    context 'when the file meets all of them after 3 polls' do
      before { File.write(path, 'con') }

      let(:on_sleep) do
        lambda do |count|
          File.write(path, 'CONTENT') if count == 1 # the right size, but the wrong digest
          File.write(path, 'content') if count == 2
        end
      end

      it 'returns the path' do
        expect(described_class.wait_for(path, size: 7, md5: digest) { |pathname| pathname.read == 'content' })
          .to eq(path)
        expect(sleeper.sleeps.size).to eq(2)
      end
    end

    context 'when the size is right but the digest is not' do
      before { File.write(path, 'CONTENT') }

      it 'raises NotReady reporting the md5 mismatch' do
        expect { described_class.wait_for(path, size: 7, md5: digest) }
          .to raise_error(SharedFs::NotReady, /: md5 mismatch/)
      end
    end

    context 'when the size is wrong' do
      before { File.write(path, 'con') }

      it 'raises NotReady reporting the size, without calling the block' do
        called = false
        expect { described_class.wait_for(path, size: 7, md5: digest) { called = true } }
          .to raise_error(SharedFs::NotReady, /: exists, size 3 of 7, after/)
        expect(called).to be(false)
      end
    end
  end
end
