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
  # Every command in this checkout, so one missing from install.yaml fails.
  health_checks $(cd "${DIR}/commands/web" && ls)
  # parallel-lint is installed by the Dockerfile in this add-on; verify the
  # binary is on PATH after the container is built from the local directory.
  run ddev exec "command -v twig-cs-fixer"
  assert_success
  run ddev exec "command -v parallel-lint"
  assert_success
  assert_output --partial "parallel-lint"
}

@test "install: the add-on's old web-build/Dockerfile is removed, or kept as .old without the marker" {
  set -eu -o pipefail
  # A copy from before the #ddev-generated marker: DDEV wouldn't overwrite it.
  # The old Dockerfiles are fixtures (from commits 3bd32e6 and f28d97a), not
  # read from git history: CI's checkout is shallow.
  mkdir -p .ddev/web-build
  cp "${DIR}/tests/testdata/old-dockerfile/Dockerfile.unmarked" .ddev/web-build/Dockerfile
  printf 'FROM scratch\n' > .ddev/web-build/Dockerfile.mine
  run ddev add-on get "${DIR}"
  assert_success
  assert_output --partial "Moved .ddev/web-build/Dockerfile to .ddev/web-build/module-developer-Dockerfile.old"
  [ ! -e .ddev/web-build/Dockerfile ]
  [ -f .ddev/web-build/module-developer-Dockerfile.old ]
  [ -f .ddev/web-build/Dockerfile.module-developer ]
  rm .ddev/web-build/module-developer-Dockerfile.old .ddev/web-build/Dockerfile.mine

  # A marked copy is simply removed; a project's own Dockerfile is left alone.
  cp "${DIR}/tests/testdata/old-dockerfile/Dockerfile.marked" .ddev/web-build/Dockerfile
  run ddev add-on get "${DIR}"
  assert_success
  assert_output --partial "Removed .ddev/web-build/Dockerfile"
  [ ! -e .ddev/web-build/Dockerfile ]
  printf 'RUN true\n' > .ddev/web-build/Dockerfile
  run ddev add-on get "${DIR}"
  assert_success
  [ "$(cat .ddev/web-build/Dockerfile)" = "RUN true" ]

  # The volume's mount point comes from the snippet, so it is the web user's.
  rm .ddev/web-build/Dockerfile
  run ddev restart -y
  assert_success
  run ddev exec 'touch /var/lib/module-developer/.w && rm /var/lib/module-developer/.w'
  assert_success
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

@test "remove: the variant build databases are dropped while the project runs; stopped, a note says how" {
  set -eu -o pipefail
  run ddev add-on get "${DIR}"
  assert_success
  run ddev restart -y
  assert_success
  # A build database as phpunit's build branch makes it, with db's grant,
  # and one the add-on doesn't own.
  ddev exec "mysql --no-defaults -h db -uroot -proot -e \"CREATE DATABASE variant_clean_module__next_minor; GRANT ALL PRIVILEGES ON \\\`variant\\_clean\\_module\\_\\_next\\_minor\\\`.* TO 'db'@'%'; CREATE DATABASE variant_other\""

  run ddev add-on remove module-developer
  assert_success
  assert_output --partial "Dropped the database variant_clean_module__next_minor."
  run ddev exec "mysql --no-defaults -h db -uroot -proot -N -e \"SHOW DATABASES LIKE 'variant%'\""
  assert_output "variant_other"
  run ddev exec "mysql --no-defaults -h db -uroot -proot -N -e \"SHOW GRANTS FOR 'db'@'%'\""
  refute_output --partial "variant"

  # Stopped: nothing can reach the db server, so a note says how.
  run ddev add-on get "${DIR}"
  assert_success
  run ddev stop
  assert_success
  run ddev add-on remove module-developer
  assert_success
  assert_output --partial "were not dropped:"
  assert_output --partial "'ddev delete' removes them"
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
