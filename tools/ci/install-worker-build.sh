#!/bin/sh
# Puts a pinned worker-build, which makes the Worker out of the Rust crate, on a Linux x64 GitHub
# runner. It takes minutes to compile, so CI keeps it between runs. To update it, change the versions,
# the SHA-256 of each, and the cache key in .github/workflows/ci.yml.
set -eu

# worker-build doesn't check the three tools that it downloads. Put them where it looks for them.
tool() {
  name=$1 url=$2 sum=$3
  folder=$HOME/.cache/worker-build/$name
  curl --fail --silent --show-error --location --retry 3 --output "$RUNNER_TEMP/$name.tar.gz" "$url"
  echo "$sum  $RUNNER_TEMP/$name.tar.gz" | sha256sum --check --quiet
  mkdir -p "$folder"
  tar -xzf "$RUNNER_TEMP/$name.tar.gz" --strip-components=1 -C "$folder"
}

tool wasm-bindgen-x86_64-unknown-linux-musl-0.2.130 \
  https://github.com/wasm-bindgen/wasm-bindgen/releases/download/0.2.130/wasm-bindgen-0.2.130-x86_64-unknown-linux-musl.tar.gz \
  9687f3bb551b9f66f37ed32a40d7913a00f7962db653054e56857bc306c3227f
tool wasm-opt-x86_64-linux-133 \
  https://github.com/WebAssembly/binaryen/releases/download/version_133/binaryen-version_133-x86_64-linux.tar.gz \
  2dc9c7813f5375db93d96ead4b78222fcc3e2677bbb832297af4797782a37489
tool esbuild-linux-x64-0.28.2 \
  https://registry.npmjs.org/@esbuild/linux-x64/-/linux-x64-0.28.2.tgz \
  9573bb2233aab0f9ea7647d5cca9726113cc1768de61d66b17267f4db84488f6

# Its crates are checked against its own lock file. The runner's image has the OpenSSL headers it needs.
cargo install worker-build --version 0.9.0 --locked
