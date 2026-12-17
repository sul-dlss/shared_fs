# frozen_string_literal: true

require 'tmpdir'

# Directory listings are observed through Dir.children. A cached negative lookup is simulated by
# creating an entry only once its parent directory is listed, as an NFS client sees it only then.
RSpec.describe SharedFs, '.wait_for refreshing directories' do
  let(:dir) { File.realpath(Dir.mktmpdir) }
  let(:listed) { [] }
  let(:appear_on_listing) { {} } # directory listed => entry to create, as [path, :dir or :file]
  let(:sleeper) { SharedFs::FakeSleeper.new }

  before do
    described_class.configure do |config|
      config.logger = Logger.new(nil)
      config.sleeper = sleeper
      config.clock = sleeper.clock
    end
    allow(Dir).to receive(:children).and_wrap_original do |original, listed_dir|
      listed << listed_dir
      entry, kind = appear_on_listing.delete(listed_dir)
      if entry
        kind == :dir ? Dir.mkdir(entry) : File.write(entry, 'content')
      end
      original.call(listed_dir)
    end
  end

  after do
    described_class.reset_config!
    FileUtils.remove_entry(dir)
  end

  context 'when the file and its parent directories are missing until their parents are listed' do
    let(:path) { File.join(dir, 'a', 'b', 'file.txt') }

    before do
      appear_on_listing[dir] = [File.join(dir, 'a'), :dir]
      appear_on_listing[File.join(dir, 'a')] = [File.join(dir, 'a', 'b'), :dir]
      appear_on_listing[File.join(dir, 'a', 'b')] = [path, :file]
    end

    it 'lists the deepest existing ancestor and each directory below it, then finds the file' do
      expect(described_class.wait_for(path)).to eq(path)
      expect(listed).to eq([dir, File.join(dir, 'a'), File.join(dir, 'a', 'b')])
      expect(sleeper.sleeps.size).to eq(1)
    end
  end

  context 'when the file exists' do
    let(:path) { File.join(dir, 'file.txt') }

    before { File.write(path, 'content') }

    it 'lists no directories' do
      described_class.wait_for(path)
      expect(listed).to be_empty
    end
  end

  context 'when the file exists but is not yet the expected size' do
    let(:path) { File.join(dir, 'file.txt') }

    before { File.write(path, 'partial') }

    it 'lists no directories' do
      expect { described_class.wait_for(path, size: 100) }.to raise_error(SharedFs::NotReady)
      expect(listed).to be_empty
    end
  end

  context 'when the file is a symlink whose target is missing until its parents are listed' do
    let(:path) { File.join(dir, 'export', 'file.txt') }
    let(:target) { File.join(dir, 'workspace', 'druid', 'file.txt') }

    before do
      FileUtils.mkdir_p([File.dirname(path), File.join(dir, 'workspace')])
      File.symlink(target, path)
      appear_on_listing[File.join(dir, 'workspace')] = [File.dirname(target), :dir]
      appear_on_listing[File.dirname(target)] = [target, :file]
    end

    it 'lists the ancestors of the target, then finds the file' do
      expect(described_class.wait_for(path)).to eq(path)
      expect(listed).to end_with(File.join(dir, 'workspace'), File.dirname(target))
      expect(sleeper.sleeps.size).to eq(1)
    end
  end

  context 'when a directory on the way is a symlink whose target is missing until its parent is listed' do
    let(:path) { File.join(dir, 'export', 'file.txt') }
    let(:target_dir) { File.join(dir, 'workspace', 'druid') }

    before do
      FileUtils.mkdir_p(File.dirname(target_dir))
      File.symlink('workspace/druid', File.join(dir, 'export')) # relative
      appear_on_listing[File.dirname(target_dir)] = [target_dir, :dir]
      appear_on_listing[target_dir] = [File.join(target_dir, 'file.txt'), :file]
    end

    it 'lists the ancestors of the resolved path, then finds the file' do
      expect(described_class.wait_for(path)).to eq(path)
      expect(listed).to eq([dir, File.dirname(target_dir), target_dir])
    end
  end

  context 'when the file is a symlink whose target never appears' do
    let(:path) { File.join(dir, 'export', 'file.txt') }
    let(:target) { File.join(dir, 'workspace', 'druid', 'file.txt') }

    before do
      FileUtils.mkdir_p(File.dirname(path))
      File.symlink(target, path)
    end

    it 'raises NotReady naming the unresolved target' do
      expect { described_class.wait_for(path) }
        .to raise_error(SharedFs::NotReady, /\A#{path}: missing symlink target #{target}, after \d+ attempts/)
    end
  end

  context 'when the file is a symlink to a symlink whose target never appears' do
    let(:path) { File.join(dir, 'export', 'file.txt') }
    let(:target) { File.join(dir, 'workspace', 'file.txt') }

    before do
      FileUtils.mkdir_p([File.dirname(path), File.dirname(target)])
      File.symlink('../middle.txt', path)
      File.symlink(target, File.join(dir, 'middle.txt'))
    end

    it 'raises NotReady naming the last unresolved target' do
      expect { described_class.wait_for(path) }.to raise_error(SharedFs::NotReady, /missing symlink target #{target},/)
    end
  end

  context 'when a symlink is removed while being followed' do
    let(:path) { File.join(dir, 'file.txt') }

    before do
      File.symlink(File.join(dir, 'missing.txt'), path)
      allow(File).to receive(:readlink).and_raise(Errno::ENOENT)
    end

    it 'goes on waiting' do
      expect { described_class.wait_for(path) }.to raise_error(SharedFs::NotReady, /: missing, after/)
    end
  end

  context 'when listing a directory fails' do
    let(:path) { File.join(dir, 'file.txt') }

    before { allow(Dir).to receive(:children).and_raise(Errno::EACCES) }

    it 'goes on waiting' do
      expect { described_class.wait_for(path) }.to raise_error(SharedFs::NotReady, /: missing, after/)
    end
  end
end
