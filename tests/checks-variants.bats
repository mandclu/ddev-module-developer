#!/usr/bin/env bats

# CI variants in `ddev checks`: a summary line per job of each opted-in
# variant, suppressed variants with their reason, the OPT_IN_TEST_CURRENT
# opt-out, the offline/unknown cases, --fresh-current, and variant phpstan
# runs against built variants (--variants, allow_failure, next major's
# info.yml rewrite). `-` lines never change the exit code.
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
  rm -f .gitlab-ci.yml "${MODULE}/.gitlab-ci.yml" "${MODULE}/composer.json" phpcs.xml phpstan.neon phpunit.xml
  rm -rf .md-shims "${MODULE}/modules" "${MODULE}/tests" "${MODULE}/vendor"
  ddev exec "find ${FAKE_DATA} -mindepth 1 -maxdepth 1 -exec rm -rf {} +"
  ddev exec "[ ! -f /tmp/md-fake-wd.pid ] || kill \$(cat /tmp/md-fake-wd.pid) 2>/dev/null; rm -f /tmp/md-fake-wd.pid /tmp/md-fake-wd.php /tmp/md-fake-wd-status.json" || true
}

setup() {
  _cleanup
  _upstream
  _shims
  add_test_class "${MODULE}"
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

@test "no .gitlab-ci.yml: no variants, even when upstream's defaults opt one in; --variants still runs one" {
  local vars="${TESTDIR}/${UPSTREAM_DIR}/project/gitlab_templates/-/raw/default-ref/includes/include.drupalci.variables.yml"
  # As in gitlab_templates 1.17.7: next minor is opted in by default.
  perl -0pi -e "s/(OPT_IN_TEST_NEXT_MINOR:\n    value: )'0'/\${1}'1'/" "${vars}"
  grep -A1 'OPT_IN_TEST_NEXT_MINOR:' "${vars}" | grep -q "'1'"
  ddev mutagen sync >/dev/null 2>&1 || true

  # A .gitlab-ci.yml that doesn't mention it: CI runs next minor, so it is listed.
  _ci_yml
  run _checks ""
  assert_line "  -  PHPStan (next minor · 11.5.x-dev · PHP 8.3)  (not built)"

  # No .gitlab-ci.yml: no pipeline, so no variant lines and no prompt.
  rm -f "${MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run _checks ""
  assert_output --partial "SHIM_PHPUNIT"
  refute_output --partial "PHPStan ("
  refute_output --partial "PHPUnit ("
  refute_output --partial "next minor"

  # Named, it still runs (here: listed as not built).
  run _checks "" --variants=next-minor
  assert_line "  -  PHPStan (next minor · 11.5.x-dev · PHP 8.3)  (not built)"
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

# The environment line for a variant CI runs on a PHP the web container
# doesn't have (the fixture's previous major is PHP 8.1).
UNRUNNABLE_SEE='(see "A variant needs a PHP version the web container doesn'"'"'t have" in TROUBLESHOOTING.md)'

@test "unrunnable: an opted-in variant on a PHP the container lacks gets an environment line; counts unchanged" {
  _ci_yml '  OPT_IN_TEST_PREVIOUS_MAJOR: "1"'
  run _checks ""
  assert_success
  # phpunit (previous major) sets no allow_failure and extends phpunit, so it
  # fails the pipeline; phpstan (previous major) is allowed to fail.
  assert_line "  ⚠  CI runs phpstan (previous major) and phpunit (previous major) on PHP 8.1, which the web container doesn't have, so they don't run here; a failure in phpunit (previous major) fails the pipeline ${UNRUNNABLE_SEE}"
  assert_line "  Local results may differ from CI. --no-env-warnings hides this."
  run _summary
  assert_line "  -  PHPUnit (previous major · ~10.0 · PHP 8.1)  (PHP 8.1 not in image)"
  assert_line "Result: passed  (3 skipped, 4 passed)"
}

@test "unrunnable: the line follows CI's allow_failure and SKIP_* for each job" {
  _ci_yml '  OPT_IN_TEST_PREVIOUS_MAJOR: "1"' 'phpunit (previous major):' '  allow_failure: true'
  run _checks ""
  assert_success
  assert_line "  ⚠  CI runs phpstan (previous major) and phpunit (previous major) on PHP 8.1, which the web container doesn't have, so they don't run here; CI allows them to fail ${UNRUNNABLE_SEE}"

  _ci_yml '  OPT_IN_TEST_PREVIOUS_MAJOR: "1"' '  SKIP_PHPUNIT: "1"' '  _PHPSTAN_ALLOW_FAILURE: "0"'
  run _checks ""
  assert_success
  assert_line "  ⚠  CI runs phpstan (previous major) on PHP 8.1, which the web container doesn't have, so it doesn't run here; a failure in phpstan (previous major) fails the pipeline ${UNRUNNABLE_SEE}"
}

@test "unrunnable: no line for a variant CI doesn't run, or with --no-env-warnings" {
  # Only named: CI doesn't run it, so it can't fail the pipeline.
  _ci_yml
  run _checks "" --variants=previous-major
  assert_success
  assert_line "  -  PHPUnit (previous major · ~10.0 · PHP 8.1)  (PHP 8.1 not in image)"
  refute_output --partial "CI runs phpstan (previous major)"

  _ci_yml '  OPT_IN_TEST_PREVIOUS_MAJOR: "1"'
  run _checks "" --no-env-warnings
  assert_success
  refute_output --partial "CI runs phpstan (previous major)"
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
  assert_line "  ✓  Composer lint"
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
# CI's .phpunit-tests-exist-rule
# ---------------------------------------------------------------------------

NO_TESTS_NOTE="not run in CI — no tests: nothing matches **/tests/**/*Test.php"

@test "no tests: the site and variant PHPUnit are left out, as CI's phpunit jobs are; PHPStan still runs" {
  rm -rf "${MODULE}/tests"
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"'
  run _checks ""
  assert_success
  assert_output --partial "SHIM_PHPSTAN"
  refute_output --partial "SHIM_PHPUNIT"
  assert_line "  -  PHPUnit  (${NO_TESTS_NOTE})"
  assert_line "  -  PHPStan (next minor · 11.5.x-dev · PHP 8.3)  (not built)"
  assert_line "  -  PHPUnit (next minor · 11.5.x-dev · PHP 8.3)  (${NO_TESTS_NOTE})"
  assert_line "Result: passed  (4 skipped, 3 passed)"
}

@test "no tests: tests/FooTest.php counts, as **/ matches no directory; vendor/ and node_modules/ don't" {
  rm -rf "${MODULE}/tests"
  mkdir -p "${MODULE}/vendor/acme/lib/tests" "${MODULE}/node_modules/x/tests"
  printf '<?php\n' > "${MODULE}/vendor/acme/lib/tests/LibTest.php"
  printf '<?php\n' > "${MODULE}/node_modules/x/tests/XTest.php"
  _ci_yml
  run _checks ""
  assert_success
  assert_line "  -  PHPUnit  (${NO_TESTS_NOTE})"

  rm -rf "${MODULE}/vendor" "${MODULE}/node_modules"
  mkdir -p "${MODULE}/tests"
  printf '<?php\n' > "${MODULE}/tests/FooTest.php"
  run _checks ""
  assert_success
  assert_output --partial "SHIM_PHPUNIT"
  refute_output --partial "${NO_TESTS_NOTE}"
}

@test "no tests: SKIP_PHPUNIT and CI's max PHP check come first, as in the jobs' rules; a named max PHP gets the note" {
  rm -rf "${MODULE}/tests"
  _ci_yml '  SKIP_PHPUNIT: "1"' '  OPT_IN_TEST_NEXT_MINOR: "1"'
  run _checks ""
  assert_success
  assert_line "  -  PHPUnit  (skipped — SKIP_PHPUNIT)"
  assert_line "  -  PHPUnit (next minor · 11.5.x-dev · PHP 8.3)  (skipped — SKIP_PHPUNIT)"

  _ci_yml '  OPT_IN_TEST_MAX_PHP: "1"' "  CORE_PHP_MAX: '8.3'"
  run _checks ""
  assert_success
  assert_line "  -  PHPUnit (max PHP · ~11.0 · PHP 8.3)  (not run in CI — CORE_PHP_MAX equals CORE_PHP_MIN (8.3))"

  _ci_yml "  CORE_PHP_MAX: '8.3'"
  run _checks "" --variants=max-php
  assert_success
  assert_line "  -  PHPStan (max PHP · ~11.0 · PHP 8.3)  (not built)"
  assert_line "  -  PHPUnit (max PHP · ~11.0 · PHP 8.3)  (${NO_TESTS_NOTE})"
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

# ---------------------------------------------------------------------------
# --fresh-current
# ---------------------------------------------------------------------------
#
# The real build function runs (ddev_module_developer_variant_build), with
# the fake_build_setup upstream fixtures and scripts, and PATH shims for
# php8.3 / php8.5 (PHP scripts and -r go to the image's php), composer and
# git, as in tests/variants-build.bats. The composer shim's `install` writes a
# vendor/ whose bin/ has BUILD_* shims for parallel-lint, phpcs, phpstan and phpunit
# (like fake_build's), plus behat/mink; git's checkout adds core's tests/. A
# log in .md-shims/log records each composer call, so a test can tell
# whether a build ran.

SHIM_LOG="${FAKE_SHIMS}/log"

_build_shims() {
  local d="${TESTDIR}/.md-shims" v
  fake_build_setup
  : > "${d}/log"
  for v in 8.3 8.5; do
    cat > "${d}/php${v}" <<'SHIM'
#!/usr/bin/env bash
case "$1" in
  *.php | -r | -S) exec /usr/bin/php "$@" ;;
esac
echo "PHPBIN:$(basename "$0")"
exec "$@"
SHIM
  done
  cat > "${d}/composer" <<'SHIM'
#!/usr/bin/env bash
echo "COMPOSER_ARGS:$*" >> /var/www/html/.md-shims/log
case "$1" in
  global | require | show) exit 0 ;;
  validate)
    if [ -n "${SHIM_VALIDATE_FAIL:-}" ]; then echo "shim: composer validate failed in $(pwd)"; exit 2; fi
    echo "shim: composer validate in $(pwd)"
    ;;
  install)
    if [ -n "${SHIM_COMPOSER_FAIL:-}" ]; then echo "shim: composer install failed" >&2; exit 1; fi
    mkdir -p vendor/composer vendor/bin vendor/behat/mink web/core/lib
    printf '%s\n' '<?php' "require_once '/usr/local/composer/vendor/autoload.php';" \
      "require_once __DIR__ . '/../web/core/lib/Drupal.php';" > vendor/autoload.php
    printf '<?php class Drupal { const VERSION = "11.9.1"; }\n' > web/core/lib/Drupal.php
    echo '{"packages":[{"name":"drupal/core","installation-source":"dist"}]}' > vendor/composer/installed.json
    printf '{"packages":[{"name":"drupal/core","version":"11.9.1","source":{"type":"git","url":"https://github.com/drupal/core.git","reference":"0123456789abcdef0123456789abcdef01234567"}}],"packages-dev":[]}\n' > composer.lock
    for tool in phpstan phpunit parallel-lint phpcs; do
      label="BUILD_$(printf '%s' "${tool}" | tr 'a-z-' 'A-Z_')"
      printf '#!/usr/bin/env bash\necho "%s"\necho "PWD:$(pwd)"\necho "ARGS:$*"\nexit ${SHIM_EXIT:-0}\n' "${label}" > "vendor/bin/${tool}"
      chmod +x "vendor/bin/${tool}"
    done
    ;;
esac
exit 0
SHIM
  cat > "${d}/git" <<'SHIM'
#!/usr/bin/env bash
args=("$@")
dir=.
if [ "$1" = "-C" ]; then dir="$2"; shift 2; fi
if [ "$1" = "-c" ]; then shift 2; fi
case "$1" in
  fetch) exit 0 ;;
  checkout)
    mkdir -p "${dir}/tests"
    echo '<?php // from source' > "${dir}/tests/bootstrap.php"
    exit 0
    ;;
