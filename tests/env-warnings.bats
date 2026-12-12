#!/usr/bin/env bats

# Environment warnings in `ddev checks` (local PHP, Drupal core and database
# against CI's), the --env-warnings / --no-env-warnings flags and
# MODULE_DEVELOPER_ENV_WARNINGS, phpcompat's testVersion, and the message for
# core tests missing from a dist install.
#
# No network: the upstream files come from tests/testdata/upstream/ through
# MODULE_DEVELOPER_TEMPLATES_BASE_URL=file://… (test-only), as in
# tests/checks-variants.bats. `php` is a PATH shim that reports
# FAKE_PHP_VERSION and FAKE_DRUPAL_VERSION, DDEV_DATABASE is set per run, and
# Composer's cached drupal/core release list is a small fixture
# (COMPOSER_CACHE_DIR). The tools checks runs are passing project-local shims;
# eslint, stylelint and cspell are skipped with SKIP_*.
#
# Upstream fixture values used here: _TARGET_PHP = CORE_PHP_MIN = 8.3,
# CORE_STABLE = ~11.0, _TARGET_DB_TYPE = mysql, _TARGET_DB_VERSION = 8,
# CORE_PREVIOUS_PHP_MIN = 8.1, CORE_PHP_MAX = 8.5.

load helpers

MODULE="web/modules/custom/clean_module"
UPSTREAM_DIR=".md-upstream"
BASE_URL="file:///var/www/html/${UPSTREAM_DIR}"
CACHE_DIR="/var/lib/module-developer/cache"
BUILD_DIR="/var/lib/module-developer/clean_module"
SHIM_BIN=".md-bin"
COMPOSER_CACHE=".md-composer-cache"

# Matching defaults: every comparison agrees with the fixture's CI values.
MATCH_ENV="FAKE_PHP_VERSION=8.3 FAKE_DRUPAL_VERSION=11.4.2 DDEV_DATABASE=mysql:8.0"

setup_file() {
  set -eu -o pipefail

  export PROJNAME="test-module-developer-env-warnings"
  export TESTDIR="${HOME}/tmp/bats-ddev/${PROJNAME}"
  export DIR="$(cd "$(dirname "${BATS_TEST_FILENAME}")/.." && pwd)"

  mkdir -p "${TESTDIR}"
  cd "${TESTDIR}"
  ddev config --project-type=drupal --project-name="${PROJNAME}" --docroot=web
  ddev add-on get "${DIR}"
  ddev start -y

  copy_fixture clean_module
  add_test_class "${MODULE}"
}

teardown_file() {
  cd "${TESTDIR}" || true
  ddev delete -Oy || true
}

_cleanup() {
  cd "${TESTDIR}"
  rm -rf "${UPSTREAM_DIR}" "${SHIM_BIN}" "${COMPOSER_CACHE}" vendor web/core
  rm -f .gitlab-ci.yml "${MODULE}/.gitlab-ci.yml" phpcs.xml phpstan.neon phpunit.xml
  ddev exec "rm -rf ${CACHE_DIR} ${BUILD_DIR}"
}

setup() {
  _cleanup
  _upstream
  _shims
  _composer_cache
  # The site's phpcs and coder match the current build's, so that the
  # other tests see no PHP_CodeSniffer line.
  _phpcs_versions 3.13.6 8.3.31 3.13.6 8.3.31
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

# Passing tool shims (as in checks-variants.bats), plus a `php` shim. The
# environment query (the code mentions Drupal) gets the fake PHP and Drupal
# versions; any other `php -r` gets the PHP version; anything else, such as a
# script run through `#!/usr/bin/env php`, prints its arguments.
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

  mkdir -p "${SHIM_BIN}"
  cat > "${SHIM_BIN}/php" <<'SHIM'
#!/usr/bin/env bash
if [ "$1" = "-r" ]; then
  case "$2" in
    *apcu*)   printf '%s\n' "${FAKE_APCU:-on}" ;;
    *Drupal*) printf '%s\n%s\n' "${FAKE_PHP_VERSION:-}" "${FAKE_DRUPAL_VERSION:-}" ;;
    *)        printf '%s' "${FAKE_PHP_VERSION:-}" ;;
  esac
  exit 0
fi
echo "PHP_SHIM_ARGS:$*"
SHIM
  chmod +x "${SHIM_BIN}/php"
}

