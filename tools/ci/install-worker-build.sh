#!/bin/sh
# Puts a pinned worker-build, which makes the Worker out of the Rust crate, on a Linux x64 GitHub runner,
# or on an Apple silicon Mac for a release (server/live). It takes minutes to compile, so CI keeps it
# between runs. To update it, change the versions, the SHA-256 of each, and the cache key in
# .github/workflows/ci.yml.
set -eu

downloads=${RUNNER_TEMP:-$(mktemp -d)}
case $(uname -s) in
  Darwin) cache=$HOME/Library/Caches ;;
  *) cache=$HOME/.cache ;;
esac

# worker-build doesn't check the three tools that it downloads. Put them where it looks for them.
tool() {
  name=$1 url=$2 sum=$3
  folder=$cache/worker-build/$name
  curl --fail --silent --show-error --location --retry 3 --output "$downloads/$name.tar.gz" "$url"
  echo "$sum  $downloads/$name.tar.gz" | shasum -a 256 --check --quiet
  mkdir -p "$folder"
  tar -xzf "$downloads/$name.tar.gz" --strip-components=1 -C "$folder"
}

case $(uname -sm) in
  "Linux x86_64")
    tool wasm-bindgen-x86_64-unknown-linux-musl-0.2.130 \
      https://github.com/wasm-bindgen/wasm-bindgen/releases/download/0.2.130/wasm-bindgen-0.2.130-x86_64-unknown-linux-musl.tar.gz \
      9687f3bb551b9f66f37ed32a40d7913a00f7962db653054e56857bc306c3227f
    tool wasm-opt-x86_64-linux-133 \
      https://github.com/WebAssembly/binaryen/releases/download/version_133/binaryen-version_133-x86_64-linux.tar.gz \
      2dc9c7813f5375db93d96ead4b78222fcc3e2677bbb832297af4797782a37489
    tool esbuild-linux-x64-0.28.2 \
      https://registry.npmjs.org/@esbuild/linux-x64/-/linux-x64-0.28.2.tgz \
      9573bb2233aab0f9ea7647d5cca9726113cc1768de61d66b17267f4db84488f6
    ;;
  "Darwin arm64")
    tool wasm-bindgen-aarch64-apple-darwin-0.2.130 \
      https://github.com/wasm-bindgen/wasm-bindgen/releases/download/0.2.130/wasm-bindgen-0.2.130-aarch64-apple-darwin.tar.gz \
      b90ddb9357f584b1af897d58ad77e4cce2b48fc17e2a967bc249a87f72809444
    tool wasm-opt-arm64-macos-133 \
      https://github.com/WebAssembly/binaryen/releases/download/version_133/binaryen-version_133-arm64-macos.tar.gz \
      ad66da82ac13f163e424b1643f16c6dfcccc98b5966296b43e52d3cab04f84a8
    tool esbuild-darwin-arm64-0.28.2 \
      https://registry.npmjs.org/@esbuild/darwin-arm64/-/darwin-arm64-0.28.2.tgz \
      1980cde09749094452b20d36ff267585ccb3f72749c7bc97291cd9996ccf5a2a
    ;;
  *)
    echo "There are no checked tools for this machine: $(uname -sm)" >&2
    exit 1
    ;;
esac

# Its crates are checked against its own lock file. GitHub's image has the OpenSSL headers it needs.
cargo install worker-build --version 0.9.0 --locked
