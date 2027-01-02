# `make setup` once per clone. AGENTS.md says what to run when.

-include Local.mk

export WRANGLER_SEND_METRICS = false

STEP = tools/run-step.sh
SWIFT_FILES = packages/*/Package.swift packages/*/Sources packages/*/Tests apple/App apple/WatchApp apple/Shared \
	apple/AppLogic/Package.swift apple/AppLogic/Sources apple/AppLogic/Tests \
	apple/Demo apple/Design/Package.swift apple/Design/Sources apple/Design/Tests \
	apple/RunPlan/Package.swift apple/RunPlan/Sources apple/RunPlan/Tests \
	apple/RunRecorder/Package.swift apple/RunRecorder/Sources apple/RunRecorder/Tests \
	apple/BarVideo/Package.swift apple/BarVideo/Sources apple/BarVideo/Tests \
	apple/RustRules/Package.swift apple/RustRules/Sources apple/RustRules/Tests \
	apple/Probe/Logic/Package.swift apple/Probe/Logic/Sources apple/Probe/Logic/Tests \
	apple/Probe/Shared apple/Probe/Phone apple/Probe/Watch tools/apple/stubs

CHECKS = core core-rust store design app-logic run-plan run-recorder probe-logic bar-video rust-rules apps bar server lint-rust types lint-ts lint-swift lint-sh core-clock privacy privacy-tests project
MAC_CHECKS = store design app-logic run-plan run-recorder probe-logic bar-video rust-rules apps project

# The Mac is shared, so one part at a time.
JOBS ?= 1

# Optimized, which makes the random tests up to 10 times as fast. Always with the same flag, or everything builds again.
SWIFT_TEST = swift test -Xswiftc -O

# Only these need Xcode. The Mac may still point at the command line tools, so name it here.
XCODE_PARTS = bar-video rust-rules build-apps probe-build probe-phone probe-watch testflight testflight-archive testflight-send device-build device-install
DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer
$(XCODE_PARTS): export DEVELOPER_DIR := $(DEVELOPER_DIR)

.PHONY: help setup hooks check check-mac $(CHECKS) $(XCODE_PARTS) prove check-text check-history

help:
	@echo "make setup          install server packages and the pre-push hook"
	@echo "make check          everything that works without Xcode, one part at a time (JOBS=4 for more)"
	@echo "make check-mac      only what CI skips while the repo is private: $(MAC_CHECKS)"
	@echo "make prove          prove the last gate in core/crates/gate (installs the prover the first time)"
	@echo "make check-text     personal-data check of a pull request text: FILE=path, or stdin"
	@echo "make check-history  personal-data check of every commit on this branch"
	@echo "make bar            measure drawn power cleans (needs ffmpeg and ffprobe)"
	@echo "make project        make the Xcode project"
	@echo "make build-apps     needs Xcode: build every app, unsigned, for the simulator"
	@echo "make probe-build    needs Xcode: build the test app, signed with your team"
	@echo "make probe-phone    install the built test app on the phone in Local.mk"
	@echo "make probe-watch    install the built test app on the watch in Local.mk"
	@echo "make testflight     needs Xcode: upload APP=probe or APP=app, with its watch app, from main"
	@echo "make testflight-archive  the same build and checks, and nothing is sent"
	@echo "make testflight-send     upload the archive that is already built"
	@echo "make device-build   needs Xcode: build the real app for a phone and watch of your own, no upload"
	@echo "                    COPY=test on either: the test copy beside it, with invented data and nothing in Health"
	@echo "make device-install      put it on the iPhone that is plugged in, then on the watch"
	@echo "One part of check:  make $(CHECKS)"

setup: server/node_modules/.package-lock.json hooks

hooks:
	@tools/privacy/install-hook.sh

check:
	@$(MAKE) --no-print-directory -k -j $(JOBS) $(CHECKS)

check-mac:
	@$(MAKE) --no-print-directory -k -j $(JOBS) $(MAC_CHECKS)

core:
	@$(STEP) $@ $(SWIFT_TEST) --package-path packages/Core

# The rules in Rust, and that they say the same as the ones in Swift. Needs Rust, from rustup.
core-rust:
	@$(STEP) $@ tools/core-rust.sh

# That the last gate keeps its promises, for every input. Installs the prover the first time (150 MB, and 600 MB for
# its Rust if it isn't there yet), so it isn't part of `make check`.
prove:
	@$(STEP) $@ core/prover/prove

store:
	@$(STEP) $@ $(SWIFT_TEST) --package-path packages/Store

# How the week looks, for both apps.
design:
	@$(STEP) $@ swift build --package-path apple/Design

# What the apps do that isn't a screen: reading Health, setup, sore spots.
app-logic:
	@$(STEP) $@ $(SWIFT_TEST) --package-path apple/AppLogic

# The code that turns our run into a WorkoutKit plan.
run-plan:
	@$(STEP) $@ $(SWIFT_TEST) --package-path apple/RunPlan

# Where a run is in its plan, and its log. The part that needs a watch is built by `make build-apps`.
run-recorder:
	@$(STEP) $@ $(SWIFT_TEST) --package-path apple/RunRecorder

probe-logic:
	@$(STEP) $@ $(SWIFT_TEST) --package-path apple/Probe/Logic

# A drawn video through AVFoundation and the Rust core. Needs Xcode, and Rust from rustup.
bar-video:
	@$(STEP) $@ sh -c 'tools/apple/rust-core.sh && $(SWIFT_TEST) --package-path apple/BarVideo'

# Invented people through the check of a week in the Rust core, and then through the Swift rules. Needs the same.
rust-rules:
	@$(STEP) $@ sh -c 'tools/apple/rust-core.sh && $(SWIFT_TEST) --package-path apple/RustRules'

# Type-checks the test app with the macOS SDK. Not a build: see the script.
apps:
	@$(STEP) $@ tools/apple/typecheck.sh

# Run from server so rustup uses its pinned toolchain. No Worker build.
bar:
	@cd server && ../$(STEP) $@ cargo test --release --locked --manifest-path ../tools/bar/Cargo.toml -- --test-threads=1

# Builds the Worker first. That needs Rust, from rustup, and worker-build: see README.md.
server: server/node_modules/.package-lock.json
	@$(STEP) $@ npm --prefix server test

lint-rust:
	@$(STEP) $@ npm --prefix server run lint

# Of the server's tests, which are in TypeScript.
types: server/node_modules/.package-lock.json
	@$(STEP) $@ npm --prefix server run typecheck

lint-ts: server/node_modules/.package-lock.json
	@$(STEP) $@ server/node_modules/.bin/biome check --error-on-warnings .

lint-swift:
	@$(STEP) $@ swift format lint --strict --recursive $(SWIFT_FILES)

lint-sh:
	@$(STEP) $@ sh -c 'shellcheck tools/*.sh tools/*/*.sh && actionlint'

