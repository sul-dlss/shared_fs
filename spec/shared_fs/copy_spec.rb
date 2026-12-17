# frozen_string_literal: true

require 'tmpdir'

RSpec.describe SharedFs, '.copy' do
  let(:dir) { Dir.mktmpdir }
  let(:src) { File.join(dir, 'src.bin') }
  let(:dest_dir) { File.join(dir, 'dest').tap { |d| Dir.mkdir(d) } }
  let(:dest) { File.join(dest_dir, 'dest.bin') }
  let(:content) { "\x00\xFFbinary\r\n".b * 1000 }

  before { File.binwrite(src, content) }

  after { FileUtils.remove_entry(dir) }

  it 'copies the source to the destination and returns the destination' do
    expect(described_class.copy(src, dest)).to eq(dest)
    expect(File.binread(dest)).to eq(content)
    expect(Dir.children(dest_dir)).to eq(['dest.bin'])
  end

  it 'writes the whole copy to a sibling temp file before renaming it over the destination' do
    File.write(dest, 'old')
    events = []
    allow(File).to receive(:rename).and_wrap_original do |rename, from, to|
      events << [:rename, File.dirname(from), File.basename(from), File.read(to), File.binread(from)]
      rename.call(from, to)
    end

    described_class.copy(src, dest)

    expect(events).to match([[:rename, dest_dir, SharedFs::TEMP_FILE_PATTERN, 'old', content]])
    expect(File.binread(dest)).to eq(content)
  end

  context 'when the source is missing' do
    before { File.delete(src) }

    it 'raises without creating the destination or leaving a temp file' do
      expect { described_class.copy(src, dest) }.to raise_error(Errno::ENOENT)
      expect(Dir.children(dest_dir)).to be_empty
    end
  end

  context 'when copying fails partway' do
    before do
      File.write(dest, 'old')
      allow(IO).to receive(:copy_stream).and_raise(Errno::EIO)
    end

    it 'removes the temp file and leaves the existing destination unchanged' do
      expect { described_class.copy(src, dest) }.to raise_error(Errno::EIO)
      expect(Dir.children(dest_dir)).to eq(['dest.bin'])
      expect(File.read(dest)).to eq('old')
    end
  end
end
