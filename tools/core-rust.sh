#!/bin/sh
# Checks the rules in core/, and that they say the same as the ones in packages/Core.
set -e
cd "$(dirname "$0")/.."

# Swift writes down many invented cases with its answers. Without the old files, or a test that didn't run
# would go unnoticed.
RUST_CASES=$PWD/core/target/cases
export RUST_CASES
rm -rf "$RUST_CASES"
mkdir -p "$RUST_CASES"
# The same flag as in the Makefile, or everything builds again.
swift test -Xswiftc -O --package-path packages/Core --filter CasesForRust

# From core, so that rustup uses its pinned toolchain.
cd core
cargo fmt --all --check
cargo clippy --quiet --locked -- -D warnings
cargo test --quiet --locked -- --include-ignored
