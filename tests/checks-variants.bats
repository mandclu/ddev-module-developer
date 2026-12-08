#!/usr/bin/env bats

# CI variants in `ddev checks` (report only): a `-` summary line per job of
# each opted-in variant, suppressed variants with their reason, the
# OPT_IN_TEST_CURRENT opt-out, the offline/unknown cases, and an exit code
# none of this changes.
#
# No network: the upstream files come from tests/testdata/upstream/ through
# MODULE_DEVELOPER_TEMPLATES_BASE_URL=file://… (test-only), as in
# tests/ci-versions.bats. Every tool `checks` runs is a project-local shim
# that prints a sentinel, so a test can tell which jobs ran; eslint, stylelint
# and cspell are skipped with SKIP_* to keep the runs fast.

load helpers

MODULE="web/modules/custom/clean_module"
UPSTREAM_DIR=".md-upstream"
BASE_URL="file:///var/www/html/${UPSTREAM_DIR}"
CACHE_DIR="/var/lib/module-developer/cache"

setup_file() {
  set -eu -o pipefail

  export PROJNAME="test-module-developer-checks-variants"
  export TESTDIR="${HOME}/tmp/bats-ddev/${PROJNAME}"
  export DIR="$(cd "$(dirname "${BATS_TEST_FILENAME}")/.." && pwd)"

  mkdir -p "${TESTDIR}"
  cd "${TESTDIR}"
  ddev config --project-type=drupal --project-name="${PROJNAME}" --docroot=web
  ddev add-on get "${DIR}"
  ddev start -y

  copy_fixture clean_module
}

teardown_file() {
  cd "${TESTDIR}" || true
  ddev delete -Oy || true
}

_cleanup() {
  cd "${TESTDIR}"
  rm -rf "${UPSTREAM_DIR}" vendor web/core
  rm -f .gitlab-ci.yml "${MODULE}/.gitlab-ci.yml" phpcs.xml phpstan.neon phpunit.xml
  ddev exec "rm -rf ${CACHE_DIR}"
}

setup() {
  _cleanup
  _upstream
  _shims
}

teardown() {
  _cleanup
}

# Publish the fixture upstream files for default-ref.
_upstream() {
  local name dest="${TESTDIR}/${UPSTREAM_DIR}/project/gitlab_templates/-/raw/default-ref/includes"
  mkdir -p "${dest}"
  for name in hidden-variables variables; do
    cp "${DIR}/tests/testdata/upstream/${name}.yml" "${dest}/include.drupalci.${name}.yml"
  done
}

# Passing shims for parallel-lint, phpcs, phpstan and phpunit. A project
# config makes phpcs, phpstan and phpunit exec the project binary directly;
# phpunit also needs the test bootstrap and behat/mink to be run by checks.
_shims() {
  make_shim vendor/bin/parallel-lint SHIM_PARALLEL_LINT
  make_shim vendor/bin/phpcs SHIM_PHPCS
  echo '<?xml version="1.0"?><ruleset name="Test"/>' > phpcs.xml
  make_shim vendor/bin/phpstan SHIM_PHPSTAN
  echo 'parameters: {}' > phpstan.neon
  make_shim vendor/bin/phpunit SHIM_PHPUNIT
  mkdir -p web/core/tests vendor/behat/mink
  echo '<?php' > web/core/tests/bootstrap.php
  echo '<phpunit/>' > phpunit.xml
}

# Write the module's .gitlab-ci.yml: the JS jobs skipped, plus the given
# variable lines.
# Usage: _ci_yml ['  OPT_IN_TEST_NEXT_MINOR: "1"' ...]
_ci_yml() {
  local v
  {
    echo "variables:"
    echo '  SKIP_ESLINT: "1"'
    echo '  SKIP_STYLELINT: "1"'
    echo '  SKIP_CSPELL: "1"'
    for v in "$@"; do
      echo "${v}"
    done
  } > "${MODULE}/.gitlab-ci.yml"
}

# Run the checks script on the module from the project root, so the exit code
# isn't flattened by `ddev`, with extra environment assignments. The base URL
# defaults to the fixture.
# Usage: _checks "<VAR=value …>" [<args>…]
_checks() {
  local env="${1}"
  shift
  ddev exec "cd /var/www/html && MODULE_DEVELOPER_TEMPLATES_BASE_URL=${BASE_URL} ${env} bash .ddev/commands/web/checks $* ${MODULE}"
}