esac
exec /usr/bin/git "${args[@]}"
SHIM
  chmod +x "${d}"/*
  ddev mutagen sync >/dev/null 2>&1 || true
}

# _checks with the shims first on PATH and the fixture base URL.
# Usage: _fc_checks "<VAR=value …>" [<args>…]
_fc_checks() {
  local env="${1}"
  shift
  _checks "BASH_ENV= PATH=${FAKE_SHIMS}:\$PATH ${env}" "$@"
}

# How many times the build ran composer install.
_installs() {
  ddev exec "grep -c '^COMPOSER_ARGS:install' ${SHIM_LOG} || true"
}

@test "fresh-current: a missing build is built first; Composer lint, PHP CodeSniffer, PHPStan and PHPUnit run on it, the rest on the site" {
  _build_shims
  _ci_yml
  run _fc_checks "" --fresh-current
  assert_success
  assert_output --partial "── Current build (--fresh-current) ──"
  assert_output --partial "Building current for clean_module (not built yet)…"
  assert_output --regexp "Built current for clean_module: Drupal 11\.9\.1, PHP 8\.3 \([0-9]+s\)\."
  # The build's own output goes to build.log, not the terminal.
  refute_output --partial "==> composer install"
  refute_output --partial "expand_composer_json.php"
  # The build comes before the first check.
  [ "$(printf '%s\n' "${output}" | grep -n 'Built current' | cut -d: -f1)" -lt \
    "$(printf '%s\n' "${output}" | grep -n '── Composer lint' | cut -d: -f1)" ]

  assert_output --partial "BUILD_PARALLEL_LINT"
  assert_output --partial "BUILD_PHPSTAN"
  assert_output --partial "BUILD_PHPUNIT"
  assert_output --partial "BUILD_PHPCS"
  assert_output --partial "PWD:${FAKE_BUILD}/current/${FAKE_MODULE}"
  # phpcs runs from the build root, as CI's job does from $CI_PROJECT_DIR.
  assert_line "PWD:${FAKE_BUILD}/current"
  assert_output --regexp "ARGS:-s --standard=[^ ]*/assets/phpcs\.xml\.dist --basepath=${FAKE_BUILD}/current/${FAKE_MODULE} --report-width=120 ${FAKE_BUILD}/current/${FAKE_MODULE}"
  refute_output --partial "SHIM_PARALLEL_LINT"
  refute_output --partial "SHIM_PHPSTAN"
  refute_output --partial "SHIM_PHPUNIT"
  refute_output --partial "SHIM_PHPCS"

  run _summary
  assert_line --index 1 "  ✓  Composer lint (current build · 11.9.1 · PHP 8.3)"
  assert_line --index 2 "  ✓  PHP CodeSniffer (current build · 11.9.1 · PHP 8.3)"
  assert_line --index 3 "  ✓  PHPStan (current build · 11.9.1 · PHP 8.3)"
  assert_line "  ✓  PHPUnit (current build · 11.9.1 · PHP 8.3)"
  assert_line "Result: passed  (3 skipped, 4 passed)"
  run _installs
  assert_output "1"
}

@test "fresh-current: Composer lint validates the generated and the module's composer.json on the build's PHP; a rejection is ✗" {
  _build_shims
  _ci_yml
  printf '{"name": "drupal/clean_module", "type": "drupal-module", "description": "x", "license": "GPL-2.0-or-later"}\n' > "${MODULE}/composer.json"
  run _fc_checks "" --fresh-current
  assert_success
  # CI's order: the generated composer.json in the build root, then the
  # module's own (without its lock), then parallel-lint.
  assert_output --partial "── composer validate: the composer.json CI generates for the current build ──"
  assert_output --partial "shim: composer validate in ${FAKE_BUILD}/current"
  assert_output --partial "── composer validate: the module's composer.json (${MODULE}) ──"
  assert_output --partial "shim: composer validate in /var/www/html/${MODULE}"
  refute_output --partial "Note: CI also validates the composer.json it generates"
  run ddev exec "grep '^COMPOSER_ARGS:validate' ${SHIM_LOG}"
  assert_output "$(printf 'COMPOSER_ARGS:validate\nCOMPOSER_ARGS:validate --no-check-lock')"

  run _fc_checks "SHIM_VALIDATE_FAIL=1" --fresh-current
  assert_failure 1
  assert_output --partial "composer-lint failed: composer validate (the composer.json CI generates for the current build, exit 2); composer validate (the module's composer.json (${MODULE}), exit 2)"
  run _summary
  assert_line --index 1 "  ✗  Composer lint (current build · 11.9.1 · PHP 8.3)"

  # `ddev variants run` takes it, for current only, as CI's job.
  run in_container_run "${MODULE}" "" variants run current composer-lint
  assert_success
  assert_output --partial "PHPBIN:php8.3"
  assert_output --partial "shim: composer validate in ${FAKE_BUILD}/current"
  assert_output --partial "BUILD_PARALLEL_LINT"
  run in_container_run "${MODULE}" "" variants run next-minor composer-lint
  assert_failure 2
  assert_output --partial "CI runs composer-lint against the current codebase only, not next-minor's: use 'ddev variants run current composer-lint'."
}

@test "fresh-current: environment warnings leave out PHP and core, and compare the build's database" {
  _build_shims
  _ci_yml
  run _fc_checks "" --fresh-current
  assert_success
  refute_output --partial "⚠  PHP "
  refute_output --partial "⚠  Drupal core"
  assert_output --regexp "  ⚠  Database [A-Za-z]+ [0-9.]+ for the current build; CI uses MySQL [0-9.]+ \(_TARGET_DB_TYPE, _TARGET_DB_VERSION\)"

  # Without the flag: the site's PHP (when it isn't CI's) and database.
  run _fc_checks ""
  assert_success
  refute_output --partial "for the current build"
  assert_output --regexp "⚠  Database [A-Za-z]+ [0-9.]+ here; CI uses MySQL"
  if [ "$(ddev exec "php -r 'echo PHP_MAJOR_VERSION.\".\".PHP_MINOR_VERSION;'")" != "8.3" ]; then
    assert_output --regexp "⚠  PHP [0-9.]+ here; CI uses 8\.3 \(_TARGET_PHP\)"
  fi
}

@test "fresh-current: a fresh build isn't rebuilt; a stale one is" {
  _build_shims
  _ci_yml
  run _fc_checks "" --fresh-current
  assert_success
  run _fc_checks "" --fresh-current
  assert_success
  assert_output --regexp "current for clean_module is up to date \(Drupal 11\.9\.1, PHP 8\.3, built [0-9]+s ago\)\."
  run _installs
  assert_output "1"

  echo '{"name": "drupal/clean_module", "type": "drupal-module", "description": "x"}' > "${MODULE}/composer.json"
  ddev mutagen sync >/dev/null 2>&1 || true
  run _fc_checks "" --fresh-current
  assert_success
  assert_output --partial "Building current for clean_module (stale: composer.json changed)…"
  assert_line "  ✓  PHPStan (current build · 11.9.1 · PHP 8.3)"
  run _installs
  assert_output "2"
}

@test "fresh-current: a hand-made fresh build (fake_build) is used as it is" {
  _build_shims
  _ci_yml
  # fake_build's stamp hashes the upstream scripts only when they're cached.
  in_container_run "${MODULE}" "" variants list >/dev/null
  fake_build current
  run _fc_checks "" --fresh-current
  assert_success
  assert_output --partial "current for clean_module is up to date (Drupal 11.9.1, PHP 8.3"
  assert_line "  ✓  Composer lint (current build · 11.9.1 · PHP 8.3)"
  run _installs
  assert_output "0"
}

@test "fresh-current: a failed build makes all four ✗ whatever allow_failure says, and exits 1" {
  _build_shims
  _ci_yml '  _COMPOSER_LINT_ALLOW_FAILURE: "1"' '  _PHPCS_ALLOW_FAILURE: "1"' '  _PHPSTAN_ALLOW_FAILURE: "1"' '  _PHPUNIT_ALLOW_FAILURE: "1"'
  run _fc_checks "SHIM_COMPOSER_FAIL=1" --fresh-current
  [ "${status}" -eq 1 ]
  assert_output --partial "Building current for clean_module FAILED: composer install failed"
  assert_output --partial "  | shim: composer install failed"
  assert_output --partial "  Log: ${FAKE_BUILD}/current/.module-developer/build.log"
  refute_output --partial "BUILD_"
  refute_output --partial "SHIM_PARALLEL_LINT"
  refute_output --partial "SHIM_PHPSTAN"
  refute_output --partial "SHIM_PHPUNIT"
  refute_output --partial "SHIM_PHPCS"
  run _summary
  assert_line --index 1 "  ✗  Composer lint (current build)  (build failed — composer install failed)"
  assert_line --index 2 "  ✗  PHP CodeSniffer (current build)  (build failed — composer install failed)"
  assert_line --index 3 "  ✗  PHPStan (current build)  (build failed — composer install failed)"
  # Not "skipped — preceding checks failed".
  assert_line "  ✗  PHPUnit (current build)  (build failed — composer install failed)"
  assert_line "Result: FAILED  (4 failed, 0 warned, 3 skipped, 0 passed)"
}

@test "fresh-current: a build that can't be made (no php\${V}) is ✗ too, and the site's results are as usual" {
  _build_shims
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
variables:
  SKIP_ESLINT: "1"
  SKIP_STYLELINT: "1"
  SKIP_CSPELL: "1"
composer:
  variables:
    PHP_VERSION: "9.9"
YAML
  run _fc_checks "" --fresh-current
  [ "${status}" -eq 1 ]
  assert_output --partial "Building current for clean_module FAILED: PHP 9.9 not in image: the web container has no php9.9"
  # Only the log line printed before the build: a build that can't start
  # writes no log of its own.
  [ "$(printf '%s\n' "${output}" | grep -c '^  Log: ')" -eq 1 ]
  assert_line "  ✗  Composer lint (current build)  (build failed — PHP 9.9 not in image: the web container has no php9.9)"
  assert_line "  ✗  PHP CodeSniffer (current build)  (build failed — PHP 9.9 not in image: the web container has no php9.9)"
  # With the build unusable, the environment lines are the site's.
  assert_output --regexp "⚠  PHP [0-9.]+ here; CI uses 9\.9 \(PHP_VERSION\)"
  run _installs
  assert_output "0"
}

@test "fresh-current: no module at the target is ✗ for the four" {
  _build_shims
  _ci_yml
  run ddev exec "cd /var/www/html && BASH_ENV= PATH=${FAKE_SHIMS}:\$PATH MODULE_DEVELOPER_TEMPLATES_BASE_URL=${BASE_URL} bash .ddev/commands/web/checks --fresh-current web/modules"
  [ "${status}" -eq 1 ]
  assert_line "  ✗  PHPStan (current build)  (build failed — no module at web/modules (no *.info.yml or recipe.yml))"
}

@test "fresh-current: the flag beats MODULE_DEVELOPER_FRESH_CURRENT; only \"1\" turns it on" {
  _build_shims
  _ci_yml
  run _fc_checks "MODULE_DEVELOPER_FRESH_CURRENT=1" --no-fresh-current
  assert_success
  refute_output --partial "Current build"
  assert_line "  ✓  PHPStan"
  run _fc_checks "MODULE_DEVELOPER_FRESH_CURRENT=yes"
  assert_success
  refute_output --partial "Current build"
  run _installs
  assert_output "0"

  run _fc_checks "MODULE_DEVELOPER_FRESH_CURRENT=0" --fresh-current
  assert_success
  assert_line "  ✓  PHPStan (current build · 11.9.1 · PHP 8.3)"
  run _fc_checks "MODULE_DEVELOPER_FRESH_CURRENT=1"
  assert_success
  assert_line "  ✓  PHPStan (current build · 11.9.1 · PHP 8.3)"
  run _installs
  assert_output "1"
}

@test "fresh-current: without the flag, checks is unchanged even when a fresh build exists" {
  _build_shims
  _ci_yml
  run _fc_checks "" --fresh-current
  assert_success
  run _fc_checks ""
  assert_success
  refute_output --partial "Current build"
  refute_output --partial "BUILD_"
  assert_output --partial "SHIM_PARALLEL_LINT"
  assert_output --partial "SHIM_PHPSTAN"
  assert_output --partial "SHIM_PHPUNIT"
  assert_output --partial "SHIM_PHPCS"
  run _summary
  assert_line --index 1 "  ✓  Composer lint"
  assert_line --index 2 "  ✓  PHP CodeSniffer"
  assert_line --index 3 "  ✓  PHPStan"
  assert_line "  ✓  PHPUnit"
  assert_line "Result: passed  (3 skipped, 4 passed)"
}

@test "fresh-current: no build when the four are all skipped; the opt-out still builds for Composer lint and PHP CodeSniffer" {
  _build_shims
  _ci_yml '  SKIP_COMPOSER_LINT: "1"' '  SKIP_PHPCS: "1"' '  SKIP_PHPSTAN: "1"' '  SKIP_PHPUNIT: "1"'
  run _fc_checks "" --fresh-current
  assert_success
  assert_output --partial "Fresh current: not built, since Composer lint, PHP CodeSniffer, PHPStan and PHPUnit are all skipped."
  assert_line "  -  PHP CodeSniffer  (skipped — SKIP_PHPCS)"
  assert_line "  -  PHPStan  (skipped — SKIP_PHPSTAN)"
  run _installs
  assert_output "0"

  _ci_yml '  SKIP_COMPOSER_LINT: "1"' '  SKIP_PHPCS: "1"' '  OPT_IN_TEST_CURRENT: "0"'
  run _fc_checks "" --fresh-current
  assert_success
  assert_output --partial "Fresh current: not built"

  # CI's composer-lint and phpcs run on the current build even when opted
  # out.
  _ci_yml '  OPT_IN_TEST_CURRENT: "0"'
  run _fc_checks "" --fresh-current
  assert_success
  assert_line "  ✓  Composer lint (current build · 11.9.1 · PHP 8.3)"
  assert_line "  ✓  PHP CodeSniffer (current build · 11.9.1 · PHP 8.3)"
  assert_line '  -  PHPStan  (skipped — opted out of current, OPT_IN_TEST_CURRENT is "0")'
  assert_line '  -  PHPUnit  (skipped — opted out of current, OPT_IN_TEST_CURRENT is "0")'
  run _installs
  assert_output "1"
}

