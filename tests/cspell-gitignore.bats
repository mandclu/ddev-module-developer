#!/usr/bin/env bats

# cspell .gitignore handling: files ignored by the module's OWN .gitignore are
# skipped (CI parity: they never exist in a fresh CI clone), but a site-level
# .gitignore that ignores the module's directory must never hide the module.
#
# Git repos are created on the fly (git init only; no commits needed for
# rev-parse/check-ignore), so no nested .git directories live in testdata.

load helpers

MODULE_REL="web/modules/contrib/gitignore_module"

setup_file() {
  set -eu -o pipefail

  export PROJNAME="test-module-developer-cspell-gi"
  export TESTDIR="${HOME}/tmp/bats-ddev/${PROJNAME}"
  export DIR="$(cd "$(dirname "${BATS_TEST_FILENAME}")/.." && pwd)"

  mkdir -p "${TESTDIR}"
  cd "${TESTDIR}"
  ddev config --project-type=drupal --project-name="${PROJNAME}" --docroot=web
  ddev add-on get "${DIR}"
  ddev start -y
}

teardown_file() {
  cd "${TESTDIR}" || true
  ddev delete -Oy || true
}

# Build a fresh module under web/modules/contrib/ with only correctly spelled
# content, so any reported word comes from the test itself.
setup() {
  cd "${TESTDIR}"
  rm -rf "${MODULE_REL}" .git .gitignore
  copy_fixture clean_module
  mkdir -p "$(dirname "${MODULE_REL}")"
  mv web/modules/custom/clean_module "${MODULE_REL}"
  export MODULE="${TESTDIR}/${MODULE_REL}"
}

teardown() {
  cd "${TESTDIR}"
  rm -rf "${MODULE_REL}" .git .gitignore
}

# Make the module its own git repo that ignores build/ and notes.md.
init_module_repo() {
  git -C "${MODULE}" init -q .
  printf 'build/\nnotes.md\n' > "${MODULE}/.gitignore"
}

@test "cspell: misspelling only in the module's gitignored files passes" {
  init_module_repo
  mkdir -p "${MODULE}/build"
  echo "Qwzxignoredword" > "${MODULE}/build/output.txt"
  echo "Qwzxignorednote" > "${MODULE}/notes.md"

  cd "${MODULE}"
  run ddev cspell
  assert_success
  refute_output --partial "Qwzxignored"
  # Ignored files that were never committed are not "committed but ignored".
  refute_output --partial "committed file(s) match a .gitignore pattern"

  # Same result when invoked the way `ddev checks` does: from the project
  # root with the module directory as the target.
  cd "${TESTDIR}"
  run ddev cspell "${MODULE_REL}"
  assert_success
  refute_output --partial "Qwzxignored"
}

@test "cspell: misspelling in a tracked (not ignored) file still fails" {
  init_module_repo
  echo "Qwzxtrackedword" >> "${MODULE}/README.md"

  cd "${MODULE}"
  run ddev cspell
  assert_failure
  assert_output --partial "Qwzxtrackedword"
}

@test "cspell: site .gitignore covering a module without its own .git does not hide it" {
  # The trap: a Composer-installed module has no .git, and the site repo
  # ignores web/modules/contrib/. The module must still be fully checked.
  git -C "${TESTDIR}" init -q .
  printf '/web/modules/contrib/\n' > "${TESTDIR}/.gitignore"
  echo "Qwzxtrapword" >> "${MODULE}/README.md"

  cd "${MODULE}"
  run ddev cspell
  assert_failure
  assert_output --partial "Qwzxtrapword"
  refute_output --partial "Files checked: 0"

  cd "${TESTDIR}"
  run ddev cspell "${MODULE_REL}"
  assert_failure
  assert_output --partial "Qwzxtrapword"
}

@test "cspell --accept-words: words only in gitignored files are not added" {
  init_module_repo
  mkdir -p "${MODULE}/build"
  echo "Qwzxignoredword" > "${MODULE}/build/output.txt"
  echo "Qwzxtrackedword" >> "${MODULE}/README.md"

  cd "${MODULE}"
  run ddev cspell --accept-words
  assert_success
  # Read the dictionary inside the container: on macOS, Mutagen syncs files the
  # container wrote back to the host asynchronously, so a host-side read races.
  run ddev exec cat "/var/www/html/${MODULE_REL}/.cspell-project-words.txt"
  assert_output --partial "Qwzxtrackedword"
  refute_output --partial "Qwzxignoredword"
}

@test "cspell: committed files matching a .gitignore pattern are listed in a warning" {
  init_module_repo
  mkdir -p "${MODULE}/build"
  echo "Qwzxcommittedword" > "${MODULE}/build/kept.txt"
  git -C "${MODULE}" add -A
  git -C "${MODULE}" add -f build/kept.txt
  git -C "${MODULE}" -c user.name=test -c user.email=test@example.com commit -qm init

  cd "${MODULE}"
  run ddev cspell
  assert_output --partial "WARNING: 1 committed file(s) match a .gitignore pattern"
  assert_output --partial "build/kept.txt"

  # The warning is scoped to the scanned paths.
  run ddev cspell README.md
  refute_output --partial "committed file(s) match a .gitignore pattern"
}

@test "cspell: zero files checked with gitignore handling warns and fails" {
  init_module_repo
  mkdir -p "${MODULE}/build"
  echo "Qwzxignoredword" > "${MODULE}/build/output.txt"

  cd "${MODULE}"
  run ddev cspell 'build/**'
  assert_failure
  assert_output --partial "WARNING: cspell checked 0 files"
}
