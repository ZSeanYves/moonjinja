#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
trap 'rm -f moon.mod.json' EXIT
cp tools/moondoc.mod.json moon.mod.json
moon doc "$@"
