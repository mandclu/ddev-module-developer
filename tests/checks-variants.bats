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
  rm -rf .md-shims "${MODULE}/modules"
  ddev exec "find ${FAKE_DATA} -mindepth 1 -maxdepth 1 -exec rm -rf {} +"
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

# ---------------------------------------------------------------------------
# --fresh-current
# ---------------------------------------------------------------------------
#
# The real build function runs (ddev_module_developer_variant_build), with
# the fake_build_setup upstream fixtures and scripts, and PATH shims for
# php8.3 / php8.5 (PHP scripts and -r go to the image's php), composer and
# git, as in tests/variants-build.bats. The composer shim's `install` writes a
# vendor/ whose bin/ has BUILD_* shims for parallel-lint, phpstan and phpunit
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
  *.php | -r) exec /usr/bin/php "$@" ;;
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
  install)
    if [ -n "${SHIM_COMPOSER_FAIL:-}" ]; then echo "shim: composer install failed" >&2; exit 1; fi
    mkdir -p vendor/composer vendor/bin vendor/behat/mink web/core/lib
    printf '%s\n' '<?php' "require_once '/usr/local/composer/vendor/autoload.php';" \
      "require_once __DIR__ . '/../web/core/lib/Drupal.php';" > vendor/autoload.php
    printf '<?php class Drupal { const VERSION = "11.9.1"; }\n' > web/core/lib/Drupal.php
    echo '{"packages":[{"name":"drupal/core","installation-source":"dist"}]}' > vendor/composer/installed.json
    printf '{"packages":[{"name":"drupal/core","version":"11.9.1","source":{"type":"git","url":"https://github.com/drupal/core.git","reference":"0123456789abcdef0123456789abcdef01234567"}}],"packages-dev":[]}\n' > composer.lock
    for tool in phpstan phpunit parallel-lint; do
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

@test "fresh-current: a missing build is built first; PHP Lint, PHPStan and PHPUnit run on it, the rest on the site" {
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
    "$(printf '%s\n' "${output}" | grep -n '── PHP Lint' | cut -d: -f1)" ]

  assert_output --partial "BUILD_PARALLEL_LINT"
  assert_output --partial "BUILD_PHPSTAN"
  assert_output --partial "BUILD_PHPUNIT"
  assert_output --partial "PWD:${FAKE_BUILD}/current/${FAKE_MODULE}"
  refute_output --partial "SHIM_PARALLEL_LINT"
  refute_output --partial "SHIM_PHPSTAN"
  refute_output --partial "SHIM_PHPUNIT"
  assert_output --partial "SHIM_PHPCS"

  run _summary
  assert_line --index 1 "  ✓  PHP Lint (current build · 11.9.1 · PHP 8.3)"
  assert_line --index 2 "  ✓  PHP CodeSniffer"
  assert_line --index 3 "  ✓  PHPStan (current build · 11.9.1 · PHP 8.3)"
  assert_line "  ✓  PHPUnit (current build · 11.9.1 · PHP 8.3)"
  assert_line "Result: passed  (3 skipped, 4 passed)"
  run _installs
  assert_output "1"
}

@test "fresh-current: environment warnings leave out PHP and core, and compare the build's SQLite" {
  _build_shims
  _ci_yml
  run _fc_checks "" --fresh-current
  assert_success
  refute_output --partial "⚠  PHP "
  refute_output --partial "⚠  Drupal core"
  assert_output --regexp "  ⚠  Database SQLite in the current build; CI uses MySQL [0-9.]+ \(_TARGET_DB_TYPE, _TARGET_DB_VERSION\)"

  # Without the flag: the site's PHP (when it isn't CI's) and database.
  run _fc_checks ""
  assert_success
  refute_output --partial "in the current build"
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

  echo '{"name": "drupal/clean_module", "type": "drupal-module"}' > "${MODULE}/composer.json"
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
  assert_line "  ✓  PHP Lint (current build · 11.9.1 · PHP 8.3)"
  run _installs
  assert_output "0"
}

