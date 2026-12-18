# frozen_string_literal: true

require 'tmpdir'

RSpec.describe SharedFs, '.mkdir_p' do
  # Created before any example stubs Dir.mkdir, which Dir.mktmpdir calls.
  let!(:root) { Dir.mktmpdir }
  let(:dir) { File.join(root, 'a', 'b', 'c') }

  after { FileUtils.remove_entry(root) }

  it 'creates the directory and any missing parents, and returns the directory' do
    expect(described_class.mkdir_p(dir)).to eq(dir)
    expect(File.directory?(dir)).to be true
  end

  context 'when the directory already exists' do
    before { FileUtils.mkdir_p(dir) }

    it 'succeeds' do
      expect(described_class.mkdir_p(dir)).to eq(dir)
    end
  end

  context 'when another process creates the directory first' do
    before do
      allow(Dir).to receive(:mkdir).and_wrap_original do |mkdir, path, *args|
        mkdir.call(path, *args) # the other process
        raise Errno::EEXIST, path
      end
    end

    it 'treats EEXIST as success' do
      expect(described_class.mkdir_p(dir)).to eq(dir)
      expect(File.directory?(dir)).to be true
    end
  end

  context 'when a file that is not a directory is at the path' do
    before do
      FileUtils.mkdir_p(File.dirname(dir))
      File.write(dir, 'not a directory')
    end

    it 'raises EEXIST' do
      expect { described_class.mkdir_p(dir) }.to raise_error(Errno::EEXIST)
    end
  end

  context 'when a file that is not a directory is at a parent' do
    before { File.write(File.join(root, 'a'), 'not a directory') }

    it 'raises ENOTDIR' do
      expect { described_class.mkdir_p(dir) }.to raise_error(Errno::ENOTDIR)
    end
  end

  context 'when a symbolic link that does not resolve is at the path' do
    before do
      FileUtils.mkdir_p(File.dirname(dir))
      File.symlink(File.join(root, 'missing'), dir)
    end

    it 'raises EEXIST' do
      expect { described_class.mkdir_p(dir) }.to raise_error(Errno::EEXIST)
    end
  end

  context 'when the directory exists but this host has cached that it does not (a negative lookup)' do
    before do
      FileUtils.mkdir_p(File.dirname(dir))
      allow(Dir).to receive(:mkdir).and_call_original
      allow(Dir).to receive(:mkdir).with(dir).and_raise(Errno::EEXIST, dir)
    end

    it 'treats EEXIST as success' do
      expect(described_class.mkdir_p(dir)).to eq(dir)
    end
  end
end