# Composer's cached Packagist metadata for drupal/core (minified p2 format):
# pre-releases and versions outside ~11.0 must be ignored.
# _phpcs_versions <site phpcs> <site coder> [<build phpcs> <build coder>]
# Write the site's vendor/composer/installed.json with those versions, and,
# given build versions, a built current build of clean_module whose
# installed.json has them ("-" leaves a package out). Without them, no build.
_phpcs_versions() {
  _installed_json() {
    local list=()
    [ "$1" = "-" ] || list+=("{\"name\":\"squizlabs/php_codesniffer\",\"version\":\"$1\"}")
    [ "$2" = "-" ] || list+=("{\"name\":\"drupal/coder\",\"version\":\"$2\"}")
    printf '{"packages":[%s]}\n' "$(IFS=,; echo "${list[*]}")"
  }
  mkdir -p vendor/composer
  _installed_json "$1" "$2" > vendor/composer/installed.json
  ddev exec "rm -rf ${BUILD_DIR}"
  if [ "$#" -ge 4 ]; then
    ddev exec "mkdir -p ${BUILD_DIR}/current/.module-developer ${BUILD_DIR}/current/vendor/composer && echo '{\"status\":\"built\",\"variant\":\"current\"}' > ${BUILD_DIR}/current/.module-developer/stamp.json && echo '$(_installed_json "$3" "$4")' > ${BUILD_DIR}/current/vendor/composer/installed.json"
  fi
  ddev mutagen sync >/dev/null 2>&1 || true
}

_composer_cache() {
  local dir="${COMPOSER_CACHE}/repo/https---repo.packagist.org"
  mkdir -p "${dir}"
  cat > "${dir}/provider-drupal~core.json" <<'JSON'
{"minified":"composer/2.0","packages":{"drupal/core":[
  {"name":"drupal/core","version":"12.0.0-rc1"},
  {"version":"12.0.0"},
  {"version":"11.5.0-rc1"},
  {"version":"11.4.14"},
  {"version":"11.4.2"},
  {"version":"11.3.9"},
  {"version":"10.5.3"}
]}}
JSON
}

# Write the module's .gitlab-ci.yml: the JS jobs skipped, plus the given
# variable lines.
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

# Run a command script from the project root with the php shim first on PATH,
# the fixture upstream and Composer cache, the matching defaults, and extra
# environment assignments (later ones win), so the exit code isn't flattened
# by `ddev`.
# Usage: _run_script <script> "<VAR=value …>" [<args>…]
_run_script() {
  local script="${1}" env="${2}"
  shift 2
  ddev exec "cd /var/www/html && PATH=/var/www/html/${SHIM_BIN}:\$PATH MODULE_DEVELOPER_TEMPLATES_BASE_URL=${BASE_URL} COMPOSER_CACHE_DIR=/var/www/html/${COMPOSER_CACHE} ${MATCH_ENV} ${env} bash .ddev/commands/web/${script} $*"
}

# Usage: _checks "<VAR=value …>" [<args>…]
_checks() {
  local env="${1}"
  shift
  _run_script checks "${env}" "$@" "${MODULE}"
}

# Line number (1-based) of the first output line matching a regex, or 0.
_line_of() {
  local n
  n="$(printf '%s\n' "${output}" | grep -n -m1 -E "$1" | cut -d: -f1)"
  echo "${n:-0}"
}

# ---------------------------------------------------------------------------
# Everything matches
# ---------------------------------------------------------------------------

@test "match: nothing is printed when PHP, core and the database match CI" {
  _ci_yml
  run _checks ""
  assert_success
  refute_output --partial "Environment vs CI"
  refute_output --partial "⚠"
  assert_line "Result: passed  (3 skipped, 4 passed)"
}

# ---------------------------------------------------------------------------
# PHP
# ---------------------------------------------------------------------------

@test "php: a different local PHP is a warning; counts and exit code unchanged" {
  _ci_yml
  run _checks "FAKE_PHP_VERSION=8.4"
  assert_success
  assert_line "  ⚠  PHP 8.4 here; CI uses 8.3 (_TARGET_PHP)"
  assert_line "  Local results may differ from CI. --no-env-warnings hides this."
  refute_output --partial "Drupal core 11"
  refute_output --partial "Database"
  assert_line "Result: passed  (3 skipped, 4 passed)"
}

@test "php: _TARGET_PHP set in .gitlab-ci.yml is what the local PHP is compared with" {
  _ci_yml "  _TARGET_PHP: '8.4'"
  run _checks "FAKE_PHP_VERSION=8.4"
  assert_success
  refute_output --partial "Environment vs CI"

  run _checks "FAKE_PHP_VERSION=8.3"
  assert_line "  ⚠  PHP 8.3 here; CI uses 8.4 (_TARGET_PHP)"
}

