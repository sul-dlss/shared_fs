# frozen_string_literal: true

require 'tmpdir'

# Directory listings are observed through Dir.children. A cached negative lookup is simulated by
# creating an entry only once its parent directory is listed, as an NFS client sees it only then.
RSpec.describe SharedFs, '.wait_for_dir refreshing directories' do
  let(:root) { File.realpath(Dir.mktmpdir) }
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
      entry, kind = File.directory?(listed_dir) && appear_on_listing.delete(listed_dir)
      if entry
        kind == :dir ? Dir.mkdir(entry) : File.write(entry, 'content')
      end
      original.call(listed_dir)
    end
  end

  after do
    described_class.reset_config!
    FileUtils.remove_entry(root)
  end

  context 'when the directory and its parent are missing until their parents are listed' do
    let(:dir) { File.join(root, 'a', 'staged') }

    before do
      appear_on_listing[root] = [File.join(root, 'a'), :dir]
      appear_on_listing[File.join(root, 'a')] = [dir, :dir]
    end

    it 'lists the deepest existing ancestor and each directory below it, then finds the directory' do
      expect(described_class.wait_for_dir(dir)).to eq(dir)
      expect(listed).to eq([dir, root, File.join(root, 'a'), dir, dir])
      expect(sleeper.sleeps.size).to eq(1)
    end
  end

  context 'when a subdirectory holding an expected file is missing until its parent is listed' do
    let(:dir) { File.join(root, 'staged') }
    let(:sub) { File.join(dir, 'folder', 'sub') }

    before do
      FileUtils.mkdir_p(File.join(dir, 'folder'))
      appear_on_listing[File.join(dir, 'folder')] = [sub, :dir]
      appear_on_listing[sub] = [File.join(sub, 'c.txt'), :file]
    end

    it 'lists the ancestors of the subdirectory, then finds the file' do
      expect(described_class.wait_for_dir(dir, files: ['folder/sub/c.txt'])).to eq(dir)
      expect(listed).to include(File.join(dir, 'folder'), sub)
    end
  end

  context 'when the directory is a symlink whose target never appears' do
    let(:dir) { File.join(root, 'export') }
    let(:target) { File.join(root, 'workspace', 'druid') }

    before { File.symlink(target, dir) }

    it 'raises NotReady naming the unresolved target' do
      expect { described_class.wait_for_dir(dir) }
        .to raise_error(SharedFs::NotReady, /\A#{dir}: missing symlink target #{target}, after/)
    end
  end
end