@test "fresh-current: a hard failure on the build still gates PHPUnit, as without the flag" {
  _build_shims
  _ci_yml
  run _fc_checks "SHIM_EXIT=1" --fresh-current
  [ "${status}" -eq 1 ]
  assert_line "  ✗  Composer lint (current build · 11.9.1 · PHP 8.3)"
  assert_line "  ⚠  PHP CodeSniffer (current build · 11.9.1 · PHP 8.3)  (warning — allowed to fail by default, as in CI; --strict makes this ✗)"
  assert_line "  ⚠  PHPStan (current build · 11.9.1 · PHP 8.3)  (warning — allowed to fail by default, as in CI; --strict makes this ✗)"
  assert_line "  -  PHPUnit  (skipped — preceding checks failed)"
}

# ---------------------------------------------------------------------------
# Variant phpstan (Step 9)
# ---------------------------------------------------------------------------
#
# Builds are made by hand with fake_build (helpers.bash): BUILD_* shims in
# the build's vendor/bin, linked back to the module, with a fresh stamp
# (installed core 11.9.1). php8.3 / php8.5 are PATH shims that print
# PHPBIN:<name>. `variants list` runs first so that the upstream scripts are
# cached and the stamp's script hashes match.

# fake_build after a sync, so the stamp's inputs are the files just written.
_fake_build() {
  ddev mutagen sync >/dev/null 2>&1 || true
  fake_build "$@"
}

# fake_build_setup plus the cached scripts.
_variant_setup() {
  fake_build_setup
  in_container_run "${MODULE}" "" variants list >/dev/null
}

# The build's module folder and the source module, in the container.
NM_FOLDER="${FAKE_BUILD}/next-major/${FAKE_MODULE}"
NM_SOURCE="/var/www/html/${FAKE_MODULE}"

@test "variants: a fresh opted-in build runs phpstan against it; unbuilt variants stay as they were" {
  _variant_setup
  _ci_yml '  OPT_IN_TEST_MAX_PHP: "1"' '  OPT_IN_TEST_NEXT_MINOR: "1"' '  OPT_IN_TEST_PREVIOUS_MAJOR: "1"'
  _fake_build next-minor
  run _fc_checks ""
  assert_success
  assert_output --partial "── PHPStan (next minor · 11.9.1 · PHP 8.3) ──"
  assert_output --partial "BUILD_PHPSTAN"
  assert_output --partial "PHPBIN:php8.3"
  assert_output --partial "PWD:${FAKE_BUILD}/next-minor/${FAKE_MODULE}"
  assert_output --partial "ARGS:analyse --autoload-file=${FAKE_BUILD}/next-minor/vendor/autoload.php"
  # The site's phpstan still runs on the site.
  assert_output --partial "SHIM_PHPSTAN"

  run _summary
  assert_line --index 3 "  ✓  PHPStan"
  assert_line --index 4 "  -  PHPStan (max PHP · ~11.0 · PHP 8.5)  (not built)"
  assert_line --index 5 "  -  PHPStan (previous major · ~10.0 · PHP 8.1)  (PHP 8.1 not in image)"
  assert_line --index 6 "  ✓  PHPStan (next minor · 11.9.1 · PHP 8.3)"
  assert_line "  ✓  PHPUnit (next minor · 11.9.1 · PHP 8.3)"
  assert_line "  -  PHPUnit (max PHP · ~11.0 · PHP 8.5)  (not built)"
  # A variant run is counted; the `-` lines aren't.
  assert_line "Result: passed  (3 skipped, 6 passed)"
}

@test "variants: stale, failed and missing builds are listed with the reason and not run" {
  _variant_setup
  _ci_yml '  OPT_IN_TEST_MAX_PHP: "1"' '  OPT_IN_TEST_NEXT_MINOR: "1"' '  OPT_IN_TEST_NEXT_MAJOR: "1"'
  _fake_build next-minor
  _fake_build max-php failed
  echo '{"name": "drupal/clean_module", "type": "drupal-module", "description": "x"}' > "${MODULE}/composer.json"
  ddev mutagen sync >/dev/null 2>&1 || true
  run _fc_checks ""
  assert_success
  refute_output --partial "BUILD_PHPSTAN"
  assert_line "  -  PHPStan (max PHP · ~11.0 · PHP 8.5)  (build failed — composer install failed; see 'ddev variants list')"
  # No terminal: the prompt acts as skip.
  assert_line "  -  PHPStan (next minor · 11.5.x-dev · PHP 8.3)  (stale build — composer.json changed; skipped — no terminal to ask on; --stale-builds=rebuild or --stale-builds=use runs it)"
  assert_line "  -  PHPStan (next major · main-dev · PHP 8.5)  (not built)"
  assert_line "Result: passed  (3 skipped, 4 passed)"
}

@test "variants: SKIP_PHPSTAN and CI's max PHP check stop an opted-in variant even when built" {
  _variant_setup
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"' '  SKIP_PHPSTAN: "1"'
  _fake_build next-minor
  run _fc_checks ""
  assert_success
  refute_output --partial "BUILD_PHPSTAN"
  assert_line "  -  PHPStan (next minor · 11.5.x-dev · PHP 8.3)  (skipped — SKIP_PHPSTAN)"

  # As GitLab's rules see job variables: on the variant's own job, only
  # that job is skipped; on phpstan:, which every variant job extends, the
  # site's and the variants' are.
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"' 'phpstan (next minor):' '  variables:' '    SKIP_PHPSTAN: "1"'
  run _fc_checks ""
  assert_success
  assert_line "  ✓  PHPStan"
  assert_line "  -  PHPStan (next minor · 11.5.x-dev · PHP 8.3)  (skipped — SKIP_PHPSTAN)"
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"' 'phpstan:' '  variables:' '    SKIP_PHPSTAN: "1"'
  run _fc_checks ""
  assert_success
  assert_line "  -  PHPStan  (skipped — SKIP_PHPSTAN)"
  assert_line "  -  PHPStan (next minor · 11.5.x-dev · PHP 8.3)  (skipped — SKIP_PHPSTAN)"
  # A variant job's '' beats phpstan:'s "1", as in GitLab.
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"' 'phpstan:' '  variables:' '    SKIP_PHPSTAN: "1"' \
    'phpstan (next minor):' '  variables:' "    SKIP_PHPSTAN: ''"
  run _fc_checks ""
  assert_success
  assert_line "  -  PHPStan  (skipped — SKIP_PHPSTAN)"
  assert_line "  ✓  PHPStan (next minor · 11.9.1 · PHP 8.3)"

  _ci_yml '  OPT_IN_TEST_MAX_PHP: "1"' "  CORE_PHP_MAX: '8.3'"
  _fake_build max-php
  run _fc_checks ""
  assert_success
  refute_output --partial "BUILD_PHPSTAN"
  assert_line "  -  PHPStan (max PHP · ~11.0 · PHP 8.3)  (not run in CI — CORE_PHP_MAX equals CORE_PHP_MIN (8.3))"
  # Naming it runs it anyway.
  run _fc_checks "" --variants=max-php
  assert_success
  assert_line "  ✓  PHPStan (max PHP · 11.9.1 · PHP 8.3)"
}

@test "variants: --no-variants and MODULE_DEVELOPER_VARIANTS=0 list built variants as not run; a flag beats the variable" {
  _variant_setup
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"' '  OPT_IN_TEST_NEXT_MAJOR: "1"'
  _fake_build next-minor
  run _fc_checks "" --no-variants
  assert_success
  refute_output --partial "BUILD_PHPSTAN"
  assert_line "  -  PHPStan (next minor · 11.5.x-dev · PHP 8.3)  (not run — --no-variants)"
  assert_line "  -  PHPStan (next major · main-dev · PHP 8.5)  (not run — --no-variants)"

  run _fc_checks "MODULE_DEVELOPER_VARIANTS=0"
  assert_success
  refute_output --partial "BUILD_PHPSTAN"
  assert_line "  -  PHPStan (next minor · 11.5.x-dev · PHP 8.3)  (not run — MODULE_DEVELOPER_VARIANTS is 0)"

  run _fc_checks "MODULE_DEVELOPER_VARIANTS=0" --variants
  assert_success
  assert_line "  ✓  PHPStan (next minor · 11.9.1 · PHP 8.3)"
  run _fc_checks "MODULE_DEVELOPER_VARIANTS=1" --no-variants
  assert_success
  assert_line "  -  PHPStan (next minor · 11.5.x-dev · PHP 8.3)  (not run — --no-variants)"
  # On by default.
  run _fc_checks "MODULE_DEVELOPER_VARIANTS=1"
  assert_success
  assert_line "  ✓  PHPStan (next minor · 11.9.1 · PHP 8.3)"
}

@test "variants: --variants=a,b also runs named built variants that aren't opted in" {
  _variant_setup
  _ci_yml '  OPT_IN_TEST_MAX_PHP: "1"'
  _fake_build next-minor
  _fake_build max-php
  run _fc_checks ""
  assert_success
  refute_output --partial "next minor"
  assert_line "  ✓  PHPStan (max PHP · 11.9.1 · PHP 8.5)"

  run _fc_checks "" "--variants=next-minor,next-major"
  assert_success
  assert_output --partial "Variants named in --variants but not opted into in .gitlab-ci.yml (CI doesn't run them): next-minor, next-major"
  run _summary
  assert_line --index 4 "  ✓  PHPStan (max PHP · 11.9.1 · PHP 8.5)"
  assert_line --index 5 "  ✓  PHPStan (next minor · 11.9.1 · PHP 8.3)"
  assert_line --index 6 "  -  PHPStan (next major · main-dev · PHP 8.5)  (not built)"

  # The variable takes the same list; the flag beats it.
  run _fc_checks "MODULE_DEVELOPER_VARIANTS=next-minor"
  assert_success
  assert_line "  ✓  PHPStan (next minor · 11.9.1 · PHP 8.3)"
  run _fc_checks "MODULE_DEVELOPER_VARIANTS=next-minor" --variants
  assert_success
  refute_output --partial "next minor"
  run _fc_checks "MODULE_DEVELOPER_VARIANTS=next-minor" --no-variants
  assert_success
  refute_output --partial "next minor"
  assert_line "  -  PHPStan (max PHP · ~11.0 · PHP 8.5)  (not run — --no-variants)"
}

@test "variants: an unknown name or current in --variants exits 2" {
  _ci_yml
  run _checks "" --variants=next-mayor
  [ "${status}" -eq 2 ]
  assert_output --partial "--variants: unknown variant 'next-mayor'. Variants: max-php, previous-minor, previous-major, next-minor, next-major, drupal-cms."
  refute_output --partial "SHIM_"
  run _checks "MODULE_DEVELOPER_VARIANTS=bogus"
  [ "${status}" -eq 2 ]
  assert_output --partial "unknown variant 'bogus'"
  run _checks "" "--variants=current"
  [ "${status}" -eq 2 ]
  assert_output --partial "--fresh-current"
}

@test "variants: allow_failure follows CI's phpstan rules, the variant job's key, then phpstan's; --strict doesn't apply" {
  _variant_setup
  _fake_build next-minor
  local base=$'variables:\n  SKIP_ESLINT: "1"\n  SKIP_STYLELINT: "1"\n  SKIP_CSPELL: "1"\n  OPT_IN_TEST_NEXT_MINOR: "1"\n'

  # The template default: a warning, also under --strict.
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"'
  run _fc_checks "SHIM_EXIT=1"
  assert_success
  assert_line "  ⚠  PHPStan (next minor · 11.9.1 · PHP 8.3)  (warning — allowed to fail by default, as in CI)"
  run _fc_checks "SHIM_EXIT=1" --strict
  assert_success
  assert_line "  ⚠  PHPStan (next minor · 11.9.1 · PHP 8.3)  (warning — allowed to fail by default, as in CI)"

  # A key on `phpstan:` reaches the variant job, which extends it.
  printf '%sphpstan:\n  allow_failure: false\n' "${base}" > "${MODULE}/.gitlab-ci.yml"
  run _fc_checks "SHIM_EXIT=1"
  [ "${status}" -eq 1 ]
  assert_line "  ✗  PHPStan (next minor · 11.9.1 · PHP 8.3)"
  # A variant ✗ is a hard failure, so it gates the site's PHPUnit.
  assert_line "  -  PHPUnit  (skipped — preceding checks failed)"

  # The variant job's own key beats phpstan's.
  printf '%sphpstan:\n  allow_failure: false\n"phpstan (next minor)":\n  allow_failure: true\n' "${base}" > "${MODULE}/.gitlab-ci.yml"
  run _fc_checks "SHIM_EXIT=1"
  assert_success
  assert_line "  ⚠  PHPStan (next minor · 11.9.1 · PHP 8.3)  (warning — allow_failure: true on the 'phpstan (next minor)' job)"

  # The rule's variables beat both keys.
  printf '%s  _PHPSTAN_ALLOW_FAILURE: "0"\n"phpstan (next minor)":\n  allow_failure: true\n' "${base}" > "${MODULE}/.gitlab-ci.yml"
  run _fc_checks "SHIM_EXIT=1"
  [ "${status}" -eq 1 ]
  assert_line "  ✗  PHPStan (next minor · 11.9.1 · PHP 8.3)"
  printf '%s  _ALL_VALIDATE_ALLOW_FAILURE: "1"\nphpstan:\n  allow_failure: false\n' "${base}" > "${MODULE}/.gitlab-ci.yml"
  run _fc_checks "SHIM_EXIT=1"
  assert_success
  assert_line "  ⚠  PHPStan (next minor · 11.9.1 · PHP 8.3)  (warning — allow_failure is set: _ALL_VALIDATE_ALLOW_FAILURE)"
}