@test "php: a PHP_VERSION override on the composer job is named as such" {
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
variables:
  SKIP_ESLINT: "1"
  SKIP_STYLELINT: "1"
  SKIP_CSPELL: "1"
composer:
  variables:
    PHP_VERSION: '8.5'
YAML
  run _checks ""
  assert_success
  assert_line "  ⚠  PHP 8.3 here; CI uses 8.5 (PHP_VERSION)"
}

# ---------------------------------------------------------------------------
# Drupal core
# ---------------------------------------------------------------------------

@test "core: a different minor from the latest cached release is a warning" {
  _ci_yml
  run _checks "FAKE_DRUPAL_VERSION=11.3.9"
  assert_success
  assert_line "  ⚠  Drupal core 11.3.9 here; CI installs 11.4.14 (latest ~11.0 release in Composer's cache; CORE_STABLE)"
  assert_line "Result: passed  (3 skipped, 4 passed)"
}

@test "core: a patch-level difference from the latest cached release isn't" {
  _ci_yml
  run _checks "FAKE_DRUPAL_VERSION=11.4.2"
  assert_success
  refute_output --partial "Environment vs CI"
}

@test "core: a newer local core (dev or the next major) is a warning too" {
  _ci_yml
  run _checks "FAKE_DRUPAL_VERSION=11.5-dev"
  assert_line "  ⚠  Drupal core 11.5-dev here; CI installs 11.4.14 (latest ~11.0 release in Composer's cache; CORE_STABLE)"
  run _checks "FAKE_DRUPAL_VERSION=12.0.0"
  assert_line "  ⚠  Drupal core 12.0.0 here; CI installs 11.4.14 (latest ~11.0 release in Composer's cache; CORE_STABLE)"
}

@test "core: without Composer's release list, compared with the constraint by X.Y, and said so" {
  _ci_yml
  rm -rf "${COMPOSER_CACHE}"
  run _checks "FAKE_DRUPAL_VERSION=11.3.9"
  assert_success
  refute_output --partial "Environment vs CI"

  run _checks "FAKE_DRUPAL_VERSION=10.5.3"
  assert_success
  assert_line "  ⚠  Drupal core 10.5.3 here; CI installs ~11.0 (CORE_STABLE; no release list cached by Composer, so compared by X.Y only)"
}

@test "core: a narrower CORE_STABLE in .gitlab-ci.yml is honoured, with and without the release list" {
  _ci_yml "  CORE_STABLE: '~11.3.0'"
  run _checks "FAKE_DRUPAL_VERSION=11.4.2"
  assert_line "  ⚠  Drupal core 11.4.2 here; CI installs 11.3.9 (latest ~11.3.0 release in Composer's cache; CORE_STABLE)"

  rm -rf "${COMPOSER_CACHE}"
  run _checks "FAKE_DRUPAL_VERSION=11.4.2"
  assert_line "  ⚠  Drupal core 11.4.2 here; CI installs ~11.3.0 (CORE_STABLE; no release list cached by Composer, so compared by X.Y only)"
  run _checks "FAKE_DRUPAL_VERSION=11.3.1"
  refute_output --partial "Environment vs CI"
}

@test "core: not compared when the site has no Drupal" {
  _ci_yml
  run _checks "FAKE_DRUPAL_VERSION="
  assert_success
  refute_output --partial "Drupal core"
}

# ---------------------------------------------------------------------------
# Database
# ---------------------------------------------------------------------------

@test "database: MySQL with the same major version matches" {
  _ci_yml
  run _checks "DDEV_DATABASE=mysql:8.4"
  assert_success
  refute_output --partial "Environment vs CI"
}

@test "database: MariaDB against CI's MySQL is a mismatch" {
  _ci_yml
  run _checks "DDEV_DATABASE=mariadb:11.8"
  assert_success
  assert_line "  ⚠  Database MariaDB 11.8 here; CI uses MySQL 8 (_TARGET_DB_TYPE, _TARGET_DB_VERSION)"
  assert_line "Result: passed  (3 skipped, 4 passed)"
}