# Print the summary (everything after the ═══ divider).
_summary() {
  printf '%s\n' "${output}" | sed -n '/^═/,$p'
}

# ---------------------------------------------------------------------------
# Nothing opted in
# ---------------------------------------------------------------------------

@test "no opt-ins: no variant lines, current phpstan and phpunit run" {
  _ci_yml
  run _checks ""
  assert_success
  assert_output --partial "SHIM_PHPSTAN"
  assert_output --partial "SHIM_PHPUNIT"
  assert_line "  ✓  PHPStan"
  assert_line "  ✓  PHPUnit"
  refute_output --partial "PHPStan ("
  refute_output --partial "PHPUnit ("
  refute_output --partial "CI variant"
  assert_line "Result: passed  (3 skipped, 4 passed)"
}

# ---------------------------------------------------------------------------
# Opted-in variants
# ---------------------------------------------------------------------------

@test "opt-in: each variant gets a line per job it has, after the site job of the same tool" {
  _ci_yml \
    '  OPT_IN_TEST_MAX_PHP: "1"' \
    '  OPT_IN_TEST_PREVIOUS_MINOR: "1"' \
    '  OPT_IN_TEST_PREVIOUS_MAJOR: "1"' \
    '  OPT_IN_TEST_NEXT_MINOR: "1"' \
    '  OPT_IN_TEST_NEXT_MAJOR: "1"'
  run _checks ""
  assert_success

  run _summary
  # Variant phpstan jobs follow the site PHPStan line, in main.yml's order;
  # previous minor has no phpstan job.
  assert_line --index 3 "  ✓  PHPStan"
  assert_line --index 4 "  -  PHPStan (max PHP · ~11.0 · PHP 8.5)  (not built)"
  assert_line --index 5 "  -  PHPStan (previous major · ~10.0 · PHP 8.1)  (PHP 8.1 not in image)"
  assert_line --index 6 "  -  PHPStan (next minor · 11.5.x-dev · PHP 8.3)  (not built)"
  assert_line --index 7 "  -  PHPStan (next major · main-dev · PHP 8.5)  (not built)"
  assert_line --index 8 "  -  ESLint  (skipped — SKIP_ESLINT)"
  refute_output --partial "PHPStan (previous minor"
  # Variant phpunit jobs follow the site PHPUnit line.
  assert_line --index 11 "  ✓  PHPUnit"
  assert_line --index 12 "  -  PHPUnit (max PHP · ~11.0 · PHP 8.5)  (not built)"
  assert_line --index 13 "  -  PHPUnit (previous minor · ~11.3.0 · PHP 8.3)  (not built)"
  assert_line --index 14 "  -  PHPUnit (previous major · ~10.0 · PHP 8.1)  (PHP 8.1 not in image)"
  assert_line --index 15 "  -  PHPUnit (next minor · 11.5.x-dev · PHP 8.3)  (not built)"
  assert_line --index 16 "  -  PHPUnit (next major · main-dev · PHP 8.5)  (not built)"
  # The variant lines aren't counted.
  assert_line "Result: passed  (3 skipped, 4 passed)"
}

@test "opt-in: only the opted-in variant is listed" {
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"'
  run _checks ""
  assert_success
  assert_line "  -  PHPStan (next minor · 11.5.x-dev · PHP 8.3)  (not built)"
  assert_line "  -  PHPUnit (next minor · 11.5.x-dev · PHP 8.3)  (not built)"
  refute_output --partial "max PHP"
  refute_output --partial "major"
  refute_output --partial "previous"
}

@test "opt-in: the module's .gitlab-ci.yml is used when checks runs from the project root" {
  printf 'variables:\n  OPT_IN_TEST_NEXT_MAJOR: "1"\n' > .gitlab-ci.yml
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"'
  run _checks ""
  assert_success
  assert_output --partial "PHPStan (next minor"
  refute_output --partial "next major"
}

@test "opt-in: a job-level DRUPAL_CORE under composer (…) shows in the line" {
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
variables:
  SKIP_ESLINT: "1"
  SKIP_STYLELINT: "1"
  SKIP_CSPELL: "1"
  OPT_IN_TEST_NEXT_MINOR: "1"
composer (next minor):
  variables:
    DRUPAL_CORE: 11.6.x-dev
YAML
  run _checks ""
  assert_success
  assert_line "  -  PHPStan (next minor · 11.6.x-dev · PHP 8.3)  (not built)"
}

# ---------------------------------------------------------------------------
# Suppressed variants
# ---------------------------------------------------------------------------