@test "variants: a hard variant failure makes the exit code 1; a passing one leaves it 0" {
  _variant_setup
  _ci_yml '  OPT_IN_TEST_MAX_PHP: "1"' '  _PHPSTAN_ALLOW_FAILURE: "0"'
  _fake_build max-php
  run _fc_checks ""
  assert_success
  run _fc_checks "SHIM_EXIT=1"
  [ "${status}" -eq 1 ]
  assert_line "  ✗  PHPStan (max PHP · 11.9.1 · PHP 8.5)"
  # The variant's PHPUnit is gated like the site's.
  assert_line "  -  PHPUnit (max PHP · 11.9.1 · PHP 8.5)  (skipped — preceding checks failed)"
  assert_line "Result: FAILED  (1 failed, 0 warned, 5 skipped, 3 passed)"
}

# A submodule whose info.yml needs the rewrite, and one that already
# claims the next major.
_next_major_module() {
  mkdir -p "${MODULE}/modules/sub" "${MODULE}/modules/ok"
  printf "name: Sub\ntype: module\ncore_version_requirement: ^10\n" > "${MODULE}/modules/sub/sub.info.yml"
  printf "name: Ok\ntype: module\ncore_version_requirement: ^11 || ^12\n" > "${MODULE}/modules/ok/ok.info.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
}

# Assert that the next-major build is back to links and the source is untouched.
_assert_next_major_restored() {
  run ddev exec "test -L ${NM_FOLDER}/clean_module.info.yml && test -L ${NM_FOLDER}/modules && test ! -e ${FAKE_BUILD}/next-major/.module-developer/next-major-amend && echo RESTORED"
  assert_output "RESTORED"
  run ddev exec "grep -h core_version_requirement ${NM_SOURCE}/clean_module.info.yml ${NM_SOURCE}/modules/sub/sub.info.yml ${NM_SOURCE}/modules/ok/ok.info.yml"
  assert_output $'core_version_requirement: ^10 || ^11\ncore_version_requirement: ^10\ncore_version_requirement: ^11 || ^12'
}

@test "next major: phpstan sees patched info.yml copies; the source is unchanged and the links come back" {
  _variant_setup
  _next_major_module
  _ci_yml '  OPT_IN_TEST_NEXT_MAJOR: "1"'
  _fake_build next-major
  run _fc_checks "SHIM_SHOW_INFO=1"
  assert_success
  assert_output --partial "Next major: core_version_requirement set to ^12, as CI does, in clean_module.info.yml, modules/sub/sub.info.yml (copies in the build; the module is unchanged)"
  assert_line "INFO:clean_module.info.yml:build:core_version_requirement: ^12"
  assert_line "INFO:modules/sub/sub.info.yml:build:core_version_requirement: ^12"
  # Already ^12: left alone, still the live file.
  assert_line "INFO:modules/ok/ok.info.yml:live:core_version_requirement: ^11 || ^12"
  assert_line "  ✓  PHPStan (next major · 11.9.1 · PHP 8.5)"
  _assert_next_major_restored
}

@test "next major: the links are restored when phpstan fails, and through ddev variants run" {
  _variant_setup
  _next_major_module
  _ci_yml '  OPT_IN_TEST_NEXT_MAJOR: "1"'
  _fake_build next-major
  run _fc_checks "SHIM_EXIT=1 SHIM_SHOW_INFO=1"
  assert_success
  assert_line "INFO:clean_module.info.yml:build:core_version_requirement: ^12"
  assert_line "  ⚠  PHPStan (next major · 11.9.1 · PHP 8.5)  (warning — allowed to fail by default, as in CI)"
  _assert_next_major_restored

  run in_container_run "${MODULE}" "SHIM_EXIT=3 SHIM_SHOW_INFO=1" variants run next-major phpstan
  [ "${status}" -eq 3 ]
  assert_line "INFO:modules/sub/sub.info.yml:build:core_version_requirement: ^12"
  _assert_next_major_restored

  # Other variants aren't rewritten.
  _fake_build next-minor
  run in_container_run "${MODULE}" "SHIM_SHOW_INFO=1" variants run next-minor phpstan
  assert_success
  refute_output --partial "Next major:"
  assert_line "INFO:clean_module.info.yml:live:core_version_requirement: ^10 || ^11"
}

@test "next major: a run killed before it could restore is undone by the next run" {
  _variant_setup
  _next_major_module
  _ci_yml '  OPT_IN_TEST_NEXT_MAJOR: "1"'
  _fake_build next-major
  run in_container_run "${MODULE}" "SHIM_KILL_PARENT=1" variants run next-major phpstan
  assert_failure
  # Left patched: the journal is there and the info.yml is a copy.
  run ddev exec "test -f ${FAKE_BUILD}/next-major/.module-developer/next-major-amend && test ! -L ${NM_FOLDER}/clean_module.info.yml && echo LEFT"
  assert_output "LEFT"
  run ddev exec "grep -h core_version_requirement ${NM_SOURCE}/clean_module.info.yml"
  assert_output "core_version_requirement: ^10 || ^11"

  run in_container_run "${MODULE}" "SHIM_SHOW_INFO=1" variants run next-major phpstan
  assert_success
  assert_line "INFO:clean_module.info.yml:build:core_version_requirement: ^12"
  _assert_next_major_restored
}

# ---------------------------------------------------------------------------
# Variant PHPUnit: per-build databases, allow_failure, the gate, not-run
# lines and next major's rewrites
# ---------------------------------------------------------------------------
#
# The test project's db server is DDEV's default, so the per-build databases
# are real ones; the root password is DDEV's.

_sql() {
  ddev exec "mysql --no-defaults -h db -u root --password=root -N -B --raw -e \"$1\""
}

# The build databases on the server, one per line, sorted.
_build_dbs() {
  _sql "SELECT schema_name FROM information_schema.schemata WHERE schema_name LIKE 'variant%' ORDER BY 1"
}

_drop_build_dbs() {
  local d
  for d in $(_build_dbs); do _sql "DROP DATABASE \\\`${d}\\\`" >/dev/null; done
}

@test "variant phpunit: runs Unit and Kernel tests against a database of its own; the summary order is unchanged" {
  _variant_setup
  _drop_build_dbs
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"' '  OPT_IN_TEST_PREVIOUS_MINOR: "1"' '  OPT_IN_TEST_MAX_PHP: "1"'
  _fake_build next-minor
  _fake_build previous-minor
  # The developer's SIMPLETEST_DB is for the site only.
  run _fc_checks "SIMPLETEST_DB=mysql://dev:dev@db/devdb"
  assert_success
  assert_output --partial "── PHPUnit (next minor · 11.9.1 · PHP 8.3) ──"
  assert_output --partial "BUILD_PHPUNIT"
  assert_output --partial "PWD:${FAKE_BUILD}/next-minor"
  assert_output --partial "SIMPLETEST_DB:mysql://db:db@db/variant_clean_module__next_minor"
  assert_output --partial "SIMPLETEST_DB:mysql://db:db@db/variant_clean_module__previous_minor"
  assert_output --partial "SIMPLETEST_BASE_URL:unset"
  # (The phpstan shim prints the environment it got too, so look at the
  # phpunit runs only.)
  printf '%s\n' "${output}" | sed -n '/^── PHPUnit (/,/^── [^P]/p' | grep -q 'SIMPLETEST_DB:mysql://db:db@db/variant_clean_module__next_minor'
  ! printf '%s\n' "${output}" | sed -n '/^── PHPUnit (/,/^── [^P]/p' | grep -q 'devdb'
  assert_output --regexp "Testing the next-minor build with the (MariaDB|MySQL) [0-9.]+ database variant_clean_module__next_minor"

  run _summary
  assert_line --index 3 "  ✓  PHPStan"
  assert_line --index 4 "  -  PHPStan (max PHP · ~11.0 · PHP 8.5)  (not built)"
  assert_line --index 5 "  ✓  PHPStan (next minor · 11.9.1 · PHP 8.3)"
  assert_line --index 6 "  -  ESLint  (skipped — SKIP_ESLINT)"
  assert_line --index 9 "  ✓  PHPUnit"
  assert_line --index 10 "  -  PHPUnit (max PHP · ~11.0 · PHP 8.5)  (not built)"
  assert_line --index 11 "  ✓  PHPUnit (previous minor · 11.9.1 · PHP 8.3)"
  assert_line --index 12 "  ✓  PHPUnit (next minor · 11.9.1 · PHP 8.3)"
  assert_line "Result: passed  (3 skipped, 7 passed)"

  # Created as root, granted to db; nothing else.
  run _build_dbs
  assert_output $'variant_clean_module__next_minor\nvariant_clean_module__previous_minor'
  run _sql "SHOW GRANTS FOR db@'%'"
  assert_output --partial 'variant\_clean\_module\_\_next\_minor'

  # The environment warnings name the builds that used the db server.
  run _fc_checks ""
  assert_output --regexp "  ⚠  Database (MariaDB|MySQL) [0-9.]+ for the previous minor and next minor builds; CI uses MySQL 8 \(_TARGET_DB_TYPE, _TARGET_DB_VERSION\)"
  _drop_build_dbs
}

@test "variant phpunit: _TARGET_DB_TYPE sqlite (top-level or on the phpunit job) uses SQLite in the build" {
  _variant_setup
  _drop_build_dbs
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"' '  _TARGET_DB_TYPE: sqlite'
  _fake_build next-minor
  run _fc_checks ""
  assert_success
  assert_output --partial "SIMPLETEST_DB:sqlite://localhost//var/lib/module-developer/clean_module/next-minor/web/sites/default/files/db.sqlite"
  assert_output --partial "Testing the next-minor build with the SQLite (/var/lib/module-developer/clean_module/next-minor/web/sites/default/files/db.sqlite), as _TARGET_DB_TYPE is sqlite"
  refute_output --partial "for the next minor build"
  run _build_dbs
  assert_output ""

  printf '%s\n' 'variables:' '  SKIP_ESLINT: "1"' '  SKIP_STYLELINT: "1"' '  SKIP_CSPELL: "1"' '  OPT_IN_TEST_NEXT_MINOR: "1"' \
    "'phpunit (next minor)':" '  variables:' '    _TARGET_DB_TYPE: sqlite' > "${MODULE}/.gitlab-ci.yml"
  _fake_build next-minor
  run _fc_checks ""
  assert_success
  assert_output --partial "SIMPLETEST_DB:sqlite://localhost//var/lib/module-developer/clean_module/next-minor/web/sites/default/files/db.sqlite"
  run _build_dbs
  assert_output ""
}

@test "variant phpunit: --fresh-current and 'variants run current phpunit' use current's own database" {
  _build_shims
  _drop_build_dbs
  _ci_yml
  run _fc_checks "" --fresh-current
  assert_success
  assert_output --partial "database variant_clean_module__current (SIMPLETEST_DB=mysql://db:db@db/variant_clean_module__current)"
  assert_output --regexp "  ⚠  Database (MariaDB|MySQL) [0-9.]+ for the current build; CI uses MySQL 8 \(_TARGET_DB_TYPE, _TARGET_DB_VERSION\)"
  refute_output --partial "SQLite in the current build"
  refute_output --partial " here; CI uses MySQL"
  run in_container_run "${MODULE}" "" variants run current phpunit
  assert_success
  assert_output --partial "(SIMPLETEST_DB=mysql://db:db@db/variant_clean_module__current)"
  run _build_dbs
  assert_output "variant_clean_module__current"
  _drop_build_dbs
}