@test "database: another major version, and PostgreSQL, are mismatches" {
  _ci_yml
  run _checks "DDEV_DATABASE=mysql:5.7"
  assert_line "  ⚠  Database MySQL 5.7 here; CI uses MySQL 8 (_TARGET_DB_TYPE, _TARGET_DB_VERSION)"
  run _checks "DDEV_DATABASE=postgres:16"
  assert_line "  ⚠  Database PostgreSQL 16 here; CI uses MySQL 8 (_TARGET_DB_TYPE, _TARGET_DB_VERSION)"
}

@test "database: _TARGET_DB_TYPE/_TARGET_DB_VERSION from .gitlab-ci.yml are honoured" {
  _ci_yml "  _TARGET_DB_TYPE: mariadb" "  _TARGET_DB_VERSION: '11.8'"
  run _checks "DDEV_DATABASE=mariadb:11.8"
  refute_output --partial "Environment vs CI"
  run _checks "DDEV_DATABASE=mysql:8.0"
  assert_line "  ⚠  Database MySQL 8.0 here; CI uses MariaDB 11.8 (_TARGET_DB_TYPE, _TARGET_DB_VERSION)"
}

@test "database: SQLite in CI matches a SQLite SIMPLETEST_DB, not the DDEV database" {
  _ci_yml "  _TARGET_DB_TYPE: sqlite"
  run _checks "SIMPLETEST_DB=sqlite://localhost/sites/default/files/db.sqlite"
  refute_output --partial "Environment vs CI"
  run _checks ""
  assert_line "  ⚠  Database MySQL 8.0 here; CI uses SQLite (_TARGET_DB_TYPE, _TARGET_DB_VERSION)"
}

@test "database: without DDEV_DATABASE the server is asked" {
  _ci_yml
  # The test project runs DDEV's default database, MariaDB.
  run _checks "DDEV_DATABASE="
  assert_success
  assert_output --regexp "  ⚠  Database MariaDB [0-9]+\.[0-9.]+ here; CI uses MySQL 8 \(_TARGET_DB_TYPE, _TARGET_DB_VERSION\)"
}

@test "database: not compared when CI doesn't run the site's phpunit job" {
  _ci_yml '  SKIP_PHPUNIT: "1"'
  run _checks "DDEV_DATABASE=mariadb:11.8"
  assert_success
  refute_output --partial "Database"

  _ci_yml '  OPT_IN_TEST_CURRENT: "0"'
  run _checks "DDEV_DATABASE=mariadb:11.8"
  assert_success
  refute_output --partial "Database"
}

# ---------------------------------------------------------------------------
# Placement, exit code, flags
# ---------------------------------------------------------------------------

@test "placement: the warnings follow the last check and precede the summary" {
  _ci_yml
  run _checks "FAKE_PHP_VERSION=8.4 DDEV_DATABASE=mariadb:11.8"
  assert_success
  local last_check env divider
  last_check="$(_line_of '^── PHPUnit ')"
  env="$(_line_of '^── Environment vs CI ')"
  divider="$(_line_of '^═')"
  [ "${last_check}" -gt 0 ]
  [ "${env}" -gt "${last_check}" ]
  [ "${divider}" -gt "${env}" ]
  # Nothing about the environment inside the summary.
  [ -z "$(printf '%s\n' "${output}" | sed -n '/^═/,$p' | grep '⚠')" ]
}

@test "exit code: warnings don't change a hard failure or its counts" {
  make_shim vendor/bin/phpcs FAILING_PHPCS 1
  _ci_yml '  _PHPCS_ALLOW_FAILURE: "0"'
  run _checks "FAKE_PHP_VERSION=8.4 DDEV_DATABASE=mariadb:11.8"
  [ "${status}" -eq 1 ]
  assert_line "  ⚠  PHP 8.4 here; CI uses 8.3 (_TARGET_PHP)"
  assert_line "Result: FAILED  (1 failed, 0 warned, 4 skipped, 2 passed)"
}

@test "flags: --no-env-warnings and MODULE_DEVELOPER_ENV_WARNINGS=0 hide them; a flag beats the variable" {
  _ci_yml
  local env="FAKE_PHP_VERSION=8.4"

  run _checks "${env}" --no-env-warnings
  assert_success
  refute_output --partial "Environment vs CI"

  run _checks "${env} MODULE_DEVELOPER_ENV_WARNINGS=0"
  assert_success
  refute_output --partial "Environment vs CI"

  run _checks "${env} MODULE_DEVELOPER_ENV_WARNINGS=0" --env-warnings
  assert_success
  assert_line "  ⚠  PHP 8.4 here; CI uses 8.3 (_TARGET_PHP)"

  run _checks "${env} MODULE_DEVELOPER_ENV_WARNINGS=1" --no-env-warnings
  assert_success
  refute_output --partial "Environment vs CI"

  run _checks "${env} MODULE_DEVELOPER_ENV_WARNINGS=1"
  assert_line "  ⚠  PHP 8.4 here; CI uses 8.3 (_TARGET_PHP)"
}

