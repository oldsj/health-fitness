#!/bin/sh
# Puts pinned gitleaks and actionlint builds on the PATH of a Linux x64 GitHub runner.
# To update one, change the version and copy the SHA-256 from its release page.
set -eu

bin=$RUNNER_TEMP/bin
mkdir -p "$bin"
cd "$RUNNER_TEMP"

install_tool() {
  name=$1 url=$2 sum=$3
  curl --fail --silent --show-error --location --retry 3 --output "$name.tar.gz" "$url"
  echo "$sum  $name.tar.gz" | sha256sum --check --quiet
  tar -xzf "$name.tar.gz" -C "$bin" "$name"
}

install_tool gitleaks \
  https://github.com/gitleaks/gitleaks/releases/download/v8.30.1/gitleaks_8.30.1_linux_x64.tar.gz \
  551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb
install_tool actionlint \
  https://github.com/rhysd/actionlint/releases/download/v1.7.12/actionlint_1.7.12_linux_amd64.tar.gz \
  8aca8db96f1b94770f1b0d72b6dddcb1ebb8123cb3712530b08cc387b349a3d8

echo "$bin" >>"$GITHUB_PATH"