@test "variant phpunit: allow_failure is CI's per job; phpunit:'s key reaches only previous minor and major; --strict and the alias don't apply" {
  _variant_setup
  _ci_yml '  OPT_IN_TEST_MAX_PHP: "1"' '  OPT_IN_TEST_PREVIOUS_MINOR: "1"' '  OPT_IN_TEST_NEXT_MINOR: "1"' '  OPT_IN_TEST_NEXT_MAJOR: "1"' '  SKIP_PHPSTAN: "1"'
  for v in max-php previous-minor next-minor next-major; do _fake_build "${v}"; done
  local opts=$'variables:\n  SKIP_ESLINT: "1"\n  SKIP_STYLELINT: "1"\n  SKIP_CSPELL: "1"\n  SKIP_PHPSTAN: "1"\n  OPT_IN_TEST_MAX_PHP: "1"\n  OPT_IN_TEST_PREVIOUS_MINOR: "1"\n  OPT_IN_TEST_NEXT_MINOR: "1"\n  OPT_IN_TEST_NEXT_MAJOR: "1"\n'

  # The template defaults: true for max PHP, next minor and next major; false
  # for previous minor. --strict changes nothing.
  run _fc_checks "SHIM_EXIT=1"
  [ "${status}" -eq 1 ]
  assert_line "  ⚠  PHPUnit (max PHP · 11.9.1 · PHP 8.5)  (warning — allowed to fail by default, as in CI)"
  assert_line "  ✗  PHPUnit (previous minor · 11.9.1 · PHP 8.3)"
  assert_line "  ⚠  PHPUnit (next minor · 11.9.1 · PHP 8.3)  (warning — allowed to fail by default, as in CI)"
  assert_line "  ⚠  PHPUnit (next major · 11.9.1 · PHP 8.5)  (warning — allowed to fail by default, as in CI)"
  run _fc_checks "SHIM_EXIT=1" --strict
  [ "${status}" -eq 1 ]
  assert_line "  ⚠  PHPUnit (next minor · 11.9.1 · PHP 8.3)  (warning — allowed to fail by default, as in CI)"
  assert_line "  ✗  PHPUnit (previous minor · 11.9.1 · PHP 8.3)"

  # A key on phpunit: reaches previous minor (it extends phpunit and sets
  # none), not the jobs that set their own.
  printf '%sphpunit:\n  allow_failure: true\n' "${opts}" > "${MODULE}/.gitlab-ci.yml"
  run _fc_checks "SHIM_EXIT=1"
  assert_success
  assert_line "  ⚠  PHPUnit (previous minor · 11.9.1 · PHP 8.3)  (warning — allow_failure: true on the 'phpunit' job)"
  assert_line "  ⚠  PHPUnit (max PHP · 11.9.1 · PHP 8.5)  (warning — allowed to fail by default, as in CI)"
  printf '%sphpunit:\n  allow_failure: false\n' "${opts}" > "${MODULE}/.gitlab-ci.yml"
  run _fc_checks "SHIM_EXIT=1"
  [ "${status}" -eq 1 ]
  assert_line "  ⚠  PHPUnit (max PHP · 11.9.1 · PHP 8.5)  (warning — allowed to fail by default, as in CI)"

  # The variant job's own key wins, in both directions.
  printf "%s'phpunit (next minor)':\n  allow_failure: false\n'phpunit (previous minor)':\n  allow_failure: true\n" "${opts}" > "${MODULE}/.gitlab-ci.yml"
  run _fc_checks "SHIM_EXIT=1"
  [ "${status}" -eq 1 ]
  assert_line "  ✗  PHPUnit (next minor · 11.9.1 · PHP 8.3)"
  assert_line "  ⚠  PHPUnit (previous minor · 11.9.1 · PHP 8.3)  (warning — allow_failure: true on the 'phpunit (previous minor)' job)"

  # _PHPUNIT_ALLOW_FAILURE isn't a CI variable: it doesn't reach variants.
  printf '%s  _PHPUNIT_ALLOW_FAILURE: "1"\n' "${opts}" > "${MODULE}/.gitlab-ci.yml"
  run _fc_checks "SHIM_EXIT=1"
  [ "${status}" -eq 1 ]
  assert_line "  ✗  PHPUnit (previous minor · 11.9.1 · PHP 8.3)"
  _drop_build_dbs
}

@test "variant phpunit: skipped after a hard failure, as the site's is" {
  _variant_setup
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"'
  _fake_build next-minor
  make_shim vendor/bin/parallel-lint SHIM_PARALLEL_LINT 1
  run _fc_checks ""
  [ "${status}" -eq 1 ]
  assert_line "  ✗  Composer lint"
  assert_line "  -  PHPUnit  (skipped — preceding checks failed)"
  assert_line "  -  PHPUnit (next minor · 11.9.1 · PHP 8.3)  (skipped — preceding checks failed)"
  refute_output --partial "BUILD_PHPUNIT"
}

@test "variant phpunit: Functional tests run; a line per variant for the FunctionalJavascript classes without a WebDriver" {
  _variant_setup
  _js_tests
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"' '  OPT_IN_TEST_PREVIOUS_MINOR: "1"'
  _fake_build next-minor
  _fake_build previous-minor
  run _fc_checks ""
  assert_success
  run _summary
  assert_line --index 8 "  ✓  PHPUnit"
  assert_line --index 9 "  ✓  PHPUnit (previous minor · 11.9.1 · PHP 8.3)"
  assert_line --index 10 "  -  PHPUnit FunctionalJavascript (previous minor)  (not run — 1 test classes need Selenium: 'ddev add-on get ddev/ddev-selenium-standalone-chrome && ddev restart'; see TROUBLESHOOTING.md)"
  assert_line --index 11 "  ✓  PHPUnit (next minor · 11.9.1 · PHP 8.3)"
  assert_line --index 12 "  -  PHPUnit FunctionalJavascript (next minor)  (not run — 1 test classes need Selenium: 'ddev add-on get ddev/ddev-selenium-standalone-chrome && ddev restart'; see TROUBLESHOOTING.md)"

  # When CI's --types leaves FunctionalJavascript out (next minor's phpunit
  # job here), CI doesn't run them either, so there is no line for it.
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"' '  OPT_IN_TEST_PREVIOUS_MINOR: "1"' \
    'phpunit (next minor):' '  variables:' '    _RUNTESTS_EXTRA: "--types PHPUnit-Unit,PHPUnit-Functional"'
  run _fc_checks ""
  assert_success
  assert_output --partial "  -  PHPUnit FunctionalJavascript (previous minor)  (not run"
  refute_output --partial "  -  PHPUnit FunctionalJavascript (next minor)"
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"' '  OPT_IN_TEST_PREVIOUS_MINOR: "1"'

  # A WebDriver that doesn't answer is named.
  run _fc_checks "$(_mink 1)"
  assert_success
  assert_output --partial "  -  PHPUnit FunctionalJavascript (next minor)  (not run — 1 test classes need a WebDriver; the one at http://127.0.0.1:1/wd/hub (MINK_DRIVER_ARGS_WEBDRIVER) isn't answering; see TROUBLESHOOTING.md)"

  # With one that answers, nothing is left out.
  _fake_webdriver
  run _fc_checks "$(_mink "${WD_PORT}")"
  assert_success
  refute_output --partial "PHPUnit FunctionalJavascript"
  run _summary
  assert_line --index 10 "  ✓  PHPUnit (next minor · 11.9.1 · PHP 8.3)"
  _drop_build_dbs
}

@test "env warnings: the browser FunctionalJavascript tests used, against CI's selenium image" {
  _variant_setup
  _js_tests
  _upstream_main
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"' '  OPT_IN_TEST_PREVIOUS_MINOR: "1"'
  _fake_build next-minor
  _fake_build previous-minor
  _fake_webdriver

  # Another major version: one line for the site and both builds.
  _wd_status chromium 155.0
  run _fc_checks "$(_mink "${WD_PORT}")"
  assert_success
  assert_line "  ⚠  Browser Chromium 155.0 for the site and the previous minor and next minor builds (the WebDriver at http://127.0.0.1:${WD_PORT}/wd/hub); CI uses Chrome 127.0 (selenium/standalone-chrome:127.0)"
  assert_output --partial "Local results may differ from CI."

  # The same major version: Chromium and Chrome match.
  _wd_status chromium 127.0
  run _fc_checks "$(_mink "${WD_PORT}")"
  assert_success
  refute_output --partial "Browser"

  # Core up to 11.0 uses CI's legacy chromedriver image, which isn't pinned.
  ddev exec "mkdir -p ${FAKE_BUILD}/next-minor/web/core/lib && printf '%s\n' '<?php' 'class Drupal {' \"  const VERSION = '11.0.9';\" '}' > ${FAKE_BUILD}/next-minor/web/core/lib/Drupal.php"
  run _fc_checks "$(_mink "${WD_PORT}")"
  assert_success
  assert_line "  -  Browser for the next minor build not compared with CI  (Chromium 127.0 here; CI's image, registry.gitlab.com/drupal-infrastructure/drupalci/drupalci-environments/webdriver-chromedriver:production, isn't pinned to a version)"
  refute_output --partial "  ⚠  Browser"

  # A WebDriver that doesn't report its version.
  _wd_status
  run _fc_checks "$(_mink "${WD_PORT}")"
  assert_success
  assert_line "  -  Browser not compared with CI  (the WebDriver at http://127.0.0.1:${WD_PORT}/wd/hub doesn't report its version)"

  # No FunctionalJavascript tests ran (CI's --types leaves them out): no line.
  _wd_status chromium 155.0
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"' '  OPT_IN_TEST_PREVIOUS_MINOR: "1"' \
    'phpunit:' '  variables:' '    _RUNTESTS_EXTRA: "--types PHPUnit-Unit,PHPUnit-Functional"'
  run _fc_checks "$(_mink "${WD_PORT}")"
  assert_success
  refute_output --partial "Browser"
  _drop_build_dbs
}

@test "variant phpunit: a WebDriver that stops answering during a run is named, in the run and in checks" {
  _variant_setup
  _js_tests
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"' '  OPT_IN_TEST_PREVIOUS_MINOR: "1"'
  _fake_build next-minor
  _fake_build previous-minor
  _fake_webdriver
  # The build's phpunit stops the WebDriver, as an OOM kill of the Selenium
  # container would, and exits HOOK_EXIT.
  ddev exec "printf '%s\n' '[ \"\$1\" = phpunit ] || exit 0' '[ ! -f /tmp/md-fake-wd.pid ] || kill \$(cat /tmp/md-fake-wd.pid) 2>/dev/null; sleep 0.5' 'exit \${HOOK_EXIT:-0}' > /tmp/md-hook.sh"
  local hint="The WebDriver at http://127.0.0.1:${WD_PORT}/wd/hub stopped answering during the run"

  # A run that fails says so; one that passes doesn't.
  run in_container_run "${MODULE}" "$(_mink "${WD_PORT}") SHIM_HOOK=/tmp/md-hook.sh HOOK_EXIT=1" variants run next-minor phpunit
  assert_failure 1
  assert_output --partial "${hint}"
  assert_output --partial "\"FunctionalJavascript tests crash or crawl\" in TROUBLESHOOTING.md"
  _fake_webdriver
  run in_container_run "${MODULE}" "$(_mink "${WD_PORT}") SHIM_HOOK=/tmp/md-hook.sh" variants run next-minor phpunit
  assert_success
  refute_output --partial "${hint}"

  # checks: a line after the run's own, and the next build's FunctionalJavascript
  # tests are left out as for a WebDriver that doesn't answer.
  _fake_webdriver
  run _fc_checks "$(_mink "${WD_PORT}") SHIM_HOOK=/tmp/md-hook.sh HOOK_EXIT=1"
  assert_failure 1
  assert_output --partial "${hint}"
  run _summary
  assert_line "  -  The WebDriver stopped answering during PHPUnit (previous minor · 11.9.1 · PHP 8.3)  (http://127.0.0.1:${WD_PORT}/wd/hub; FunctionalJavascript tests may have failed for that reason; see TROUBLESHOOTING.md, \"FunctionalJavascript tests crash or crawl\")"
  assert_line "  -  PHPUnit FunctionalJavascript (next minor)  (not run — 1 test classes need a WebDriver; the one at http://127.0.0.1:${WD_PORT}/wd/hub (MINK_DRIVER_ARGS_WEBDRIVER) isn't answering; see TROUBLESHOOTING.md)"
  ddev exec "rm -f /tmp/md-hook.sh"
  _drop_build_dbs
}

# ---------------------------------------------------------------------------
# Variant PHPUnit: the build's server and the browser
# ---------------------------------------------------------------------------

# A Unit, two Functional and a FunctionalJavascript class in the module.
_js_tests() {
  mkdir -p "${MODULE}/tests/src/Unit" "${MODULE}/tests/src/Functional" "${MODULE}/tests/src/FunctionalJavascript"
  printf '<?php\nclass AUnitTest {}\n' > "${MODULE}/tests/src/Unit/AUnitTest.php"
  printf '<?php\nclass AFunctionalTest {}\n' > "${MODULE}/tests/src/Functional/AFunctionalTest.php"
  printf '<?php\nclass BFunctionalTest {}\n' > "${MODULE}/tests/src/Functional/BFunctionalTest.php"
  printf '<?php\nclass AJsTest {}\n' > "${MODULE}/tests/src/FunctionalJavascript/AJsTest.php"
}

# The env assignment for a MINK_DRIVER_ARGS_WEBDRIVER like the Selenium
# add-on's, with its WebDriver on 127.0.0.1:<port>.
_mink() {
  printf "MINK_DRIVER_ARGS_WEBDRIVER='[\"chrome\", {\"browserName\":\"chrome\",\"goog:chromeOptions\":{\"args\":[\"--addon-flag\"]}}, \"http://127.0.0.1:%s/wd/hub\"]'" "$1"
}

