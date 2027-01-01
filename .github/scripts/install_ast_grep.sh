#!/usr/bin/env bash
set -eu
dir="$RUNNER_TEMP/ast-grep"
mkdir -p "$dir"
cd "$dir"
curl -fsSL --retry 3 -o release.zip https://github.com/ast-grep/ast-grep/releases/download/0.42.1/app-x86_64-unknown-linux-gnu.zip
echo '5de8b87cba67fc8dc3e239d54b6484802ad745a7ae3de76be4fe89661dc52657  release.zip' | sha256sum -c -
unzip -qo release.zip ast-grep
echo "$dir" >> "$GITHUB_PATH"
