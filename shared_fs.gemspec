# frozen_string_literal: true

require_relative 'lib/shared_fs/version'

Gem::Specification.new do |spec|
  spec.name = 'shared_fs'
  spec.version = SharedFs::VERSION
  spec.authors = ['Stanford University Libraries']
  spec.email = ['sul-devops-team@lists.stanford.edu']
  spec.summary = 'Utilities for reading and writing files on shared file systems despite latency.'
  spec.description = 'Waits for files on shared file systems (NFS, CephFS) to reach an expected state, ' \
                     'and publishes files atomically so that readers on other hosts never see partial writes.'
  spec.homepage = 'https://github.com/sul-dlss/shared_fs'
  spec.license = 'Apache-2.0'
  spec.required_ruby_version = '>= 3.4'

  spec.metadata['homepage_uri'] = spec.homepage
  spec.metadata['source_code_uri'] = 'https://github.com/sul-dlss/shared_fs'
  spec.metadata['changelog_uri'] = 'https://github.com/sul-dlss/shared_fs/releases'
  spec.metadata['rubygems_mfa_required'] = 'true'

  spec.files = Dir.chdir(__dir__) do
    `git ls-files -z`.split("\x0").reject do |f|
      (f == __FILE__) || f.match(%r{\A(?:(?:bin|test|spec|features)/|\.(?:git|circleci)|appveyor)})
    end
  end
  spec.bindir = 'exe'
  spec.executables = spec.files.grep(%r{\Aexe/}) { |f| File.basename(f) }
  spec.require_paths = ['lib']

  spec.add_dependency 'logger'
  spec.add_dependency 'zeitwerk', '~> 2.6'
end
