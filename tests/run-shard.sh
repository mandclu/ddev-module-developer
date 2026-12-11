#!/usr/bin/env bash
# Run one CI shard of the Bats suite (.github/workflows/tests.yml).
#
#   variants  tests/checks-variants.bats, the longest file, on its own
#   rest      every other file, BATS_SHARD_JOBS (default 3) files at a time
#
# Tests within a file always run in order: they share the file's project.
# Further arguments go to bats (e.g. --filter-tags !release).
#
# Usage: tests/run-shard.sh <variants|rest> [bats arguments]
set -eu -o pipefail

cd "$(dirname "$0")/.."
shard="${1:?usage: tests/run-shard.sh <variants|rest> [bats arguments]}"
shift
# The bats on PATH (CI's), else the submodule's.
BATS="$(command -v bats || echo tests/bats/bin/bats)"

case "${shard}" in
  variants)
    exec "${BATS}" "$@" tests/checks-variants.bats
    ;;
  rest)
    files=()
    for f in tests/*.bats; do
      [ "${f}" = tests/checks-variants.bats ] || files+=("${f}")
    done
    exec "${BATS}" --jobs "${BATS_SHARD_JOBS:-3}" --no-parallelize-within-files "$@" "${files[@]}"
    ;;
  *)
    echo "Unknown shard '${shard}': use variants or rest." >&2
    exit 2
    ;;
esac
