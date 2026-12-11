[![Gem Version](https://badge.fury.io/rb/shared_fs.svg)](https://badge.fury.io/rb/shared_fs)
[![CircleCI](https://dl.circleci.com/status-badge/img/gh/sul-dlss/shared_fs/tree/main.svg?style=svg)](https://dl.circleci.com/status-badge/redirect/gh/sul-dlss/shared_fs/tree/main)
[![codecov](https://codecov.io/gh/sul-dlss/shared_fs/graph/badge.svg?token=A9XORZK345)](https://codecov.io/gh/sul-dlss/shared_fs)

# shared_fs

Utilities for dealing with the foibles of shared file systems.

SDR applications share files over NFS and CephFS. A file written on one server is often not visible, or not complete, when another server reads it soon after. This gem gives SDR applications one consistent, observable way to wait for files to reach an expected state and to publish files atomically. See [sul-dlss/dor-services-app#6384](https://github.com/sul-dlss/dor-services-app/issues/6384) for the survey of current mitigations and the draft ADR.

## Installation

Add to your application's Gemfile:

```ruby
gem 'shared_fs'
```

## Usage

The API is not yet implemented. See the draft ADR in [sul-dlss/dor-services-app#6384](https://github.com/sul-dlss/dor-services-app/issues/6384) for the planned design.

## Development

```shell
bin/setup
bundle exec rake          # rubocop and rspec
bin/console               # interactive prompt
```

## Releasing

1. Update `SharedFs::VERSION` in `lib/shared_fs/version.rb` according to [semantic versioning](https://semver.org).
2. Run `bundle exec rake release`.
3. Add release notes and publish the [GitHub release](https://github.com/sul-dlss/shared_fs/releases).