# ---------------------------------------------------------------------------
# checks-fixes and the standalone commands
# ---------------------------------------------------------------------------

# Passing fixer shims for checks-fixes: phpcbf, and eslint and stylelint with
# project-root configs.
_fixer_shims() {
  make_shim vendor/bin/phpcbf SHIM_PHPCBF
  make_shim node_modules/.bin/eslint SHIM_ESLINT
  make_shim node_modules/.bin/stylelint SHIM_STYLELINT
  echo '{}' > .eslintrc.json
  echo '{}' > .stylelintrc.json
}

# Run a command script on the module on a pseudo-terminal, so its stderr is
# a terminal. Usage: _tty_script <script> "<VAR=value …>" [<args>…]
_tty_script() {
  local script="${1}" env="${2}"
  shift 2
  ddev mutagen sync >/dev/null 2>&1 || true
  ddev exec "cd /var/www/html && bash ${SHIM_BIN}/tty-run.sh '' env PATH=/var/www/html/${SHIM_BIN}:\$PATH MODULE_DEVELOPER_TEMPLATES_BASE_URL=${BASE_URL} COMPOSER_CACHE_DIR=/var/www/html/${COMPOSER_CACHE} ${MATCH_ENV} ${env} bash .ddev/commands/web/${script} $*"
}

@test "checks-fixes: PHP, core and PHP_CodeSniffer after the fixers, not the database; the flags and variable as for checks" {
  _ci_yml
  _fixer_shims
  _phpcs_versions 4.0.4 9.0.1 3.13.6 8.3.31
  local env="FAKE_PHP_VERSION=8.4 FAKE_DRUPAL_VERSION=11.2.1 DDEV_DATABASE=mariadb:11.8"
  run _run_script checks-fixes "${env}" "${MODULE}"
  assert_success
  assert_line "  ⚠  PHP 8.4 here; CI uses 8.3 (_TARGET_PHP)"
  assert_output --partial "  ⚠  Drupal core 11.2.1 here; CI installs "
  assert_line "  ⚠  PHP_CodeSniffer 4.0.4 and Coder 9.0.1 here (the site's); CI's current build has PHP_CodeSniffer 3.13.6 and Coder 8.3.31 (--fresh-current uses them)"
  assert_line "  Local results may differ from CI. --no-env-warnings hides this."
  refute_output --partial "Database"
  # Before the summary, once (the fixers don't print their own).
  [ "$(_line_of '^── Environment vs CI')" -lt "$(_line_of '^═')" ]
  [ "$(printf '%s\n' "${output}" | grep -c '^── Environment vs CI')" -eq 1 ]

  run _run_script checks-fixes "${env}" --no-env-warnings "${MODULE}"
  assert_success
  refute_output --partial "Environment vs CI"
  run _run_script checks-fixes "${env} MODULE_DEVELOPER_ENV_WARNINGS=0" "${MODULE}"
  refute_output --partial "Environment vs CI"
  run _run_script checks-fixes "${env} MODULE_DEVELOPER_ENV_WARNINGS=0" --env-warnings "${MODULE}"
  assert_line "  ⚠  PHP 8.4 here; CI uses 8.3 (_TARGET_PHP)"
  rm -rf node_modules .eslintrc.json .stylelintrc.json
}