# A stand-in WebDriver in the web container that answers every request, on
# WD_PORT, until the test's teardown (_cleanup stops it). Its /status is
# /tmp/md-fake-wd-status.json when that exists (_wd_status), else "1".
WD_PORT=24444
_fake_webdriver() {
  ddev exec "echo '<?php if (str_ends_with(parse_url(\$_SERVER[\"REQUEST_URI\"], PHP_URL_PATH), \"/status\") && is_file(\"/tmp/md-fake-wd-status.json\")) { readfile(\"/tmp/md-fake-wd-status.json\"); } else { echo 1; }' > /tmp/md-fake-wd.php
    nohup setsid php -S 127.0.0.1:${WD_PORT} /tmp/md-fake-wd.php >/dev/null 2>&1 </dev/null & echo \$! > /tmp/md-fake-wd.pid
    for _ in \$(seq 50); do curl -sf -o /dev/null http://127.0.0.1:${WD_PORT}/wd/hub/status && exit 0; sleep 0.1; done; exit 1"
}

# Make the fake WebDriver's /status that of a Selenium server offering
# <browser binary> <version> (chromium 155.0), or nothing (no version).
_wd_status() {
  if [ "$#" -eq 0 ]; then
    ddev exec "rm -f /tmp/md-fake-wd-status.json"
    return
  fi
  ddev exec "printf '%s' '{\"value\":{\"ready\":true,\"message\":\"Selenium Grid ready.\",\"nodes\":[{\"slots\":[{\"stereotype\":{\"browserName\":\"chrome\",\"browserVersion\":\"$2\",\"goog:chromeOptions\":{\"binary\":\"/usr/bin/$1\"}}}]}]}}' > /tmp/md-fake-wd-status.json"
}

# Publish the fixture main.yml (its browser services) for default-ref.
_upstream_main() {
  cp "${DIR}/tests/testdata/upstream/main.yml" \
    "${TESTDIR}/${UPSTREAM_DIR}/project/gitlab_templates/-/raw/default-ref/includes/include.drupalci.main.yml"
}

# Give <variant>'s fake build a core phpunit.xml.dist, so that phpunit makes
# its own config (printed by the shim as CONFIG:file …).
_core_config() {
  ddev exec "echo '<phpunit bootstrap=\"tests/bootstrap.php\"><testsuites><testsuite name=\"unit\"/></testsuites></phpunit>' > ${FAKE_BUILD}/$1/web/core/phpunit.xml.dist"
}

# The port of the build server a run used (from its SIMPLETEST_BASE_URL line).
_server_port() {
  printf '%s\n' "${output}" | sed -nE 's#^SIMPLETEST_BASE_URL:http://web:([0-9]+)/web$#\1#p' | head -n 1
}

# Prints "GONE" when nothing listens on <port> and no server process has it.
_server_gone() {
  ddev exec "sleep 0.5; if curl -s -o /dev/null --max-time 2 http://127.0.0.1:$1/; then echo LISTENING; elif pgrep -f '0[.]0[.]0[.]0:$1 ' >/dev/null; then echo RUNNING; else echo GONE; fi"
}

@test "variant phpunit: the build is served on its own PHP and a free port, under /web as in CI, for the run only" {
  _variant_setup
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"' '  OPT_IN_TEST_MAX_PHP: "1"'
  _fake_build next-minor
  _fake_build max-php
  # The developer's (or the Selenium add-on's) settings are for the site.
  run in_container_run "${MODULE}" "SIMPLETEST_BASE_URL=http://site BROWSERTEST_OUTPUT_BASE_URL=https://site.ddev.site" variants run next-minor phpunit
  assert_success
  assert_output --regexp "Serving the build at http://web:[0-9]+/web with PHP's built-in server \(php8\.3, 4 workers\)\."
  assert_line --regexp '^SIMPLETEST_BASE_URL:http://web:(2[0-9]{4})/web$'
  assert_line "SERVED:SERVED_BY:php8.3 SCRIPT_NAME:/web/index.php"
  # As Apache: /web is redirected to /web/, and what is outside it is a 404
  # page (Chrome shows its own page, of another origin, for an empty one).
  assert_line --regexp '^SERVED_NOSLASH:301 http://web:[0-9]+/web/$'
  assert_line --regexp '^SERVED_OUTSIDE:Not Found.* 404$'
  assert_line "BROWSERTEST_OUTPUT_DIRECTORY:${FAKE_BUILD}/next-minor/web/sites/simpletest/browser_output"
  assert_line "BROWSERTEST_OUTPUT_BASE_URL:unset"
  port="$(_server_port)"
  [ -n "${port}" ]
  run _server_gone "${port}"
  assert_output "GONE"
  # Its log is kept in the build; the run's temporary one is gone.
  run ddev exec "ls -A ${FAKE_BUILD}/next-minor/.module-developer/ | grep php-server"
  assert_output "php-server.log"

  # Max PHP's is PHP 8.5's, and PHP_CLI_SERVER_WORKERS sets the workers.
  run in_container_run "${MODULE}" "PHP_CLI_SERVER_WORKERS=2" variants run max-php phpunit
  assert_success
  assert_output --partial "(php8.5, 2 workers)"
  assert_line "SERVED:SERVED_BY:php8.5 SCRIPT_NAME:/web/index.php"

  # A failing run stops it too, and passes on phpunit's exit code.
  run in_container_run "${MODULE}" "SHIM_EXIT=3" variants run next-minor phpunit
  [ "${status}" -eq 3 ]
  run _server_gone "$(_server_port)"
  assert_output "GONE"

  # And so does checks.
  run _fc_checks ""
  assert_success
  assert_line "SERVED:SERVED_BY:php8.3 SCRIPT_NAME:/web/index.php"
  assert_line "SERVED:SERVED_BY:php8.5 SCRIPT_NAME:/web/index.php"
  _drop_build_dbs
}

@test "variant phpunit: two runs at once get a server each" {
  _variant_setup
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"'
  _fake_build next-minor
  run ddev exec "cd /var/www/html/${MODULE}; export BASH_ENV= PATH=${FAKE_SHIMS}:\$PATH MODULE_DEVELOPER_TEMPLATES_BASE_URL=${FAKE_BASE_URL} SHIM_SLEEP=3
    bash /var/www/html/.ddev/commands/web/variants run next-minor phpunit > /tmp/md-a.out 2>&1 & a=\$!
    bash /var/www/html/.ddev/commands/web/variants run next-minor phpunit > /tmp/md-b.out 2>&1 & b=\$!
    wait \$a; echo A=\$?; wait \$b; echo B=\$?; grep -h '^SERVED:\|^SIMPLETEST_BASE_URL:' /tmp/md-a.out /tmp/md-b.out; rm -f /tmp/md-a.out /tmp/md-b.out"
  assert_success
  assert_line "A=0"
  assert_line "B=0"
  [ "$(printf '%s\n' "${output}" | grep -c '^SERVED:SERVED_BY:php8.3 ')" -eq 2 ]
  [ "$(printf '%s\n' "${output}" | grep '^SIMPLETEST_BASE_URL:' | sort -u | wc -l)" -eq 2 ]
  _drop_build_dbs
}

@test "variant phpunit: the server is stopped on INT, and when the run is killed outright" {
  _variant_setup
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"'
  _fake_build next-minor
  # INT to the run's process group, as Ctrl-C in a terminal sends it (job
  # control gives the background run a group of its own, without SIGINT
  # ignored).
  run ddev exec "cd /var/www/html/${MODULE}; set -m; export BASH_ENV= PATH=${FAKE_SHIMS}:\$PATH MODULE_DEVELOPER_TEMPLATES_BASE_URL=${FAKE_BASE_URL} SHIM_SLEEP=30
    bash /var/www/html/.ddev/commands/web/variants run next-minor phpunit > /tmp/md-int.out 2>&1 & p=\$!
    for _ in \$(seq 100); do grep -q SHIM_SLEEPING /tmp/md-int.out && break; sleep 0.1; done
    kill -INT -- -\$p; rc=0; wait \$p || rc=\$?; echo RC=\$rc; cat /tmp/md-int.out; rm -f /tmp/md-int.out"
  assert_line "RC=130"
  port="$(_server_port)"
  [ -n "${port}" ]
  run _server_gone "${port}"
  assert_output "GONE"

  # Killed outright (SIGKILL: no trap runs), the kernel stops the server
  # (setpriv --pdeathsig).
  run in_container_run "${MODULE}" "SHIM_KILL_PARENT=1" variants run next-minor phpunit
  assert_failure
  port="$(_server_port)"
  [ -n "${port}" ]
  run _server_gone "${port}"
  assert_output "GONE"
  _drop_build_dbs
}

@test "variant phpunit: FunctionalJavascript runs only when a WebDriver answers, with CI's browser options" {
  _variant_setup
  _js_tests
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"'
  _fake_build next-minor
  _core_config next-minor
  local js="${FAKE_BUILD}/next-minor/${FAKE_MODULE}/tests/src/FunctionalJavascript"

  # No WebDriver: the FunctionalJavascript directory is excluded, and said so.
  run in_container_run "${MODULE}" "" variants run next-minor phpunit
  assert_success
  assert_output --partial "<exclude>${js}</exclude>"
  assert_output --partial "Not run against a build: 1 FunctionalJavascript test classes (they need Selenium: 'ddev add-on get ddev/ddev-selenium-standalone-chrome && ddev restart'; see TROUBLESHOOTING.md in ddev-module-developer)."
  refute_output --partial "FunctionalJavascript tests use"

  # A WebDriver: everything runs, with CI's options (core 11.1 and later)
  # sent to the local WebDriver's URL.
  _fake_webdriver
  run in_container_run "${MODULE}" "$(_mink "${WD_PORT}")" variants run next-minor phpunit
  assert_success
  refute_output --partial "<exclude>"
  refute_output --partial "Not run against a build"
  assert_output --partial "FunctionalJavascript tests use the WebDriver at http://127.0.0.1:${WD_PORT}/wd/hub"
  assert_line "MINK_DRIVER_ARGS_WEBDRIVER:[\"chrome\",{\"browserName\":\"chrome\",\"goog:chromeOptions\":{\"w3c\":true,\"args\":[\"--no-sandbox\",\"--ignore-certificate-errors\",\"--allow-insecure-localhost\",\"--headless\",\"--dns-prefetch-disable\"]}},\"http://127.0.0.1:${WD_PORT}/wd/hub\"]"

  # Core up to 11.0: CI's legacy options.
  ddev exec "mkdir -p ${FAKE_BUILD}/next-minor/web/core/lib && printf '%s\n' '<?php' 'class Drupal {' \"  const VERSION = '11.0.9';\" '}' > ${FAKE_BUILD}/next-minor/web/core/lib/Drupal.php"
  run in_container_run "${MODULE}" "$(_mink "${WD_PORT}")" variants run next-minor phpunit
  assert_success
  assert_line "MINK_DRIVER_ARGS_WEBDRIVER:[\"chrome\",{\"browserName\":\"chrome\",\"goog:chromeOptions\":{\"args\":[\"--disable-dev-shm-usage\",\"--disable-gpu\",\"--headless\",\"--dns-prefetch-disable\"]}},\"http://127.0.0.1:${WD_PORT}/wd/hub\"]"

  # The module's own MINK_DRIVER_ARGS_WEBDRIVER replaces CI's, as in CI; the
  # URL is still the local WebDriver's.
  printf '%s\n' 'variables:' '  SKIP_ESLINT: "1"' '  OPT_IN_TEST_NEXT_MINOR: "1"' "phpunit:" '  variables:' \
    "    MINK_DRIVER_ARGS_WEBDRIVER: '[\"chrome\", {\"goog:chromeOptions\":{\"args\":[\"--module-flag\"]}}, \"http://selenium:4444\"]'" > "${MODULE}/.gitlab-ci.yml"
  _fake_build next-minor
  _core_config next-minor
  run in_container_run "${MODULE}" "$(_mink "${WD_PORT}")" variants run next-minor phpunit
  assert_success
  assert_line "MINK_DRIVER_ARGS_WEBDRIVER:[\"chrome\",{\"goog:chromeOptions\":{\"args\":[\"--module-flag\"]}},\"http://127.0.0.1:${WD_PORT}/wd/hub\"]"

  # Only FunctionalJavascript tests, and no WebDriver: nothing runs.
  rm -rf "${MODULE}/tests/src/Unit" "${MODULE}/tests/src/Functional"
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "${MODULE}" "" variants run next-minor phpunit
  assert_success
  assert_output --partial "There are no other tests to run."
  refute_output --partial "BUILD_PHPUNIT"
  _drop_build_dbs
}

# A next-major build whose web root has the projects of a lenient allow list.
_lenient_build() {
  ddev exec "set -e; C=${FAKE_BUILD}/next-major/web/modules/contrib
    mkdir -p \$C/dep_mod/modules/dep_mod_extra \$C/dep_mod/tests/modules/dep_mod_test \$C/other
    printf 'name: Dep\ncore_version_requirement: ^10 || ^11\n' > \$C/dep_mod/dep_mod.info.yml
    printf 'name: Extra\ncore_version_requirement: ^11\n' > \$C/dep_mod/modules/dep_mod_extra/dep_mod_extra.info.yml
    printf 'name: Test\ncore_version_requirement: ^11\n' > \$C/dep_mod/tests/modules/dep_mod_test/dep_mod_test.info.yml
    printf 'name: Other\ncore_version_requirement: ^11\n' > \$C/other/other.info.yml"
}