@test "fresh-current: a failed build makes all three ✗ whatever allow_failure says, and exits 1" {
  _build_shims
  _ci_yml '  _COMPOSER_LINT_ALLOW_FAILURE: "1"' '  _PHPSTAN_ALLOW_FAILURE: "1"' '  _PHPUNIT_ALLOW_FAILURE: "1"'
  run _fc_checks "SHIM_COMPOSER_FAIL=1" --fresh-current
  [ "${status}" -eq 1 ]
  assert_output --partial "Building current for clean_module FAILED: composer install failed"
  assert_output --partial "  | shim: composer install failed"
  assert_output --partial "  Log: ${FAKE_BUILD}/current/.module-developer/build.log"
  refute_output --partial "BUILD_"
  refute_output --partial "SHIM_PARALLEL_LINT"
  refute_output --partial "SHIM_PHPSTAN"
  refute_output --partial "SHIM_PHPUNIT"
  assert_output --partial "SHIM_PHPCS"
  run _summary
  assert_line --index 1 "  ✗  PHP Lint (current build)  (build failed — composer install failed)"
  assert_line --index 3 "  ✗  PHPStan (current build)  (build failed — composer install failed)"
  # Not "skipped — preceding checks failed".
  assert_line "  ✗  PHPUnit (current build)  (build failed — composer install failed)"
  assert_line "Result: FAILED  (3 failed, 0 warned, 3 skipped, 1 passed)"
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
  assert_line "  ✗  PHP Lint (current build)  (build failed — PHP 9.9 not in image: the web container has no php9.9)"
  assert_line "  ✓  PHP CodeSniffer"
  # With the build unusable, the environment lines are the site's.
  assert_output --regexp "⚠  PHP [0-9.]+ here; CI uses 9\.9 \(PHP_VERSION\)"
  run _installs
  assert_output "0"
}

@test "fresh-current: no module at the target is ✗ for the three" {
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
  run _summary
  assert_line --index 1 "  ✓  PHP Lint"
  assert_line --index 3 "  ✓  PHPStan"
  assert_line "  ✓  PHPUnit"
  assert_line "Result: passed  (3 skipped, 4 passed)"
}

@test "fresh-current: no build when the three are all skipped; the opt-out still builds for PHP Lint" {
  _build_shims
  _ci_yml '  SKIP_COMPOSER_LINT: "1"' '  SKIP_PHPSTAN: "1"' '  SKIP_PHPUNIT: "1"'
  run _fc_checks "" --fresh-current
  assert_success
  assert_output --partial "Fresh current: not built, since PHP Lint, PHPStan and PHPUnit are all skipped."
  assert_line "  -  PHPStan  (skipped — SKIP_PHPSTAN)"
  run _installs
  assert_output "0"

  _ci_yml '  SKIP_COMPOSER_LINT: "1"' '  OPT_IN_TEST_CURRENT: "0"'
  run _fc_checks "" --fresh-current
  assert_success
  assert_output --partial "Fresh current: not built"

  # CI's composer-lint runs on the current build even when opted out.
  _ci_yml '  OPT_IN_TEST_CURRENT: "0"'
  run _fc_checks "" --fresh-current
  assert_success
  assert_line "  ✓  PHP Lint (current build · 11.9.1 · PHP 8.3)"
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
  assert_line "  ✗  PHP Lint (current build · 11.9.1 · PHP 8.3)"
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
  assert_line "  -  PHPUnit (next minor · 11.5.x-dev · PHP 8.3)  (not run — checks doesn't run variant PHPUnit yet; 'ddev variants run next-minor phpunit' does)"
  assert_line "  -  PHPUnit (max PHP · ~11.0 · PHP 8.5)  (not built)"
  # A variant run is counted; the `-` lines aren't.
  assert_line "Result: passed  (3 skipped, 5 passed)"
}

@test "variants: stale, failed and missing builds are listed with the reason and not run" {
  _variant_setup
  _ci_yml '  OPT_IN_TEST_MAX_PHP: "1"' '  OPT_IN_TEST_NEXT_MINOR: "1"' '  OPT_IN_TEST_NEXT_MAJOR: "1"'
  _fake_build next-minor
  _fake_build max-php failed
  echo '{"name": "drupal/clean_module", "type": "drupal-module"}' > "${MODULE}/composer.json"
  ddev mutagen sync >/dev/null 2>&1 || true
  run _fc_checks ""
  assert_success
  refute_output --partial "BUILD_PHPSTAN"
  assert_line "  -  PHPStan (max PHP · ~11.0 · PHP 8.5)  (build failed — composer install failed; see 'ddev variants list')"
  assert_line "  -  PHPStan (next minor · 11.5.x-dev · PHP 8.3)  (stale build — composer.json changed; 'ddev variants build next-minor' rebuilds it)"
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
  assert_output --partial "--variants: unknown variant 'next-mayor'. Variants: max-php, previous-minor, previous-major, next-minor, next-major."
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
  assert_line "  ⚠  PHPStan (next minor · 11.9.1 · PHP 8.3)  (warning — allowed to fail by default, as in CI; --strict makes this ✗)"
  run _fc_checks "SHIM_EXIT=1" --strict
  assert_success
  assert_line "  ⚠  PHPStan (next minor · 11.9.1 · PHP 8.3)  (warning — allowed to fail by default, as in CI; --strict makes this ✗)"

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
  assert_line "Result: FAILED  (1 failed, 0 warned, 4 skipped, 3 passed)"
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
  assert_line "  ⚠  PHPStan (next major · 11.9.1 · PHP 8.5)  (warning — allowed to fail by default, as in CI; --strict makes this ✗)"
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
