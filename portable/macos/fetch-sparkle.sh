#!/bin/bash
# Fetch the pinned release once, in a step without credentials.
set -euo pipefail
dest=${1:?provide a new working directory}
mkdir "$dest"
cd "$dest"
curl -fsSL --retry 3 --max-time 150 -o framework.tar.xz https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-2.11.1.tar.xz
echo 'd1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98  framework.tar.xz' | shasum -a 256 -c -
tar -xf framework.tar.xz
test -d Sparkle.framework
test -x bin/sign_update
