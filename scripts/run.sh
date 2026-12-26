#!/bin/bash
set -euo pipefail
exec "$(dirname "$0")/../script/build_and_run.sh" "$@"