@test "suppressed: a blank CORE_* is reported as not run in CI" {
  _ci_yml '  OPT_IN_TEST_PREVIOUS_MINOR: "1"' "  CORE_PREVIOUS_MINOR: ''"
  run _checks ""
  assert_success
  assert_line "  -  PHPUnit (previous minor · PHP 8.3)  (not run in CI — CORE_PREVIOUS_MINOR is blank)"
}

@test "suppressed: max PHP with CORE_PHP_MAX equal to CORE_PHP_MIN is reported as not run in CI" {
  _ci_yml '  OPT_IN_TEST_MAX_PHP: "1"' "  CORE_PHP_MAX: '8.3'"
  run _checks ""
  assert_success
  assert_line "  -  PHPStan (max PHP · ~11.0 · PHP 8.3)  (not run in CI — CORE_PHP_MAX equals CORE_PHP_MIN (8.3))"
  assert_line "  -  PHPUnit (max PHP · ~11.0 · PHP 8.3)  (not run in CI — CORE_PHP_MAX equals CORE_PHP_MIN (8.3))"
}

@test "suppressed: SKIP_PHPSTAN skips the variant phpstan jobs too, as in CI; phpunit lines stay" {
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"' '  SKIP_PHPSTAN: "1"'
  run _checks ""
  assert_success
  assert_line "  -  PHPStan  (skipped — SKIP_PHPSTAN)"
  assert_line "  -  PHPStan (next minor · 11.5.x-dev · PHP 8.3)  (skipped — SKIP_PHPSTAN)"
  assert_line "  -  PHPUnit (next minor · 11.5.x-dev · PHP 8.3)  (not built)"
}

@test "suppressed: a blank CORE_* wins over SKIP_PHPUNIT, as the opt-in rule comes first in CI" {
  _ci_yml '  OPT_IN_TEST_PREVIOUS_MINOR: "1"' "  CORE_PREVIOUS_MINOR: ''" '  SKIP_PHPUNIT: "1"'
  run _checks ""
  assert_success
  assert_line "  -  PHPUnit (previous minor · PHP 8.3)  (not run in CI — CORE_PREVIOUS_MINOR is blank)"
}

# ---------------------------------------------------------------------------
# OPT_IN_TEST_CURRENT
# ---------------------------------------------------------------------------

@test "current: OPT_IN_TEST_CURRENT 0 skips the site phpstan and phpunit; lint still runs" {
  _ci_yml '  OPT_IN_TEST_CURRENT: "0"'
  run _checks ""
  assert_success
  assert_output --partial "SHIM_PARALLEL_LINT"
  assert_output --partial "SHIM_PHPCS"
  refute_output --partial "SHIM_PHPSTAN"
  refute_output --partial "SHIM_PHPUNIT"
  assert_line "  ✓  PHP Lint"
  assert_line "  ✓  PHP CodeSniffer"
  assert_line '  -  PHPStan  (skipped — opted out of current, OPT_IN_TEST_CURRENT is "0")'
  assert_line '  -  PHPUnit  (skipped — opted out of current, OPT_IN_TEST_CURRENT is "0")'
  assert_line "Result: passed  (5 skipped, 2 passed)"
}

@test "current: any value other than 1 opts out, as CI's rule tests != \"1\"" {
  _ci_yml '  OPT_IN_TEST_CURRENT: "false"'
  run _checks ""
  assert_success
  assert_line '  -  PHPStan  (skipped — opted out of current, OPT_IN_TEST_CURRENT is "false")'
}

@test "current: the opt-out beats SKIP_PHPUNIT and a failed earlier check" {
  make_shim vendor/bin/parallel-lint FAILING_PARALLEL_LINT 1
  _ci_yml '  OPT_IN_TEST_CURRENT: "0"' '  SKIP_PHPUNIT: "1"'
  run _checks ""
  [ "${status}" -eq 1 ]
  assert_line '  -  PHPUnit  (skipped — opted out of current, OPT_IN_TEST_CURRENT is "0")'
}

@test "current: opting out of current leaves the other variants' lines" {
  _ci_yml '  OPT_IN_TEST_CURRENT: "0"' '  OPT_IN_TEST_NEXT_MINOR: "1"'
  run _checks ""
  assert_success
  assert_line '  -  PHPStan  (skipped — opted out of current, OPT_IN_TEST_CURRENT is "0")'
  assert_line "  -  PHPStan (next minor · 11.5.x-dev · PHP 8.3)  (not built)"
  assert_line "  -  PHPUnit (next minor · 11.5.x-dev · PHP 8.3)  (not built)"
}