@test "standalone: the tool's own lines after a run from a terminal; not otherwise" {
  _ci_yml
  write_tty_run "${TESTDIR}/${SHIM_BIN}"
  local env="FAKE_PHP_VERSION=8.4 FAKE_DRUPAL_VERSION=11.2.1 DDEV_DATABASE=mariadb:11.8"

  # phpstan: PHP and core.
  run _tty_script phpstan "${env}" analyse "${MODULE}"
  assert_success
  assert_output --partial "SHIM_PHPSTAN"
  assert_line "── Environment vs CI ─────────────────────────────────────────────"
  assert_line "  ⚠  PHP 8.4 here; CI uses 8.3 (_TARGET_PHP)"
  assert_output --partial "  ⚠  Drupal core 11.2.1 here; CI installs "
  assert_line "  Local results may differ from CI. MODULE_DEVELOPER_ENV_WARNINGS=0 hides this."
  refute_output --partial "Database"

  # phpunit: the database too.
  run _tty_script phpunit "${env}" "${MODULE}"
  assert_success
  assert_output --partial "  ⚠  Database MariaDB 11.8 here; CI uses MySQL 8"
  assert_line "  ⚠  PHP 8.4 here; CI uses 8.3 (_TARGET_PHP)"

  # parallel-lint: PHP only.
  run _tty_script parallel-lint "${env}" "${MODULE}"
  assert_success
  assert_line "  ⚠  PHP 8.4 here; CI uses 8.3 (_TARGET_PHP)"
  refute_output --partial "Drupal core"

  # Nothing when everything matches, with MODULE_DEVELOPER_ENV_WARNINGS=0,
  # or without a terminal.
  run _tty_script phpstan "" analyse "${MODULE}"
  assert_success
  refute_output --partial "Environment vs CI"
  run _tty_script phpstan "${env} MODULE_DEVELOPER_ENV_WARNINGS=0" analyse "${MODULE}"
  refute_output --partial "Environment vs CI"
  run _run_script phpstan "${env}" analyse "${MODULE}"
  assert_success
  refute_output --partial "Environment vs CI"

  # checks prints its block once, not one per check.
  run _tty_script checks "${env}" "${MODULE}"
  [ "$(printf '%s\n' "${output}" | grep -c '^── Environment vs CI')" -eq 1 ]
}

@test "apcu: PHPUnit gets apc.enable_cli when APCu is loaded but off; a PHP without it, or the opt-out, is a warning" {
  _ci_yml
  write_tty_run "${TESTDIR}/${SHIM_BIN}"
  cat > vendor/bin/phpunit <<'SHIM'
#!/usr/bin/env bash
echo "SHIM_PHPUNIT SCAN:${PHP_INI_SCAN_DIR-unset}"
SHIM
  chmod +x vendor/bin/phpunit
  local dir=/mnt/ddev_config/module-developer/php-apcu env
  local missing="  ⚠  APCu isn't loaded in php for the site's PHPUnit here; CI's PHP has it on (apc.enable_cli=1)"
  local off='  ⚠  APCu off for the site'"'"'s PHPUnit here, as MODULE_DEVELOPER_PHPUNIT_APCU is "0"; CI'"'"'s PHP has it on (apc.enable_cli=1)'

  # Loaded but off for the CLI (the web container's setting): the add-on's
  # ini after PHP's own scan directory, or after what PHP_INI_SCAN_DIR holds.
  run _run_script phpunit "FAKE_APCU=off" "${MODULE}"
  assert_success
  assert_line "SHIM_PHPUNIT SCAN::${dir}"
  run _run_script phpunit "FAKE_APCU=off PHP_INI_SCAN_DIR=/etc/extra" "${MODULE}"
  assert_line "SHIM_PHPUNIT SCAN:/etc/extra:${dir}"
  # Already on, not loaded, or opted out: PHP is left alone.
  for env in "FAKE_APCU=on" "FAKE_APCU=missing" "FAKE_APCU=off MODULE_DEVELOPER_PHPUNIT_APCU=0"; do
    run _run_script phpunit "${env}" "${MODULE}"
    assert_success
    assert_line "SHIM_PHPUNIT SCAN:unset"
  done

  # On its own from a terminal: the APCu line, only when PHPUnit had none.
  run _tty_script phpunit "FAKE_APCU=missing" "${MODULE}"
  assert_line "${missing}"
  run _tty_script phpunit "FAKE_APCU=off MODULE_DEVELOPER_PHPUNIT_APCU=0" "${MODULE}"
  assert_line "${off}"
  run _tty_script phpunit "FAKE_APCU=off" "${MODULE}"
  refute_output --partial "APCu"

  # checks: in the block, with the "may differ" line; not with
  # --no-env-warnings, and not when PHPUnit didn't run.
  run _checks "FAKE_APCU=missing"
  assert_success
  assert_line "${missing}"
  assert_line "  Local results may differ from CI. --no-env-warnings hides this."
  run _checks "FAKE_APCU=off MODULE_DEVELOPER_PHPUNIT_APCU=0"
  assert_line "${off}"
  run _checks "FAKE_APCU=missing" --no-env-warnings
  refute_output --partial "APCu"
  _ci_yml '  SKIP_PHPUNIT: "1"'
  run _checks "FAKE_APCU=missing"
  assert_success
  refute_output --partial "APCu"
}

