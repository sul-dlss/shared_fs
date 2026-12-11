# AGENTS.md

`shared_fs` is a Ruby gem for reading and writing files on shared file systems (NFS, CephFS) despite latency. The design is in the draft ADR on [sul-dlss/dor-services-app#6384](https://github.com/sul-dlss/dor-services-app/issues/6384).

## Commands

- `bundle exec rake`: run RuboCop and RSpec (both must pass)
- `bundle exec rspec`: run tests
- `bundle exec rubocop`: lint

## Constraints

- No Rails, ActiveSupport, or lyber-core dependency: the gem must be usable from Rails apps, robot suites, and plain Ruby.
- Runtime dependencies go in the gemspec; development dependencies go in the Gemfile.
