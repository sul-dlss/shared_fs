# frozen_string_literal: true

require 'tmpdir'

RSpec.describe SharedFs, '.entries' do
  let(:dir) { Dir.mktmpdir }

  before do
    File.write(File.join(dir, 'file.xml'), 'xml')
    File.write(File.join(dir, '.hidden'), 'hidden')
    Dir.mkdir(File.join(dir, 'subdir'))
  end

  after { FileUtils.remove_entry(dir) }

  it 'returns the names of the files and directories in the directory, without . and ..' do
    expect(described_class.entries(dir)).to contain_exactly('file.xml', '.hidden', 'subdir')
  end

  context 'when the directory holds an NFS silly-renamed file (an open file deleted on an NFS client)' do
    before { File.write(File.join(dir, '.nfs000000000123456700000001'), 'deleted') }

    it 'skips it' do
      expect(described_class.entries(dir)).to contain_exactly('file.xml', '.hidden', 'subdir')
    end
  end

  context 'when the directory holds a file whose name only starts with .nfs' do
    before { File.write(File.join(dir, '.nfsrc'), 'config') }

    it 'lists it' do
      expect(described_class.entries(dir)).to contain_exactly('file.xml', '.hidden', 'subdir', '.nfsrc')
    end
  end

  context 'when SharedFs.write is writing a file in the directory' do
    it 'skips the temp file' do
      listed = nil
      described_class.write(File.join(dir, 'new.xml')) do |io|
        io.write('partial')
        expect(Dir.children(dir).grep(SharedFs::TEMP_FILE_PATTERN).size).to eq(1)
        listed = described_class.entries(dir)
      end

      expect(listed).to contain_exactly('file.xml', '.hidden', 'subdir')
    end
  end
end
