#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
export GOPATH="$root/.tools/gopath"
export GOCACHE="$root/.tools/gocache"
export GODEBUG="http2client=0"
if [[ -x "$root/.tools/go/bin/go" ]]; then
    exec "$root/.tools/go/bin/go" "$@"
fi
exec go "$@"
