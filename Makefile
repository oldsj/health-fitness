# `make setup` once per clone, then `make check` before every push.

-include Local.mk

export WRANGLER_SEND_METRICS = false

STEP = tools/run-step.sh
SWIFT_FILES = packages/*/Package.swift packages/*/Sources packages/*/Tests apple/App apple/WatchApp

CHECKS = core store server types lint-ts lint-swift lint-sh core-clock privacy privacy-tests project

.PHONY: help setup hooks check $(CHECKS) check-text check-history

help:
	@echo "make setup          install server packages and the pre-push hook"
	@echo "make check          everything that works without Xcode, in parallel"
	@echo "make check-text     personal-data check of a pull request text: FILE=path, or stdin"
	@echo "make check-history  personal-data check of every commit on this branch"
	@echo "make project        make the Xcode project"
	@echo "One part of check:  make $(CHECKS)"

setup: server/node_modules/.package-lock.json hooks

hooks:
	@tools/privacy/install-hook.sh

check:
	@$(MAKE) --no-print-directory -k -j 8 $(CHECKS)

core:
	@$(STEP) $@ swift test --package-path packages/Core

store:
	@$(STEP) $@ swift test --package-path packages/Store

server: server/node_modules/.package-lock.json
	@$(STEP) $@ npm --prefix server test

types: server/worker-configuration.d.ts
	@$(STEP) $@ npm --prefix server run typecheck

lint-ts: server/node_modules/.package-lock.json
	@$(STEP) $@ server/node_modules/.bin/biome check --error-on-warnings .

lint-swift:
	@$(STEP) $@ swift format lint --strict --recursive $(SWIFT_FILES)

lint-sh:
	@$(STEP) $@ sh -c 'shellcheck tools/*.sh tools/*/*.sh && actionlint'

# Core gets the time as an input, so the same input always gives the same pick.
core-clock:
	@$(STEP) $@ sh -c '! grep -rnE "Date\(\)|\.now\b|Clock\b|\btime\(|gettimeofday|CFAbsoluteTime|timeIntervalSinceNow|TimeZone\.(current|autoupdatingCurrent)|Calendar\.(current|autoupdatingCurrent)|Locale\.(current|autoupdatingCurrent)" packages/Core/Sources'

privacy:
	@$(STEP) $@ node tools/privacy/check.mjs files --words-if-any

privacy-tests:
	@$(STEP) $@ node --test tools/privacy/check.test.mjs

project:
	@$(STEP) $@ xcodegen generate --quiet --spec apple/project.yml

check-text:
	@node tools/privacy/check.mjs text $(if $(FILE),"$(FILE)")

check-history:
	@node tools/privacy/check.mjs commits HEAD

server/node_modules/.package-lock.json: server/package.json server/package-lock.json
	npm --prefix server ci
	@touch $@

server/worker-configuration.d.ts: server/wrangler.jsonc server/node_modules/.package-lock.json
	npm --prefix server run types