# ---------------------------------------------------------------------------
# Upstream unavailable
# ---------------------------------------------------------------------------

@test "unavailable: one line says what couldn't be compared" {
  _ci_yml
  run _checks "MODULE_DEVELOPER_TEMPLATES_BASE_URL=file:///nonexistent FAKE_PHP_VERSION=8.4 DDEV_DATABASE=mariadb:11.8"
  assert_success
  assert_line "  -  PHP, Drupal core and database not compared with CI  (CI versions unknown — upstream files unavailable)"
  refute_output --partial "⚠"
  refute_output --partial "Local results may differ"
}

@test "unavailable: values the project sets itself are still compared" {
  _ci_yml "  _TARGET_PHP: '8.3'" "  _TARGET_DB_TYPE: mysql" "  _TARGET_DB_VERSION: '8'"
  run _checks "MODULE_DEVELOPER_TEMPLATES_BASE_URL=file:///nonexistent FAKE_PHP_VERSION=8.4 DDEV_DATABASE=mariadb:11.8"
  assert_success
  assert_line "  ⚠  PHP 8.4 here; CI uses 8.3 (_TARGET_PHP)"
  assert_line "  ⚠  Database MariaDB 11.8 here; CI uses MySQL 8 (_TARGET_DB_TYPE, _TARGET_DB_VERSION)"
  assert_line "  -  Drupal core not compared with CI  (CI versions unknown — upstream files unavailable)"
}

# ---------------------------------------------------------------------------
# phpcompat testVersion
# ---------------------------------------------------------------------------

@test "phpcompat: testVersion is CI's PHP (_TARGET_PHP)" {
  _ci_yml
  run _run_script phpcompat "" "${MODULE}"
  assert_success
  assert_line "PHP compatibility: testVersion 8.3- (the lowest PHP the module's CI jobs use)"
  assert_output --partial "--runtime-set testVersion 8.3- --standard=PHPCompatibility"
  refute_output --partial "8.2-"
}

@test "phpcompat: _TARGET_PHP from .gitlab-ci.yml raises it" {
  _ci_yml "  _TARGET_PHP: '8.4'"
  run _run_script phpcompat "" "${MODULE}"
  assert_success
  assert_output --partial "--runtime-set testVersion 8.4- "
}

@test "phpcompat: an opted-in variant on a lower PHP lowers it; a suppressed one doesn't" {
  _ci_yml '  OPT_IN_TEST_PREVIOUS_MAJOR: "1"'
  run _run_script phpcompat "" "${MODULE}"
  assert_success
  assert_output --partial "--runtime-set testVersion 8.1- "

  _ci_yml '  OPT_IN_TEST_PREVIOUS_MAJOR: "1"' "  CORE_PREVIOUS_STABLE: ''"
  run _run_script phpcompat "" "${MODULE}"
  assert_output --partial "--runtime-set testVersion 8.3- "

  # Max PHP is higher, so it never lowers the minimum.
  _ci_yml '  OPT_IN_TEST_MAX_PHP: "1"'
  run _run_script phpcompat "" "${MODULE}"
  assert_output --partial "--runtime-set testVersion 8.3- "
}

@test "phpcompat: a testVersion on the command line wins" {
  _ci_yml
  run _run_script phpcompat "" --runtime-set testVersion 7.4- "${MODULE}"
  assert_success
  refute_output --partial "PHP compatibility: testVersion"
  assert_output --partial "ARGS:/usr/local/phpcompat/vendor/bin/phpcs --standard=PHPCompatibility"
  assert_output --partial "--runtime-set testVersion 7.4- "
}

@test "phpcompat: with upstream unavailable, the local PHP is used and said so" {
  _ci_yml
  run _run_script phpcompat "MODULE_DEVELOPER_TEMPLATES_BASE_URL=file:///nonexistent FAKE_PHP_VERSION=8.4" "${MODULE}"
  assert_success
  assert_line "PHP compatibility: testVersion 8.4- (the local PHP; CI's PHP versions are unknown — upstream files unavailable)"
  assert_output --partial "--runtime-set testVersion 8.4- "
}

@test "phpcompat: checks --bonus passes the same testVersion" {
  _ci_yml
  run _checks "" --bonus
  assert_output --partial "--runtime-set testVersion 8.3- "
}

# ---------------------------------------------------------------------------
# Core tests missing from a dist install
# ---------------------------------------------------------------------------