@test "next major: phpunit gets both of CI's rewrites, in the build only, and they are undone" {
  _variant_setup
  _next_major_module
  _ci_yml '  OPT_IN_TEST_NEXT_MAJOR: "1"' '  _LENIENT_ALLOW_LIST: "dep_mod"' '  SKIP_PHPSTAN: "1"'
  _fake_build next-major
  _lenient_build
  run _fc_checks "SHIM_EXIT=1 SHIM_SHOW_INFO=1"
  assert_success
  assert_output --partial "Next major: core_version_requirement set to ^12, as CI does, in clean_module.info.yml, modules/sub/sub.info.yml (copies in the build; the module is unchanged)"
  assert_output --partial "Next major: core_version_requirement set to ^12 for the _LENIENT_ALLOW_LIST projects, as CI does (_PHPUNIT_LENIENT_COMPATIBILITY), in web/modules/contrib/dep_mod/dep_mod.info.yml, web/modules/contrib/dep_mod/modules/dep_mod_extra/dep_mod_extra.info.yml (copies in the build)"
  # phpunit runs from the build root: the paths are the build's.
  assert_line "INFO:web/modules/custom/clean_module/clean_module.info.yml:build:core_version_requirement: ^12"
  assert_line "INFO:web/modules/contrib/dep_mod/dep_mod.info.yml:build:core_version_requirement: ^12"
  assert_line "INFO:web/modules/contrib/dep_mod/modules/dep_mod_extra/dep_mod_extra.info.yml:build:core_version_requirement: ^12"
  # Tests' modules and projects outside the list are left alone.
  assert_line "INFO:web/modules/contrib/dep_mod/tests/modules/dep_mod_test/dep_mod_test.info.yml:build:core_version_requirement: ^11"
  assert_line "INFO:web/modules/contrib/other/other.info.yml:build:core_version_requirement: ^11"
  assert_line "  ⚠  PHPUnit (next major · 11.9.1 · PHP 8.5)  (warning — allowed to fail by default, as in CI)"
  _assert_next_major_restored
  run ddev exec "grep -h core_version_requirement ${FAKE_BUILD}/next-major/web/modules/contrib/dep_mod/dep_mod.info.yml ${FAKE_BUILD}/next-major/web/modules/contrib/dep_mod/modules/dep_mod_extra/dep_mod_extra.info.yml; ls -A ${FAKE_BUILD}/next-major/.module-developer"
  assert_output $'core_version_requirement: ^10 || ^11\ncore_version_requirement: ^11\nnext-major-amend.lock\nphp-server.log\nstamp.json'

  # _PHPUNIT_LENIENT_COMPATIBILITY "0": only the module's own files.
  _ci_yml '  OPT_IN_TEST_NEXT_MAJOR: "1"' '  _LENIENT_ALLOW_LIST: "dep_mod"' '  SKIP_PHPSTAN: "1"' '  _PHPUNIT_LENIENT_COMPATIBILITY: "0"'
  run _fc_checks "SHIM_SHOW_INFO=1"
  assert_success
  refute_output --partial "_LENIENT_ALLOW_LIST projects"
  assert_line "INFO:web/modules/contrib/dep_mod/dep_mod.info.yml:build:core_version_requirement: ^10 || ^11"

  # phpstan's job has only the first rewrite.
  _ci_yml '  OPT_IN_TEST_NEXT_MAJOR: "1"' '  _LENIENT_ALLOW_LIST: "dep_mod"' '  SKIP_PHPUNIT: "1"'
  run _fc_checks ""
  assert_success
  assert_output --partial "Next major: core_version_requirement set to ^12, as CI does, in clean_module.info.yml"
  refute_output --partial "_LENIENT_ALLOW_LIST projects"
  _assert_next_major_restored
  _drop_build_dbs
}

# ---------------------------------------------------------------------------
# Stale and never-built builds: the prompt, --stale-builds, the age limit
# ---------------------------------------------------------------------------
#
# The prompt is answered on a pseudo-terminal: .md-shims/tty-run.sh runs the
# checks script under util-linux `script`, typing the answers, and keeps its
# input open until the script ends (on EOF `script` would end the input
# before the prompt reads it). Carriage returns from the terminal are
# removed. Rebuilds run the real build function with _build_shims's
# composer, git and php shims, so _installs counts them.

_tty_setup() {
  _build_shims
  write_tty_run "${TESTDIR}/.md-shims"
  ddev mutagen sync >/dev/null 2>&1 || true
  # Cache the upstream scripts, so fake_build's stamps hash them.
  in_container_run "${MODULE}" "" variants list >/dev/null
}

# Run checks on the module on a pseudo-terminal, typing <answers>.
# Usage: _tty_checks <answers> "<VAR=value …>" [<args>…]
_tty_checks() {
  local answers="$1" env="$2"
  shift 2
  ddev mutagen sync >/dev/null 2>&1 || true
  ddev exec "cd /var/www/html && bash ${FAKE_SHIMS}/tty-run.sh '${answers}' env BASH_ENV= PATH=${FAKE_SHIMS}:\$PATH MODULE_DEVELOPER_TEMPLATES_BASE_URL=${BASE_URL} ${env} bash .ddev/commands/web/checks $* ${MODULE}"
}

# Make the module's builds stale: a changed composer.json.
_make_stale() {
  echo '{"name": "drupal/clean_module", "type": "drupal-module", "description": "x"}' > "${MODULE}/composer.json"
  ddev mutagen sync >/dev/null 2>&1 || true
}

# Move <variant>'s build time <days> days back.
_backdate() {
  ddev exec "f=${FAKE_BUILD}/$1/.module-developer/stamp.json && jq '.built_at -= $2 * 86400' \$f > \$f.tmp && mv \$f.tmp \$f"
}

# The line number of the first output line containing <text>.
_line_of() {
  printf '%s\n' "${output}" | grep -n -F -- "$1" | head -1 | cut -d: -f1
}

