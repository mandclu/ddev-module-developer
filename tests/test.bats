#!/usr/bin/env bats

# Installation and health tests for ddev-module-developer.
#
# Each @test creates its own DDEV project because the two install scenarios
# (directory vs. release) are mutually exclusive setups.
#
# Run (skip the release test locally):
#   bats tests/test.bats --filter-tags '!release'

load helpers

setup() {
  set -eu -o pipefail

  export GITHUB_REPO="mandclu/ddev-module-developer"
  export PROJNAME="test-module-developer"
  export TESTDIR="${HOME}/tmp/bats-ddev/${PROJNAME}"
  export DIR="$(cd "$(dirname "${BATS_TEST_FILENAME}")/.." && pwd)"

  mkdir -p "${TESTDIR}"
  cd "${TESTDIR}"
  ddev config --project-type=drupal --project-name="${PROJNAME}" --docroot=web
  ddev start -y
}

teardown() {
  cd "${TESTDIR}" || true
  ddev delete -Oy || true
  rm -rf "${TESTDIR}"
}

# ---------------------------------------------------------------------------
# Installation tests
# ---------------------------------------------------------------------------

@test "install from directory" {
  set -eu -o pipefail
  echo "# ddev add-on get ${DIR} for project ${PROJNAME}" >&3
  run ddev add-on get "${DIR}"
  assert_success
  run ddev restart -y
  assert_success
  health_checks
  # parallel-lint is installed by the Dockerfile in this add-on; verify the
  # binary is on PATH after the container is built from the local directory.
  run ddev exec "command -v parallel-lint"
  assert_success
  assert_output --partial "parallel-lint"
}

# Answer the removal prompt(s) through a pseudo-terminal, as a person would.
# Usage: _remove_answering <answer> [<answer> ...]
_remove_answering() {
  local args=() a
  for a in "$@"; do
    args+=("or [l]eave it?" "${a}")
  done
  python3 -I "${DIR}/tests/pty-answer.py" "${args[@]}" -- ddev add-on remove module-developer
}

@test "remove: the module-developer volume is removed, or the user decides while it's in use" {
  set -eu -o pipefail
  local volume="${PROJNAME}-module-developer"
  run ddev add-on get "${DIR}"
  assert_success
  run ddev restart -y
  assert_success
  run docker volume inspect "${volume}"
  assert_success

  # No terminal: the volume is left, with the command to remove it.
  run ddev add-on remove module-developer
  assert_success
  assert_output --partial "Docker volume ${volume} is still in use by: ddev-${PROJNAME}-web (running)"
  assert_output --partial "docker volume rm ${volume}"
  refute_output --partial "or [l]eave it?"
  run docker volume inspect "${volume}"
  assert_success

  # A terminal, answering "leave": the same, and the project keeps running.
  run ddev add-on get "${DIR}"
  assert_success
  run _remove_answering l
  assert_success
  assert_output --partial "Left Docker volume ${volume} in place."
  run docker volume inspect "${volume}"
  assert_success
  run docker inspect -f '{{.State.Running}}' "ddev-${PROJNAME}-web"
  assert_output "true"

  # "retry" while still running asks again; then "stop" stops the project
  # and removes the volume.
  run ddev add-on get "${DIR}"
  assert_success
  run _remove_answering r s
  assert_success
  assert_output --partial "Still in use by: ddev-${PROJNAME}-web (running)"
  assert_output --partial "Removed Docker volume ${volume}. The project is stopped"
  run docker volume inspect "${volume}"
  assert_failure

  # Project stopped: removed with no question.
  run ddev add-on get "${DIR}"
  assert_success
  run ddev start -y
  assert_success
  run docker volume inspect "${volume}"
  assert_success
  run ddev stop
  assert_success
  run ddev add-on remove module-developer
  assert_success
  assert_output --partial "Removed Docker volume ${volume}."
  run docker volume inspect "${volume}"
  assert_failure
}

# bats test_tags=release
@test "install from release" {
  set -eu -o pipefail
  echo "# ddev add-on get ${GITHUB_REPO} for project ${PROJNAME}" >&3
  run ddev add-on get "${GITHUB_REPO}"
  assert_success
  run ddev restart -y
  assert_success
  health_checks
}