# Core gets the time as an input, so the same input always gives the same pick.
core-clock:
	@$(STEP) $@ sh -c '! grep -rnE "Date\(\)|\.now\b|Clock\b|\btime\(|gettimeofday|CFAbsoluteTime|timeIntervalSinceNow|\.(current|autoupdatingCurrent)\b" packages/Core/Sources'

privacy:
	@$(STEP) $@ node tools/privacy/check.mjs files --words-if-any

privacy-tests:
	@$(STEP) $@ node --test tools/privacy/check.test.mjs

project:
	@$(STEP) $@ xcodegen generate --quiet --spec apple/project.yml

build-apps: project
	@for scheme in App Probe; do \
		xcodebuild build -quiet -project apple/App.xcodeproj -scheme $$scheme -configuration Debug \
			-destination 'generic/platform=iOS Simulator' -derivedDataPath apple/DerivedData \
			ARCHS=arm64 CODE_SIGNING_ALLOWED=NO || exit 1; \
		echo "ok    built $$scheme"; \
	done

probe-build: project
	@tools/apple/probe.sh build

probe-phone:
	@PHONE_ID="$(PHONE_ID)" tools/apple/probe.sh phone

probe-watch:
	@WATCH_ID="$(WATCH_ID)" tools/apple/probe.sh watch

testflight: project
	@tools/apple/testflight.sh upload "$(APP)"

testflight-archive: project
	@tools/apple/testflight.sh archive "$(APP)"

testflight-send:
	@tools/apple/testflight.sh send "$(APP)"

device-build: project
	@tools/apple/device.sh build

device-install:
	@tools/apple/device.sh install

check-text:
	@node tools/privacy/check.mjs text $(if $(FILE),"$(FILE)")

check-history:
	@node tools/privacy/check.mjs commits HEAD

server/node_modules/.package-lock.json: server/package.json server/package-lock.json
	npm --prefix server ci
	@touch $@