# ---------------------------------------------------------------------------
# Offline and unknown
# ---------------------------------------------------------------------------

@test "offline with a cache: the cached versions are used, with one note" {
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"'
  run _checks ""
  assert_success
  refute_output --partial "CI variant versions:"

  run _checks "MODULE_DEVELOPER_TEMPLATES_BASE_URL=file:///nonexistent MODULE_DEVELOPER_UPSTREAM_CACHE_TTL=0"
  assert_success
  assert_output --regexp "CI variant versions: OFFLINE, using the cache from [0-9-]+ [0-9:]+ UTC \([0-9]+s ago\)"
  # The download error itself isn't repeated in checks.
  refute_output --partial "could not download"
  assert_line "  -  PHPStan (next minor · 11.5.x-dev · PHP 8.3)  (not built)"
}

@test "offline with a cache and no opt-ins: nothing is said" {
  _ci_yml
  run _checks ""
  assert_success
  run _checks "MODULE_DEVELOPER_TEMPLATES_BASE_URL=file:///nonexistent MODULE_DEVELOPER_UPSTREAM_CACHE_TTL=0"
  assert_success
  refute_output --partial "CI variant"
  refute_output --partial "OFFLINE"
}

@test "offline without a cache: one unknown line; current still runs; an explicit opt-in is listed without versions" {
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"'
  run _checks "MODULE_DEVELOPER_TEMPLATES_BASE_URL=file:///nonexistent"
  assert_success
  assert_output --partial "SHIM_PHPSTAN"
  assert_output --partial "SHIM_PHPUNIT"
  assert_line "  ✓  PHPStan"
  assert_line "  -  PHPStan (next minor)  (versions unknown — upstream files unavailable)"
  assert_line "  -  PHPUnit (next minor)  (versions unknown — upstream files unavailable)"
  assert_line "  -  CI variants  (unknown — Drupal GitLab Templates couldn't be downloaded and nothing is cached)"
  assert_line "Result: passed  (3 skipped, 4 passed)"
}

@test "offline without a cache: an explicit OPT_IN_TEST_CURRENT 0 still opts out" {
  _ci_yml '  OPT_IN_TEST_CURRENT: "0"'
  run _checks "MODULE_DEVELOPER_TEMPLATES_BASE_URL=file:///nonexistent"
  assert_success
  refute_output --partial "SHIM_PHPSTAN"
  assert_line '  -  PHPStan  (skipped — opted out of current, OPT_IN_TEST_CURRENT is "0")'
}

# ---------------------------------------------------------------------------
# Exit code
# ---------------------------------------------------------------------------

@test "exit code: unchanged by variant lines, passing or failing, online or offline" {
  local opts='  OPT_IN_TEST_MAX_PHP: "1"'
  local env offline="MODULE_DEVELOPER_TEMPLATES_BASE_URL=file:///nonexistent"

  # Passing: 0 with and without variants, online and offline (no cache).
  for env in "" "${offline}"; do
    _ci_yml
    run _checks "${env}"
    [ "${status}" -eq 0 ]
    _ci_yml "${opts}"
    run _checks "${env}"
    [ "${status}" -eq 0 ]
    ddev exec "rm -rf ${CACHE_DIR}"
  done

  # A hard phpcs failure: 1 either way.
  make_shim vendor/bin/phpcs FAILING_PHPCS 1
  for env in "" "${offline}"; do
    _ci_yml '  _PHPCS_ALLOW_FAILURE: "0"'
    run _checks "${env}"
    [ "${status}" -eq 1 ]
    _ci_yml '  _PHPCS_ALLOW_FAILURE: "0"' "${opts}"
    run _checks "${env}"
    [ "${status}" -eq 1 ]
    assert_line "  ✗  PHP CodeSniffer"
    assert_output --partial "  -  PHPStan (max PHP"
    ddev exec "rm -rf ${CACHE_DIR}"
  done
}

@test "exit code: through ddev, a passing run with opted-in variants succeeds" {
  _ci_yml '  OPT_IN_TEST_NEXT_MAJOR: "1"'
  # `ddev checks` can't be given the fixture base URL, so fill the cache with
  # a fixture run first; within the TTL nothing is downloaded.
  run _checks ""
  assert_success
  run ddev checks "${MODULE}"
  assert_success
  assert_output --partial "PHPStan (next major · main-dev · PHP 8.5)  (not built)"
}
