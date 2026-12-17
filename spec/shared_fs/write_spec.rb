# frozen_string_literal: true

require 'tmpdir'

RSpec.describe SharedFs, '.write' do
  let(:dir) { Dir.mktmpdir }
  let(:path) { File.join(dir, 'file.xml') }

  after { FileUtils.remove_entry(dir) }

  it 'writes what the block writes to the destination and returns the path' do
    expect(described_class.write(path) { |io| io.write('<xml/>') }).to eq(path)
    expect(File.read(path)).to eq('<xml/>')
    expect(Dir.children(dir)).to eq(['file.xml'])
  end

  it 'writes to a hidden sibling temp file and creates the destination only after the block completes' do
    described_class.write(path) do |io|
      io.write('<xml')
      expect(File).not_to exist(path)
      expect(Dir.children(dir)).to contain_exactly(match(/\A\.file\.xml\.shared_fs-[0-9a-f]{12}\.tmp\z/))
      expect(File.dirname(io.path)).to eq(dir)
      io.write('/>')
    end
    expect(File.read(path)).to eq('<xml/>')
  end

  it 'leaves an existing destination unchanged until the block completes' do
    File.write(path, 'old')
    described_class.write(path) do |io|
      io.write('new')
      io.flush
      expect(File.read(path)).to eq('old')
    end
    expect(File.read(path)).to eq('new')
  end

  describe 'permissions' do
    it 'creates a new file with the mode File.write would give it' do
      File.write(File.join(dir, 'reference'), '')
      described_class.write(path) { |io| io.write('x') }
      expect(File.stat(path).mode).to eq(File.stat(File.join(dir, 'reference')).mode)
    end

    it 'keeps the mode of an existing destination' do
      File.write(path, 'old')
      File.chmod(0o640, path)
      described_class.write(path) { |io| io.write('new') }
      expect(File.stat(path).mode & 0o7777).to eq(0o640)
    end
  end

  describe 'durability' do
    let(:events) { [] }
    let(:dir_fsync_error) { nil }

    before do
      allow(File).to receive(:open).and_wrap_original do |original, *args, **kwargs, &block|
        file = original.call(*args, **kwargs)
        allow(file).to receive(:fsync).and_wrap_original do |fsync|
          events << [:fsync, File.basename(file.path)]
          dir_fsync_error && File.directory?(file.path) ? raise(dir_fsync_error) : fsync.call
        end
        next file unless block

        begin
          block.call(file)
        ensure
          file.close
        end
      end
      allow(File).to receive(:rename).and_wrap_original do |rename, *args|
        events << [:rename]
        rename.call(*args)
      end
    end

    it 'fsyncs the temp file before renaming it, and the parent directory after' do
      described_class.write(path) { |io| io.write('<xml/>') }
      expect(events).to match([[:fsync, SharedFs::TEMP_FILE_PATTERN], [:rename], [:fsync, File.basename(dir)]])
    end

    context 'when the file system does not support fsyncing a directory' do
      let(:dir_fsync_error) { Errno::EINVAL }

      it 'writes the file without raising' do
        expect(described_class.write(path) { |io| io.write('<xml/>') }).to eq(path)
        expect(File.read(path)).to eq('<xml/>')
      end
    end

    context 'when fsyncing the directory fails' do
      let(:dir_fsync_error) { Errno::EIO }

      it 'raises the error, with the file already written' do
        expect { described_class.write(path) { |io| io.write('<xml/>') } }.to raise_error(Errno::EIO)
        expect(Dir.children(dir)).to eq(['file.xml'])
        expect(File.read(path)).to eq('<xml/>')
      end
    end
  end

  context 'when the block raises' do
    it 'removes the temp file, leaves an existing destination unchanged, and raises the error' do
      File.write(path, 'old')
      expect do
        described_class.write(path) do |io|
          io.write('partial')
          raise ArgumentError, 'bad'
        end
      end.to raise_error(ArgumentError, 'bad')
      expect(Dir.children(dir)).to eq(['file.xml'])
      expect(File.read(path)).to eq('old')
    end

    it 'removes the temp file and does not create the destination' do
      expect { described_class.write(path) { raise Interrupt } }.to raise_error(Interrupt)
      expect(Dir.children(dir)).to be_empty
    end
  end

  context 'when the block raises and closing the temp file also fails' do
    it 'raises the error from the block and removes the temp file' do
      expect do
        described_class.write(path) do |io|
          allow(io).to receive(:close).and_wrap_original do |close|
            close.call
            raise Errno::EIO
          end
          raise ArgumentError, 'bad'
        end
      end.to raise_error(ArgumentError, 'bad')
      expect(Dir.children(dir)).to be_empty
    end
  end

  context 'when another writer has a temp file of the same name' do
    before { allow(SecureRandom).to receive(:hex).with(6).and_return('0123456789ab') }

    it 'raises without removing the other temp file' do
      other = File.join(dir, '.file.xml.shared_fs-0123456789ab.tmp')
      File.write(other, 'theirs')
      expect { described_class.write(path) { |io| io.write('mine') } }.to raise_error(Errno::EEXIST)
      expect(File.read(other)).to eq('theirs')
      expect(File).not_to exist(path)
    end
  end

  context 'when the destination name is near the limit on a name' do
    let(:path) { File.join(dir, "#{'é' * 120}.xml") }

    it 'shortens the name of the temp file' do
      described_class.write(path) do |io|
        expect(File.basename(io.path).bytesize).to be <= 255
        expect(File.basename(io.path)).to match(SharedFs::TEMP_FILE_PATTERN)
        io.write('x')
      end
      expect(File.read(path)).to eq('x')
    end
  end

  it 'names temp files so that SharedFs::TEMP_FILE_PATTERN matches them' do
    described_class.write(path) do |io|
      expect(File.basename(io.path)).to match(SharedFs::TEMP_FILE_PATTERN)
    end
    expect(%w[file.xml .file.xml .file.xml.tmp].grep(SharedFs::TEMP_FILE_PATTERN)).to be_empty
  end
end
