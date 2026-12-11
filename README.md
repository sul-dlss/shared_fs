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

The API is being built incrementally; see the draft ADR in [sul-dlss/dor-services-app#6384](https://github.com/sul-dlss/dor-services-app/issues/6384) for the planned design.

### Waiting for a file to exist

```ruby
path = SharedFs.wait_for(path)
```

`wait_for(path)` returns the path once the file exists. Until then it polls, opening the file each time (NFS revalidates cached attributes on open), and sleeps between polls with exponential backoff (from 0.5 s, doubling, capped at 15 s) and jitter, for a total of up to 2 minutes.

Only a missing file (`ENOENT`) or a stale file handle (`ESTALE`) means "not ready yet". Any other error (e.g., `EACCES`) is raised immediately, without waiting.

### `SharedFs::NotReady`

If the file isn't ready by the deadline, `wait_for` raises `SharedFs::NotReady`. Its message gives the path, the last observed state, the number of attempts, and the time spent, e.g.:

```
/dor/workspace/bc123df4567/file.txt: missing, after 13 attempts over 120.0 s
```

Jobs and robots can treat `SharedFs::NotReady` as retriable, so that longer waits happen through job or workflow retries rather than in process.

### Logging

Every call that had to wait logs the path, attempts, elapsed time, and outcome: at `INFO` when the file became ready, at `WARN` when it raised `NotReady`. A call that finds the file on the first attempt logs nothing. Logs go to standard error by default; set another logger with:

```ruby
SharedFs.logger = Rails.logger
```

### Tests

So that specs don't actually sleep, replace the sleeper, which is called with the number of seconds to sleep:

```ruby
SharedFs.sleeper = ->(_seconds) {}
```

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
