# frozen_string_literal: true

require 'tmpdir'

RSpec.describe SharedFs, '.wait_for_dir' do
  let(:root) { File.realpath(Dir.mktmpdir) }
  let(:dir) { File.join(root, 'staged') }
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

  context 'when the directory exists with every expected file' do
    before do
      FileUtils.mkdir_p(File.join(dir, 'folder'))
      File.write(File.join(dir, 'a.txt'), 'a')
      File.write(File.join(dir, 'folder', 'b.txt'), 'b')
    end

    it 'returns the directory without sleeping or logging' do
      expect(described_class.wait_for_dir(dir, files: ['a.txt', 'folder/b.txt'])).to eq(dir)
      expect(sleeps).to be_empty
      expect(log.string).to be_empty
    end
  end

  context 'when the directory appears after 3 polls' do
    let(:on_sleep) { ->(count) { Dir.mkdir(dir) if count == 2 } }

    it 'returns the directory and logs the wait' do
      expect(described_class.wait_for_dir(dir)).to eq(dir)
      expect(sleeps.size).to eq(2)
      expect(log.string).to include("INFO -- : #{dir}: ready, after 3 attempts over")
    end
  end

  context 'when the directory never appears' do
    it 'raises NotReady naming the missing directory' do
      expect { described_class.wait_for_dir(dir, files: ['a.txt']) }
        .to raise_error(SharedFs::NotReady, /\A#{dir}: missing, after \d+ attempts over 120.0 s\z/)
    end
  end

  context 'when expected files appear after the directory' do
    let(:on_sleep) do
      lambda do |count|
        File.write(File.join(dir, 'a.txt'), 'a') if count == 1
        FileUtils.mkdir_p(File.join(dir, 'folder'))
        File.write(File.join(dir, 'folder', 'b.txt'), 'b') if count == 3
      end
    end

    before { Dir.mkdir(dir) }

    it 'returns the directory once every expected file is present' do
      expect(described_class.wait_for_dir(dir, files: ['a.txt', 'folder/b.txt'])).to eq(dir)
      expect(sleeps.size).to eq(3)
    end
  end

  context 'when expected files never appear' do
    before do
      Dir.mkdir(dir)
      File.write(File.join(dir, 'a.txt'), 'a')
    end

    it 'raises NotReady listing the missing files' do
      expect { described_class.wait_for_dir(dir, files: ['a.txt', 'b.txt', 'folder/c.txt']) }
        .to raise_error(SharedFs::NotReady,
                        %r{\A#{dir}: exists, missing 2 of 3 files: b.txt, folder/c.txt, after \d+ attempts})
    end
  end

  context 'when an expected file is given twice' do
    before { Dir.mkdir(dir) }

    it 'counts it once' do
      expect { described_class.wait_for_dir(dir, files: ['a.txt', 'a.txt', 'b.txt']) }
        .to raise_error(SharedFs::NotReady, /: exists, missing 2 of 2 files: a.txt, b.txt, after/)
    end
  end

  context 'when a subdirectory holding an expected file stays stale' do
    before do
      FileUtils.mkdir_p(File.join(dir, 'folder'))
      allow(Dir).to receive(:children).and_call_original
      allow(Dir).to receive(:children).with(File.join(dir, 'folder')).and_raise(Errno::ESTALE)
    end

    it 'raises NotReady naming the stale state' do
      expect { described_class.wait_for_dir(dir, files: ['folder/a.txt']) }
        .to raise_error(SharedFs::NotReady, /\A#{dir}: stale, after/)
    end
  end

  context 'when more than 10 expected files never appear' do
    before { Dir.mkdir(dir) }

    it 'raises NotReady listing the first 10 missing files' do
      files = (1..12).map { |n| "file#{n}.txt" }
      expect { described_class.wait_for_dir(dir, files:) }
        .to raise_error(SharedFs::NotReady,
                        /: exists, missing 12 of 12 files: #{files.first(10).join(', ')}, and 2 more, after/)
    end
  end

  context 'when the directory is a file' do
    before { File.write(dir, 'not a directory') }

    it 'raises the error on the first attempt' do
      expect { described_class.wait_for_dir(dir) }.to raise_error(Errno::ENOTDIR)
      expect(sleeps).to be_empty
    end
  end
end
