#!/bin/sh
# Checks the rules in core/, and that they say the same as the ones in packages/Core.
set -e
cd "$(dirname "$0")/.."

# Swift writes down many invented cases with its answers. Without the old file, or a test that didn't run
# would go unnoticed.
PAIN_CASES=$PWD/core/target/pain-cases.jsonl
export PAIN_CASES
mkdir -p core/target
rm -f "$PAIN_CASES"
swift test --package-path packages/Core --filter writeCasesForRust

# From core, so that rustup uses its pinned toolchain.
cd core
cargo fmt --all --check
cargo clippy --quiet --locked -- -D warnings
cargo test --quiet --locked -- --include-ignored