# A site whose drupal/core came from dist and has no core/tests.
_dist_core() {
  rm -rf web/core/tests phpunit.xml
  mkdir -p web/core vendor/composer
  printf '{"packages":[{"name":"drupal/core","version":"12.0.0","installation-source":"%s"}]}\n' "${1:-dist}" \
    > vendor/composer/installed.json
}

@test "core tests: phpunit explains a dist install instead of the generic message" {
  _ci_yml
  _dist_core
  run _run_script phpunit "" "${MODULE}"
  [ "${status}" -eq 1 ]
  assert_output --partial "web/core/tests is missing: drupal/core was installed from its Composer"
  assert_output --partial "ddev composer config preferred-install.drupal/core source"
  assert_output --partial "ddev composer reinstall drupal/core"
  refute_output --partial "Drupal core bootstrap not found"
}

@test "core tests: checks says so in the PHPUnit line" {
  _ci_yml
  _dist_core
  run _checks ""
  assert_success
  assert_line "  -  PHPUnit  (skipped — core/tests missing: drupal/core was installed from dist; run 'ddev phpunit' for how to fix)"
}

@test "core tests: a source install without tests keeps the generic messages" {
  _ci_yml
  _dist_core source
  run _run_script phpunit "" "${MODULE}"
  [ "${status}" -eq 1 ]
  assert_output --partial "Drupal core bootstrap not found"
  run _checks ""
  assert_line "  -  PHPUnit  (skipped — Drupal test bootstrap not installed)"
}

# ---------------------------------------------------------------------------
# PHP_CodeSniffer and Coder against the current build's
# ---------------------------------------------------------------------------

@test "phpcs versions: the site's against the current build's; none when they match" {
  _ci_yml
  _phpcs_versions 4.0.4 v9.0.1 3.13.6 8.3.31
  run _checks ""
  assert_success
  assert_line "  ⚠  PHP_CodeSniffer 4.0.4 and Coder 9.0.1 here (the site's); CI's current build has PHP_CodeSniffer 3.13.6 and Coder 8.3.31 (--fresh-current uses them)"
  assert_line "  Local results may differ from CI. --no-env-warnings hides this."
  assert_line "Result: passed  (3 skipped, 4 passed)"

  # A package missing on one side.
  _phpcs_versions 3.13.6 - 3.13.6 8.3.31
  run _checks ""
  assert_line "  ⚠  PHP_CodeSniffer 3.13.6 and Coder ? here (the site's); CI's current build has PHP_CodeSniffer 3.13.6 and Coder 8.3.31 (--fresh-current uses them)"

  # Without the site's own phpcs, the image's (global) one is compared.
  _phpcs_versions 3.13.6 8.3.31 0.0.1 0.0.2
  rm -f vendor/bin/phpcs
  ddev mutagen sync >/dev/null 2>&1 || true
  run _checks ""
  assert_output --regexp "  ⚠  PHP_CodeSniffer [0-9][^ ]* and Coder [0-9][^ ]* here \(the image's\); CI's current build has PHP_CodeSniffer 0\.0\.1 and Coder 0\.0\.2 "
  refute_output --partial "(the site's)"
}

@test "phpcs versions: without a usable current build, a - line says why; SKIP_PHPCS and --no-env-warnings leave it out" {
  _ci_yml
  _phpcs_versions 4.0.4 9.0.1
  run _checks ""
  assert_success
  assert_output --partial "── Environment vs CI ──"
  assert_line "  -  PHP_CodeSniffer 4.0.4 and Coder 9.0.1 (the site's) not compared with CI  (no current build; 'ddev variants build current' makes one)"
  # A "-" line alone isn't a difference.
  refute_output --partial "Local results may differ"
  assert_line "Result: passed  (3 skipped, 4 passed)"

  ddev exec "mkdir -p ${BUILD_DIR}/current/.module-developer && echo '{\"status\":\"failed\"}' > ${BUILD_DIR}/current/.module-developer/stamp.json"
  run _checks ""
  assert_line "  -  PHP_CodeSniffer 4.0.4 and Coder 9.0.1 (the site's) not compared with CI  (the current build failed; 'ddev variants build current' remakes it)"

  _ci_yml '  SKIP_PHPCS: "1"'
  run _checks ""
  refute_output --partial "PHP_CodeSniffer"
  refute_output --partial "Environment vs CI"

  _ci_yml
  run _checks "" --no-env-warnings
  refute_output --partial "PHP_CodeSniffer"
}
