[![Gem Version](https://badge.fury.io/rb/shared_fs.svg)](https://badge.fury.io/rb/shared_fs)
[![CircleCI](https://dl.circleci.com/status-badge/img/gh/sul-dlss/shared_fs/tree/main.svg?style=svg)](https://dl.circleci.com/status-badge/redirect/gh/sul-dlss/shared_fs/tree/main)
[![codecov](https://codecov.io/gh/sul-dlss/shared_fs/graph/badge.svg?token=A9XORZK345)](https://codecov.io/gh/sul-dlss/shared_fs)

# shared_fs

Utilities for dealing with the foibles of shared file systems.

SDR applications share files over NFS and CephFS. A file written on one server is often not visible, or not complete, when another server reads it soon after. This gem gives SDR applications one consistent, observable way to wait for files to reach an expected state (or, when latency appears over HTTP, for a response to), and to publish files atomically. See [sul-dlss/dor-services-app#6384](https://github.com/sul-dlss/dor-services-app/issues/6384) for the survey of current mitigations and the draft ADR.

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

`wait_for(path)` returns the path once the file exists (and, if given, meets the [expected state](#waiting-for-an-expected-state)). Until then it polls, opening the file each time (NFS revalidates cached attributes on open), and sleeps between polls with exponential backoff (from 0.5 s, doubling, capped at 15 s) and jitter, for a total of up to 2 minutes, by default (see [Configuration](#configuration)).

While the file is missing, each poll also lists the directories on the way to it: the deepest ancestor that exists, then each directory below it. An NFS client can cache a "not found" (a negative lookup) and keep answering from that cache however often the file is opened, until the directory is listed; in [one case](https://github.com/sul-dlss/dor-services-app/issues/6384#issuecomment-7594922655), for more than 15 hours. So retrying alone isn't enough. When a symlink on the way doesn't resolve (e.g., a bag file linked to the workspace), the directories on the way to its target are listed as well. No directories are listed once the file exists, even if it isn't yet in the expected state. A directory that can't be listed is skipped.

Only a missing file (`ENOENT`) or a stale file handle (`ESTALE`), or a file not yet in the expected state, means "not ready yet". Any other error (e.g., `EACCES`) is raised immediately, without waiting.

### Waiting for an expected state

Callers usually know what a file should look like, so `wait_for` can wait for an expected state, not just existence:

```ruby
SharedFs.wait_for(path, size: file.size)
SharedFs.wait_for(path, md5: digest)
SharedFs.wait_for(path) { |p| JSON.parse(p.read)['version'] >= expected }
```

| Expectation | The file is not ready yet while |
| --- | --- |
| `size:` | its size in bytes differs from `size` |
| `md5:` | its MD5 digest differs from `md5` (hexadecimal, in either case) |
| a block | the block, called with the path as a `Pathname`, returns a falsy value or raises `SharedFs::NotYet` |

Expectations can be combined (e.g., `size:` and `md5:`); the file is ready once it meets all of them. They are checked in the order above, and a later one is checked only once the earlier ones are met, so a block isn't called until the size and digest match.

When you know both, pass `size:` with `md5:`. Each poll with `md5:` reads and hashes the whole file, which is slow for a large file and gets slower as a partly written file grows. With `size:` as well, the digest is computed only once the size matches, so a large file is normally hashed once:

```ruby
SharedFs.wait_for(path, size: file.size, md5: digest)
```

Any error raised by the block other than `SharedFs::NotYet` is raised immediately, without waiting, even one (such as `ENOENT`) that would mean "not ready yet" when opening the file. So that a parse of a partly written file is retried rather than raised, rescue the parse error and raise `SharedFs::NotYet` with its message. A block that raises `SharedFs::NotYet` must still return a truthy value once the file is ready:

```ruby
SharedFs.wait_for(path) do |p|
  Nokogiri::XML(p.read, &:strict)
rescue Nokogiri::XML::SyntaxError => e
  raise SharedFs::NotYet, e.message
end
```

### `SharedFs::NotReady`

If the file isn't ready by the deadline, `wait_for` raises `SharedFs::NotReady`. Its message gives the path, the last observed state, the number of attempts, and the time spent, e.g.:

```
/dor/workspace/bc123df4567/file.txt: missing, after 13 attempts over 120.0 s
/dor/export/bc123df4567/data/metadata/versionMetadata.xml: missing symlink target /dor/workspace/bc/123/df/4567/bc123df4567/metadata/versionMetadata.xml, after 13 attempts over 120.0 s
/dor/workspace/bc123df4567/file.txt: exists, size 1,024 of 5,000,000, after 13 attempts over 120.0 s
/dor/workspace/bc123df4567/file.txt: exists, md5 mismatch, after 13 attempts over 120.0 s
/dor/workspace/bc123df4567/file.txt: exists, block returned false, after 13 attempts over 120.0 s
/dor/workspace/bc123df4567/file.txt: exists, not yet: version 2 of 3, after 13 attempts over 120.0 s
```

The second is for a file that is a symlink, or is reached through one, whose target doesn't resolve: it names the target, since that is what is missing. The last is the message of the `SharedFs::NotYet` the block raised; without a message, the state is `exists, not yet`. If the block raises another error, it is logged (when the call had waited) like any other error.

### Waiting for a directory

```ruby
SharedFs.wait_for_dir(dir, files: expected_filenames)
```

`wait_for_dir(dir, files:)` returns the directory once it exists and contains every expected file. `files` are paths relative to the directory, and may be in subdirectories (e.g., `content/folder1/image1.tif`); without `files`, it waits only for the directory. It uses the same [configuration](#configuration), [logging](#logging), and [metrics hook](#metrics-hook) as `wait_for`, and polls in the same way.

Each poll lists the directory, and each subdirectory that holds an expected file, and an expected file is present once it is listed. Listing a directory makes an NFS client look again for entries it has cached as missing. While the directory, or a subdirectory, is missing, each poll also lists the directories on the way to it, as `wait_for` does for a missing file (including along a symlink that doesn't resolve). A file is not checked beyond being listed: to wait for a file's size or digest, use `wait_for`.

As with `wait_for`, only `ENOENT` and `ESTALE` (or the configured transient errors) mean "not ready yet". Any other error is raised immediately: for example, `ENOTDIR` when `dir` is a file. If the directory isn't ready by the deadline, `SharedFs::NotReady` names the first 10 missing files and counts the rest, e.g.:

```
/dor/staging/bc123df4567: missing, after 13 attempts over 120.0 s
/dor/staging/bc123df4567: exists, missing 2 of 5 files: content/a.tif, content/b.tif, after 13 attempts over 120.0 s
/dor/staging/bc123df4567: exists, missing 12 of 12 files: content/1.tif, ..., content/10.tif, and 2 more, after 13 attempts over 120.0 s
```

### Waiting for a path to be gone

```ruby
SharedFs.wait_until_gone(dir)
```

`wait_until_gone(path)` returns the path once it no longer exists, whether it is a file, a directory, or a symlink (which is checked for itself, not its target). It uses the same configuration, logging, and metrics hook as `wait_for`; a call that had to wait logs `gone`, and its `on_wait` outcome is `:ready`.

Each poll lists the path's parent directory, since an NFS client can answer from cached attributes for a path that has been removed, and the path is gone once it isn't listed or its parent doesn't exist (whether or not `ENOENT` is a configured transient error). `ESTALE` (or another configured transient error) means "not ready yet"; any other error is raised immediately. If the path still exists at the deadline, `SharedFs::NotReady` is raised, e.g.:

```
/dor/workspace/bc123df4567: exists, after 13 attempts over 120.0 s
```

### Logging

Every call that had to wait logs the path (or, for `poll`, the label), attempts, elapsed time, and outcome: at `INFO` when it became ready (or, for `wait_until_gone`, gone), at `WARN` when it raised `NotReady`, and at `ERROR` when another error was raised after waiting. A call that is ready on the first attempt logs nothing. Logs go to standard error by default; set another logger in the configuration (see below).

### Polling when latency appears over HTTP

Sometimes latency appears as a response rather than a file: e.g., Preservation Catalog not yet reporting a version that was just stored. `poll` gives those callers the same policy, `NotReady`, logging, and metrics hook as `wait_for`, without a path:

```ruby
SharedFs.poll(label: "#{druid} v#{version} from preservation", timeout: 30) do
  preservation_client.objects.current_version(druid) >= version
end
```

`poll` returns the block's first truthy result. While the block returns a falsy value or raises `SharedFs::NotYet`, it is called again, with the same backoff as `wait_for`, until the deadline, and then `SharedFs::NotReady` is raised. Any other error the block raises is raised immediately, without waiting, including the errors (such as `ENOENT`) that `wait_for` retries; to retry an error (e.g., a "not found" response for something not there yet), rescue it and raise `SharedFs::NotYet` with its message:

```ruby
SharedFs.poll(label: "#{druid} #{filepath} from preservation") do
  preservation_client.objects.content(druid:, filepath:, version:)
rescue Preservation::Client::NotFoundError => e
  raise SharedFs::NotYet, e.message
end
```

`label` identifies the poll in log messages, `NotReady` messages, and the [metrics hook](#metrics-hook), where `wait_for` uses the path; it defaults to `poll`. `timeout` is the total seconds to wait; it defaults to the configured `deadline`, and giving both `timeout` and `deadline` raises `ArgumentError`. Like `wait_for`, `poll` takes any other setting as a [per-call override](#per-call-overrides).

`NotReady` messages and log messages give the label, the last result or `NotYet` message, the number of attempts, and the time spent, e.g.:

```
bc123df4567 v3 from preservation: block returned false, after 7 attempts over 30.0 s
bc123df4567 content/file.txt from preservation: not yet: Object not found, after 13 attempts over 120.0 s
```

### Writing a file atomically

```ruby
SharedFs.write(path) { |io| io.write(xml) }
SharedFs.copy(src, dest)
```

`write(path)` yields a file opened for binary writing and returns the path once the file is written. Readers, on this host or another, see either the old file (or none) or the complete new one, never a partial one:

1. The block writes to a temp file in the same directory as `path`.
2. Once the block completes, the temp file is flushed and fsynced, then renamed over `path`.
3. The parent directory is fsynced, so that the rename itself is durable.

If the block, or any step before the rename, raises, the temp file is removed, `path` is left as it was (or still doesn't exist), and the error is raised. If fsyncing the directory raises, the file has already been written; a file system that doesn't support fsyncing a directory (`EINVAL`, `ENOTSUP`, or `EBADF`) is not an error.

A new file gets the mode `File.write` would give it; a file that is replaced keeps its mode. Because the temp file is renamed over `path`, a symbolic link at `path` is replaced by the new file rather than written through, and a hard link to the old file keeps the old content.

`copy(src, dest)` copies `src` to `dest` in the same way and returns `dest`. `dest` is the path of the file to write, not a directory to copy into, and gets its mode as `write` would, not `src`'s.

#### Temp files

A temp file is named `.<basename>.shared_fs-<12 hex digits>.tmp` in the destination's directory (with the basename cut to its first 200 bytes), e.g. `.file.xml.shared_fs-3f9a0c1b2d4e.tmp` while writing `file.xml`. It is hidden from most listings by its leading dot, and [`entries`](#listing-a-directory) skips it. To skip temp files in another listing, match their basenames with `SharedFs::TEMP_FILE_PATTERN`:

```ruby
Dir.children(dir).grep_v(SharedFs::TEMP_FILE_PATTERN)
```

A temp file is left behind only if the process dies while writing it.

### Creating a directory

```ruby
SharedFs.mkdir_p(dir)
```

`mkdir_p(dir)` creates `dir` and any missing parents, and returns `dir`. Another process, on this host or another, may create the same directory at the same time, so a directory that already exists (`EEXIST`) is success. Unlike `FileUtils.mkdir_p`, it doesn't then need to see the directory: an NFS client can cache that a path doesn't exist after another host has created it, so a path that answers `EEXIST` but can't be seen is taken to be the directory.

`EEXIST` is raised only when something other than a directory is seen at `dir` (e.g., a file, or a symbolic link that doesn't resolve). Other errors (e.g., `ENOTDIR` when a parent is a file, or `EACCES`) are raised as usual.

### Listing a directory

```ruby
SharedFs.entries(dir)
```

`entries(dir)` returns the names of the entries in `dir`, like `Dir.children` (without `.` and `..`, in no particular order), but skips files that aren't really there:

- NFS silly-renamed files: when a file that is open on an NFS client is deleted, the client renames it to `.nfs` followed by hex digits (a "silly rename", e.g. `.nfs000000000123456700000001`) and removes it once the file is closed.
- [temp files](#temp-files) that `write` or `copy` is writing, or left behind when its process died.

## Configuration

One policy governs all SharedFs calls that wait (`wait_for`, `wait_for_dir`, `wait_until_gone`, and `poll`). Set it once, e.g., in a Rails initializer:

```ruby
SharedFs.configure do |config|
  config.deadline = 60
  config.logger = Rails.logger
end
```

| Setting | Default | Meaning |
| --- | --- | --- |
| `deadline` | `120` | Total seconds to wait before raising `SharedFs::NotReady` |
| `base_delay` | `0.5` | Seconds of backoff after the first attempt; it doubles after each attempt |
| `max_delay` | `15` | Cap on the backoff, in seconds |
| `jitter` | `0.5` | Fraction of each backoff that is randomized, from `0` (none) to `1` (all); `0.5` sleeps between half and all of the backoff; other values raise `ArgumentError` |
| `transient_errors` | `[Errno::ENOENT, Errno::ESTALE]` | Errors opening the file that mean "not ready yet" and are retried by `wait_for`; any other error is raised immediately. `poll` retries no errors but `SharedFs::NotYet` |
| `logger` | a `Logger` to standard error | Where waits are logged |
| `sleeper` | `Kernel.sleep` | Called with the seconds to sleep between attempts |
| `clock` | a monotonic clock | Called with no arguments, returning the current time in seconds |
| `on_wait` | none | Called for every call that had to wait (see below) |

To retry another error, add it to the transient errors:

```ruby
SharedFs.configure { |config| config.transient_errors += [Errno::EIO] }
```

`SharedFs.reset_config!` restores the defaults.

### Per-call overrides

Every call that waits takes any setting as a keyword, which applies to that call only:

```ruby
SharedFs.wait_for(path, deadline: 300, max_delay: 30)
```

An unknown setting raises `ArgumentError`. `transient_errors` has no effect on `poll`, which retries no errors but `SharedFs::NotYet`.

### Metrics hook

`on_wait` is called with a `SharedFs::Wait` for every call that had to wait, and not for calls that were ready on the first attempt. It has the `label` (the path, for `wait_for`; the label, for `poll`), the `path` (`nil` for `poll`), the number of `attempts`, the `elapsed` seconds, the `outcome` (`:ready`, `:not_ready` when `NotReady` was raised, or `:error` when another error was raised), and the `error` raised (`nil` when ready):

```ruby
SharedFs.configure do |config|
  config.on_wait = lambda do |wait|
    StatsD.measure('shared_fs.wait', wait.elapsed, tags: ["outcome:#{wait.outcome}"])
    Honeybadger.notify(wait.error, context: wait.to_h) if wait.outcome == :not_ready
  end
end
```

If the hook raises a `StandardError`, the error is logged and the call carries on as if the hook had succeeded.

### Tests

So that specs don't actually sleep, use `SharedFs::FakeSleeper`. It records each sleep instead of sleeping and advances its own clock, so deadlines pass instantly:

```ruby
let(:sleeper) { SharedFs::FakeSleeper.new }

before do
  SharedFs.configure do |config|
    config.sleeper = sleeper
    config.clock = sleeper.clock
  end
end

after { SharedFs.reset_config! }

it 'gives up' do
  expect { SharedFs.wait_for(path) }.to raise_error(SharedFs::NotReady)
  expect(sleeper.sleeps.sum).to be_within(0.001).of(120)
end
```

Set `clock` along with `sleeper`: with only the sleeper replaced, a file that never appears would be polled without pause until 2 minutes of real time had passed. To change things partway through a wait (e.g., to create the file), pass a block, which is called with the number of sleeps so far after each sleep:

```ruby
sleeper = SharedFs::FakeSleeper.new { |count| File.write(path, 'content') if count == 2 }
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