@test "prompt: Enter rebuilds a stale build after the lint checks, then phpstan runs on it; the summary order is unchanged" {
  _tty_setup
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"' '  OPT_IN_TEST_MAX_PHP: "1"'
  _fake_build next-minor
  _fake_build max-php
  _make_stale
  run _tty_checks '\n' ""
  assert_success
  assert_output --partial "── CI variant builds ──"
  assert_output --partial "Stale builds:"
  assert_line "  next minor  (composer.json changed)"
  assert_line "  max PHP  (composer.json changed)"
  assert_output --partial "[R]ebuild and run (default) / [u]se stale / [s]kip: "
  # Nothing is never-built, so there is no second question.
  refute_output --partial "Never built:"
  assert_output --partial "Variant builds after the lint checks: max PHP, next minor"
  assert_output --partial "── Build next minor ──"
  assert_output --partial "Building next-minor for clean_module (stale: composer.json changed)…"
  assert_output --regexp "Built next-minor for clean_module: Drupal 11\.9\.1, PHP 8\.3 \([0-9]+s\)\."
  assert_output --regexp "Built max-php for clean_module: Drupal 11\.9\.1, PHP 8\.5 \([0-9]+s\)\."
  # The prompt comes before any check; the builds after the site's lint
  # checks; the variant phpstan runs after the builds; PHPUnit last.
  [ "$(_line_of "[R]ebuild")" -lt "$(_line_of "── Composer lint")" ]
  [ "$(_line_of "── PHPStan ──")" -lt "$(_line_of "── Build max PHP")" ]
  [ "$(_line_of "── Build next minor")" -lt "$(_line_of "── PHPStan (max PHP")" ]
  [ "$(_line_of "── PHPStan (next minor")" -lt "$(_line_of "── PHPUnit")" ]

  run _summary
  assert_line --index 1 "  ✓  Composer lint"
  assert_line --index 2 "  ✓  PHP CodeSniffer"
  assert_line --index 3 "  ✓  PHPStan"
  assert_line --index 4 "  ✓  PHPStan (max PHP · 11.9.1 · PHP 8.5)"
  assert_line --index 5 "  ✓  PHPStan (next minor · 11.9.1 · PHP 8.3)"
  assert_line --index 6 "  -  ESLint  (skipped — SKIP_ESLINT)"
  assert_line --index 9 "  ✓  PHPUnit"
  assert_line --index 10 "  ✓  PHPUnit (max PHP · 11.9.1 · PHP 8.5)"
  assert_line --index 11 "  ✓  PHPUnit (next minor · 11.9.1 · PHP 8.3)"
  assert_line "Result: passed  (3 skipped, 8 passed)"
  run _installs
  assert_output "2"

  # Now fresh: no prompt, no build.
  run _tty_checks '' ""
  assert_success
  refute_output --partial "CI variant builds"
  assert_line "  ✓  PHPStan (next minor · 11.9.1 · PHP 8.3)"
  run _installs
  assert_output "2"
}

@test "prompt: r and rebuild rebuild too; an unknown answer is asked again" {
  _tty_setup
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"'
  _fake_build next-minor
  _make_stale
  run _tty_checks 'x\nR\n' ""
  assert_success
  assert_output --partial "Answer r, u or s."
  assert_line "  ✓  PHPStan (next minor · 11.9.1 · PHP 8.3)"
  run _installs
  assert_output "1"
}

@test "prompt: u runs the stale build, labelled (stale build), with CI's allow_failure, and its failure counts" {
  _tty_setup
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"'
  _fake_build next-minor
  _make_stale
  run _tty_checks 'u\n' ""
  assert_success
  refute_output --partial "Variant builds after the lint checks"
  assert_output --partial "── PHPStan (next minor · 11.9.1 · PHP 8.3) (stale build) ──"
  assert_output --partial "BUILD_PHPSTAN"
  # The tool's own warning.
  assert_output --partial "Warning: the next-minor build of clean_module is stale (composer.json changed)."
  run _summary
  assert_line --index 4 "  ✓  PHPStan (next minor · 11.9.1 · PHP 8.3) (stale build)"
  assert_line "  ✓  PHPUnit (next minor · 11.9.1 · PHP 8.3) (stale build)"
  assert_line "Result: passed  (3 skipped, 6 passed)"
  run _installs
  assert_output "0"

  # The template default is a warning, as for a fresh build.
  run _tty_checks 'use\n' "SHIM_EXIT=1"
  assert_success
  assert_line "  ⚠  PHPStan (next minor · 11.9.1 · PHP 8.3) (stale build)  (warning — allowed to fail by default, as in CI)"

  # A hard failure is ✗, exits 1 and gates the site's PHPUnit.
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"' '  _PHPSTAN_ALLOW_FAILURE: "0"'
  run _tty_checks 'u\n' "SHIM_EXIT=1"
  assert_failure 1
  assert_line "  ✗  PHPStan (next minor · 11.9.1 · PHP 8.3) (stale build)"
  assert_line "  -  PHPUnit  (skipped — preceding checks failed)"
  assert_line "  -  PHPUnit (next minor · 11.9.1 · PHP 8.3) (stale build)  (skipped — preceding checks failed)"
}

@test "prompt: s skips; its phpunit line says the same" {
  _tty_setup
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"'
  _fake_build next-minor
  _make_stale
  run _tty_checks 's\n' ""
  assert_success
  refute_output --partial "BUILD_PHPSTAN"
  assert_line "  -  PHPStan (next minor · 11.5.x-dev · PHP 8.3)  (stale build — composer.json changed; skipped — as answered)"
  assert_line "  -  PHPUnit (next minor · 11.5.x-dev · PHP 8.3)  (stale build — composer.json changed; skipped — as answered)"
  assert_line "Result: passed  (3 skipped, 4 passed)"
  run _installs
  assert_output "0"
}

@test "prompt: never-built variants are asked about separately and default to No, remembered for a week with a note; y builds and runs them" {
  _tty_setup
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"' '  OPT_IN_TEST_NEXT_MAJOR: "1"'
  _fake_build next-minor
  _make_stale

  # Enter twice: the stale one is rebuilt, the never-built one isn't.
  run _tty_checks '\n\n' ""
  assert_success
  assert_output --partial "Never built:"
  assert_line "  next major · main-dev · PHP 8.5"
  assert_output --partial "Build and run them? [y/N]: "
  assert_output --partial "Variant builds after the lint checks: next minor"
  assert_output --partial "Not asked again for 7 days. 'ddev variants build <variant>' builds one; the next 'ddev checks' runs it."
  assert_line "  ✓  PHPStan (next minor · 11.9.1 · PHP 8.3)"
  assert_line --regexp "^  -  PHPStan \(next major · main-dev · PHP 8\.5\)  \(not built, as answered; 'ddev variants build next-major' builds it; asked again from [0-9]{4}-[0-9]{2}-[0-9]{2}\)\$"
  run _installs
  assert_output "1"

  # The "no" is remembered: no question, and a note says how to build it.
  run _tty_checks '' ""
  assert_success
  refute_output --partial "CI variant builds"
  assert_line --regexp "^Not built, as answered; not asked about until the date given: next major · main-dev · PHP 8\.5 \([0-9]{4}-[0-9]{2}-[0-9]{2}\)\$"
  assert_line "  To run them now: 'ddev variants build next-major', then 'ddev checks' again (or 'ddev checks --variants=next-major' to be asked)."
  assert_line --regexp "^  -  PHPStan \(next major · main-dev · PHP 8\.5\)  \(not built, as answered; "

  # A week later it is asked about again.
  ddev exec "f=\$(find ${FAKE_DATA} -name '.next-major.declined') && echo \$((\$(cat \$f) - 7 * 86400 - 60)) > \$f"
  run _tty_checks '\n' ""
  assert_success
  assert_output --partial "Build and run them? [y/N]: "

  # Named in --variants, it is asked about anyway; y builds it and drops the record.
  run _tty_checks 'y\n' "" --variants=next-major
  assert_success
  refute_output --partial "Stale builds:"
  refute_output --partial "[R]ebuild"
  assert_output --partial "Variant builds after the lint checks: next major"
  assert_output --partial "Building next-major for clean_module (not built yet)…"
  assert_line "  ✓  PHPStan (next major · 11.9.1 · PHP 8.5)"
  run _installs
  assert_output "2"
  run ddev exec "find ${FAKE_DATA} -name '.next-major.declined'"
  assert_output ""
}

@test "prompt: a never-built variant opted in only by the templates' default says so" {
  _tty_setup
  local vars="${TESTDIR}/${UPSTREAM_DIR}/project/gitlab_templates/-/raw/default-ref/includes/include.drupalci.variables.yml"
  # As in gitlab_templates 1.17.7, while the next minor has a beta or rc.
  perl -0pi -e "s/(OPT_IN_TEST_NEXT_MINOR:\n    value: )'0'/\${1}'1'/" "${vars}"
  ddev exec "rm -rf ${FAKE_DATA}/cache"
  _ci_yml
  run _tty_checks '\n' ""
  assert_success
  assert_line "  next minor · 11.5.x-dev · PHP 8.3  (opted in by the templates' default, not by your .gitlab-ci.yml)"
  assert_output --partial "Build and run them? [y/N]: "

  # Set in the file (to the same value), it is the project's own choice.
  ddev exec "find ${FAKE_DATA} -name '.next-minor.declined' -delete"
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"'
  run _tty_checks '\n' ""
  assert_success
  assert_line "  next minor · 11.5.x-dev · PHP 8.3"
}

@test "prompt: one answer each: skip the stale ones, build the never-built ones" {
  _tty_setup
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"' '  OPT_IN_TEST_NEXT_MAJOR: "1"'
  _fake_build next-minor
  _make_stale
  run _tty_checks 's\ny\n' ""
  assert_success
  assert_output --partial "Variant builds after the lint checks: next major"
  assert_line "  -  PHPStan (next minor · 11.5.x-dev · PHP 8.3)  (stale build — composer.json changed; skipped — as answered)"
  assert_line "  ✓  PHPStan (next major · 11.9.1 · PHP 8.5)"
  run _installs
  assert_output "1"
}

@test "prompt: a failed rebuild is a - line with the reason, and doesn't change the exit code" {
  _tty_setup
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"'
  _fake_build next-minor
  _make_stale
  run _tty_checks 'r\n' "SHIM_COMPOSER_FAIL=1"
  assert_success
  assert_output --partial "Building next-minor for clean_module FAILED: composer install failed"
  assert_output --partial "  | shim: composer install failed"
  refute_output --partial "BUILD_PHPSTAN"
  assert_line "  -  PHPStan (next minor · 11.5.x-dev · PHP 8.3)  (build failed — composer install failed; see 'ddev variants list')"
  assert_line "Result: passed  (3 skipped, 4 passed)"
}

@test "prompt: no question when nothing is stale or missing, or when variant phpstan wouldn't run" {
  _tty_setup
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"'
  _fake_build next-minor
  run _tty_checks '' ""
  assert_success
  refute_output --partial "CI variant builds"

  # SKIP_PHPSTAN and SKIP_PHPUNIT leave nothing to run.
  _ci_yml '  OPT_IN_TEST_NEXT_MAJOR: "1"' '  SKIP_PHPSTAN: "1"' '  SKIP_PHPUNIT: "1"'
  run _tty_checks '' ""
  assert_success
  refute_output --partial "CI variant builds"
}

@test "prompt: previous minor (a phpunit job only) is asked about when stale or never built" {
  _tty_setup
  _ci_yml '  OPT_IN_TEST_PREVIOUS_MINOR: "1"'
  run _tty_checks '\n' ""
  assert_success
  assert_output --partial "── CI variant builds ──"
  assert_output --partial "Never built:"
  assert_line --partial "  previous minor · ~11.3.0 · PHP 8.3"
  assert_line --partial "  -  PHPUnit (previous minor · ~11.3.0 · PHP 8.3)  (not built, as answered; "

  # With SKIP_PHPSTAN, a variant with a phpunit job is still asked about.
  _ci_yml '  OPT_IN_TEST_PREVIOUS_MINOR: "1"' '  SKIP_PHPSTAN: "1"'
  _fake_build previous-minor
  _make_stale
  run _tty_checks 'u\n' ""
  assert_success
  assert_output --partial "Stale builds:"
  assert_line "  previous minor  (composer.json changed)"
  assert_line "  ✓  PHPUnit (previous minor · 11.9.1 · PHP 8.3) (stale build)"
  _drop_build_dbs
}

@test "stale-builds: rebuild, use and skip answer without asking; never-built variants are never built" {
  _tty_setup
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"' '  OPT_IN_TEST_NEXT_MAJOR: "1"'
  _fake_build next-minor
  _make_stale

  # On a terminal too: the setting answers, so nothing is asked.
  run _tty_checks '' "" --stale-builds=skip
  assert_success
  refute_output --partial "CI variant builds"
  assert_line "  -  PHPStan (next minor · 11.5.x-dev · PHP 8.3)  (stale build — composer.json changed; skipped — --stale-builds=skip)"
  assert_line "  -  PHPStan (next major · main-dev · PHP 8.5)  (not built)"

  run _fc_checks "" --stale-builds=use
  assert_success
  assert_line "  ✓  PHPStan (next minor · 11.9.1 · PHP 8.3) (stale build)"
  assert_line "  -  PHPStan (next major · main-dev · PHP 8.5)  (not built)"
  run _installs
  assert_output "0"

  run _fc_checks "" --stale-builds=rebuild
  assert_success
  assert_output --partial "Variant builds after the lint checks: next minor"
  assert_line "  ✓  PHPStan (next minor · 11.9.1 · PHP 8.3)"
  assert_line "  -  PHPStan (next major · main-dev · PHP 8.5)  (not built)"
  run _installs
  assert_output "1"
}

@test "stale-builds: the flag beats MODULE_DEVELOPER_STALE_BUILDS; bad values" {
  _tty_setup
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"'
  _fake_build next-minor
  _make_stale

  run _fc_checks "MODULE_DEVELOPER_STALE_BUILDS=use"
  assert_success
  assert_line "  ✓  PHPStan (next minor · 11.9.1 · PHP 8.3) (stale build)"
  run _fc_checks "MODULE_DEVELOPER_STALE_BUILDS=skip"
  assert_success
  assert_line "  -  PHPStan (next minor · 11.5.x-dev · PHP 8.3)  (stale build — composer.json changed; skipped — MODULE_DEVELOPER_STALE_BUILDS is skip)"
  run _fc_checks "MODULE_DEVELOPER_STALE_BUILDS=skip" --stale-builds=use
  assert_success
  assert_line "  ✓  PHPStan (next minor · 11.9.1 · PHP 8.3) (stale build)"
  # --stale-builds=prompt beats the variable: on a terminal it asks.
  run _tty_checks 's\n' "MODULE_DEVELOPER_STALE_BUILDS=use" --stale-builds=prompt
  assert_success
  assert_output --partial "[R]ebuild and run (default)"
  assert_line "  -  PHPStan (next minor · 11.5.x-dev · PHP 8.3)  (stale build — composer.json changed; skipped — as answered)"
  # The variable set to prompt asks too.
  run _tty_checks 's\n' "MODULE_DEVELOPER_STALE_BUILDS=prompt"
  assert_success
  assert_output --partial "[R]ebuild and run (default)"
  run _installs
  assert_output "0"

  run _fc_checks "" --stale-builds=always
  [ "${status}" -eq 2 ]
  assert_output --partial "--stale-builds: unknown value 'always'. Use prompt, rebuild, use or skip."
  refute_output --partial "SHIM_"
  run _fc_checks "" --stale-builds
  [ "${status}" -eq 2 ]
  # A bad variable falls back to prompt (here: no terminal, so skip).
  run _fc_checks "MODULE_DEVELOPER_STALE_BUILDS=always"
  assert_success
  assert_output --partial "MODULE_DEVELOPER_STALE_BUILDS: unknown value 'always', so 'prompt' is used."
  assert_output --partial "skipped — no terminal to ask on"
}

@test "stale-builds: --no-variants asks nothing and builds nothing; --variants=a,b asks about the named ones" {
  _tty_setup
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"'
  _fake_build next-minor
  _make_stale
  run _tty_checks '' "" --no-variants --stale-builds=rebuild
  assert_success
  refute_output --partial "CI variant builds"
  assert_line "  -  PHPStan (next minor · 11.5.x-dev · PHP 8.3)  (not run — --no-variants)"
  run _tty_checks '' "MODULE_DEVELOPER_VARIANTS=0"
  assert_success
  refute_output --partial "CI variant builds"
  run _installs
  assert_output "0"

  # A named variant that isn't opted in and was never built is asked about.
  run _tty_checks 's\n\n' "" --variants=max-php
  assert_success
  assert_output --partial "Never built:"
  assert_line "  max PHP · ~11.0 · PHP 8.5"
  assert_line --partial "  -  PHPStan (max PHP · ~11.0 · PHP 8.5)  (not built, as answered; "
}

@test "age limit: a -dev build older than MODULE_DEVELOPER_DEV_BUILD_MAX_AGE days is stale; 0 turns it off; a release build doesn't age" {
  _tty_setup
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"' '  OPT_IN_TEST_MAX_PHP: "1"'
  # next minor's core is 11.5.x-dev; max PHP's ~11.0 installed a release.
  _fake_build next-minor
  _fake_build max-php
  _backdate next-minor 8
  _backdate max-php 30

  run _fc_checks "" --stale-builds=skip
  assert_success
  assert_line "  -  PHPStan (next minor · 11.5.x-dev · PHP 8.3)  (stale build — -dev build is 8 days old (limit 7, MODULE_DEVELOPER_DEV_BUILD_MAX_AGE); skipped — --stale-builds=skip)"
  assert_line "  ✓  PHPStan (max PHP · 11.9.1 · PHP 8.5)"

  # ddev variants list and run see the same.
  run in_container_run "${MODULE}" "" variants list
  assert_success
  assert_output --partial "-dev build is 8 days old (limit 7, MODULE_DEVELOPER_DEV_BUILD_MAX_AGE)"
  run in_container_run "${MODULE}" "" variants run next-minor phpstan
  assert_success
  assert_output --partial "Warning: the next-minor build of clean_module is stale (-dev build is 8 days old"

  # A longer limit, or 0, keeps it fresh.
  run _fc_checks "MODULE_DEVELOPER_DEV_BUILD_MAX_AGE=9"
  assert_success
  assert_line "  ✓  PHPStan (next minor · 11.9.1 · PHP 8.3)"
  run _fc_checks "MODULE_DEVELOPER_DEV_BUILD_MAX_AGE=0"
  assert_success
  assert_line "  ✓  PHPStan (next minor · 11.9.1 · PHP 8.3)"
  # A value that isn't a whole number counts as 7.
  run _fc_checks "MODULE_DEVELOPER_DEV_BUILD_MAX_AGE=soon" --stale-builds=skip
  assert_success
  assert_output --partial "(stale build — -dev build is 8 days old (limit 7,"

  # Rebuilding resets the age.
  run _tty_checks '\n' ""
  assert_success
  assert_output --partial "Building next-minor for clean_module (stale: -dev build is 8 days old"
  assert_line "  ✓  PHPStan (next minor · 11.9.1 · PHP 8.3)"
  run _fc_checks ""
  assert_success
  assert_line "  ✓  PHPStan (next minor · 11.9.1 · PHP 8.3)"
}

@test "age limit: an age-stale build is stale with changed inputs too, and both reasons are given" {
  _tty_setup
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"'
  _fake_build next-minor
  _backdate next-minor 10
  _make_stale
  run _fc_checks "" --stale-builds=skip
  assert_success
  assert_line "  -  PHPStan (next minor · 11.5.x-dev · PHP 8.3)  (stale build — composer.json changed; -dev build is 10 days old (limit 7, MODULE_DEVELOPER_DEV_BUILD_MAX_AGE); skipped — --stale-builds=skip)"
}
