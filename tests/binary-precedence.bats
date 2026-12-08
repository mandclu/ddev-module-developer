#!/usr/bin/env bats

# Binary precedence tests: project-local binaries must win over global binaries.
#
# A single DDEV project is shared across all tests. Each test creates tiny
# executable shims in vendor/bin, node_modules/.bin, or web/core/node_modules/.bin
# and asserts the wrapper command invokes the expected shim.

load helpers

setup_file() {
  set -eu -o pipefail

  export PROJNAME="test-module-developer-binaries"
  export TESTDIR="${HOME}/tmp/bats-ddev/${PROJNAME}"
  export DIR="$(cd "$(dirname "${BATS_TEST_FILENAME}")/.." && pwd)"

  mkdir -p "${TESTDIR}"
  cd "${TESTDIR}"
  ddev config --project-type=drupal --project-name="${PROJNAME}" --docroot=web
  ddev add-on get "${DIR}"
  ddev start -y

  copy_fixture clean_module
  fake_build_setup
}

teardown_file() {
  cd "${TESTDIR}" || true
  ddev delete -Oy || true
}

setup() {
  cd "${TESTDIR}"
  rm -rf vendor node_modules web/core
  rm -f phpcs.xml phpcs.xml.dist .phpcs.xml phpstan.neon phpstan.neon.dist \
        phpstan.dist.neon rector.php rector.php.dist phpunit.xml phpunit.xml.dist \
        .eslintrc.json .stylelintrc.json
}

teardown() {
  ddev exec "find ${FAKE_DATA} -mindepth 1 -maxdepth 1 -exec rm -rf {} +" >/dev/null 2>&1 || true
  rm -f "${FAKE_MODULE}/phpstan.neon" "${FAKE_MODULE}/phpunit.xml.dist" "${FAKE_MODULE}/composer.json"
  rm -rf vendor node_modules web/core
  rm -f phpcs.xml phpcs.xml.dist .phpcs.xml phpstan.neon phpstan.neon.dist \
        phpstan.dist.neon rector.php rector.php.dist phpunit.xml phpunit.xml.dist \
        .eslintrc.json .stylelintrc.json
}

@test "phpcs: project vendor/bin binary takes precedence" {
  make_shim vendor/bin/phpcs LOCAL_PHPCS
  cat > phpcs.xml <<'XML'
<?xml version="1.0"?>
<ruleset name="Test"/>
XML

  run ddev phpcs web/modules/custom/clean_module
  assert_success
  assert_output --partial "LOCAL_PHPCS"
  assert_output --partial "ARGS:-s web/modules/custom/clean_module"
}

@test "phpcbf: project vendor/bin binary takes precedence" {
  make_shim vendor/bin/phpcbf LOCAL_PHPCBF
  cat > phpcs.xml <<'XML'
<?xml version="1.0"?>
<ruleset name="Test"/>
XML

  run ddev phpcbf web/modules/custom/clean_module
  assert_success
  assert_output --partial "LOCAL_PHPCBF"
  assert_output --partial "ARGS:web/modules/custom/clean_module"
}

@test "phpmd: project vendor/bin binary takes precedence" {
  make_shim vendor/bin/phpmd LOCAL_PHPMD

  run ddev phpmd web/modules/custom/clean_module text
  assert_success
  assert_output --partial "LOCAL_PHPMD"
  assert_output --partial "ARGS:web/modules/custom/clean_module text /mnt/ddev_config/module-developer/config/phpmd-ruleset.xml"
}

@test "phpstan: project vendor/bin binary takes precedence" {
  make_shim vendor/bin/phpstan LOCAL_PHPSTAN
  cat > phpstan.neon <<'NEON'
parameters:
  level: 0
NEON

  run ddev phpstan --version
  assert_success
  assert_output --partial "LOCAL_PHPSTAN"
  assert_output --partial "ARGS:--version"
}

@test "rector: project vendor/bin binary takes precedence" {
  make_shim vendor/bin/rector LOCAL_RECTOR
  cat > rector.php <<'PHP'
<?php
return Rector\Config\RectorConfig::configure()->withPaths([]);
PHP

  run ddev rector process --dry-run
  assert_success
  assert_output --partial "LOCAL_RECTOR"
  assert_output --partial "ARGS:process --dry-run --config=/var/www/html/rector.php"
}

@test "phpunit: project vendor/bin binary takes precedence" {
  make_shim vendor/bin/phpunit LOCAL_PHPUNIT
  cat > phpunit.xml <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<phpunit/>
XML

  run ddev phpunit --colors=never
  assert_success
  assert_output --partial "LOCAL_PHPUNIT"
  assert_output --partial "ARGS:--colors=never"
}

@test "eslint: web/core node_modules binary takes precedence over project node_modules" {
  make_shim web/core/node_modules/.bin/eslint CORE_ESLINT
  make_shim node_modules/.bin/eslint PROJECT_ESLINT
  cat > .eslintrc.json <<'JSON'
{"rules": {}}
JSON

  run ddev eslint web/modules/custom/clean_module/js/good.js
  assert_success
  assert_output --partial "CORE_ESLINT"
  refute_output --partial "PROJECT_ESLINT"
}

@test "eslint: project node_modules binary is used when core binary is absent" {
  make_shim node_modules/.bin/eslint PROJECT_ESLINT
  cat > .eslintrc.json <<'JSON'
{"rules": {}}
JSON

  run ddev eslint web/modules/custom/clean_module/js/good.js
  assert_success
  assert_output --partial "PROJECT_ESLINT"
}

@test "stylelint: web/core node_modules binary takes precedence over project node_modules" {
  make_shim web/core/node_modules/.bin/stylelint CORE_STYLELINT
  make_shim node_modules/.bin/stylelint PROJECT_STYLELINT

  run ddev stylelint --version
  assert_success
  assert_output --partial "CORE_STYLELINT"
  refute_output --partial "PROJECT_STYLELINT"
}

@test "stylelint: project node_modules binary is used when core binary is absent" {
  make_shim node_modules/.bin/stylelint PROJECT_STYLELINT

  run ddev stylelint --version
  assert_success
  assert_output --partial "PROJECT_STYLELINT"
}

# ---------------------------------------------------------------------------
# Against a variant build (MODULE_DEVELOPER_DRUPAL_ROOT, `ddev variants run`)
# ---------------------------------------------------------------------------
#
# A fake build of clean_module (see fake_build in helpers.bash) has its own
# vendor/bin shims; the site's are shims too, with project-root configs, so
# a site binary or a site shortcut showing up is a failure.

_site_shims() {
  make_shim vendor/bin/phpstan SITE_PHPSTAN
  make_shim vendor/bin/phpunit SITE_PHPUNIT
  make_shim vendor/bin/parallel-lint SITE_PARALLEL_LINT
  printf 'parameters:\n  level: 0\n' > phpstan.neon
  printf '<?xml version="1.0"?>\n<phpunit/>\n' > phpunit.xml
  ddev mutagen sync >/dev/null 2>&1 || true
}

@test "build: phpstan runs the build's phpstan on its PHP, from the module's folder in the build" {
  _site_shims
  fake_build current
  run in_container_run "${FAKE_MODULE}" "" variants run current phpstan
  assert_success
  assert_output --partial "BUILD_PHPSTAN"
  refute_output --partial "SITE_PHPSTAN"
  assert_line "PHPBIN:php8.3"
  assert_line "PWD:${FAKE_BUILD}/current/${FAKE_MODULE}"
  # CI: analyze . --autoload-file=$CI_PROJECT_DIR/vendor/autoload.php; no module
  # config, so the bundled copy of CI's assets/phpstan.neon. No mglaman
  # injection or neutralising temp neon.
  assert_line "ARGS:analyse --autoload-file=${FAKE_BUILD}/current/vendor/autoload.php --configuration=/mnt/ddev_config/module-developer/config/phpstan.neon ${FAKE_BUILD}/current/${FAKE_MODULE}"
  refute_output --partial "/tmp/phpstan-"
}

@test "build: phpstan uses the module's own phpstan.neon, found in the build's module folder" {
  printf 'parameters:\n  level: 1\n' > "${FAKE_MODULE}/phpstan.neon"
  ddev mutagen sync >/dev/null 2>&1 || true
  fake_build current
  run in_container_run "${FAKE_MODULE}" "" variants run current phpstan analyse src --no-progress
  assert_success
  assert_line "PWD:${FAKE_BUILD}/current/${FAKE_MODULE}"
  assert_line "ARGS:analyse --autoload-file=${FAKE_BUILD}/current/vendor/autoload.php ${FAKE_BUILD}/current/${FAKE_MODULE}/src --no-progress"
}

@test "build: phpstan with only flags still analyses the module, as CI always passes a path" {
  fake_build current
  run in_container_run "" "" variants run current phpstan --no-progress web/modules/custom/clean_module/src
  assert_success
  assert_line --partial "ARGS:analyse --autoload-file="
  assert_output --partial " --no-progress ${FAKE_BUILD}/current/${FAKE_MODULE}/src"
  run in_container_run "${FAKE_MODULE}" "" variants run current phpstan --no-progress
  assert_success
  assert_output --partial " --no-progress ${FAKE_BUILD}/current/${FAKE_MODULE}"
}

@test "build: phpunit runs from the build root with its bootstrap and SQLite in the build" {
  _site_shims
  fake_build current
  run in_container_run "${FAKE_MODULE}" "SIMPLETEST_DB=mysql://db:db@db/db SIMPLETEST_BASE_URL=https://site.example" variants run current phpunit
  assert_success
  assert_output --partial "BUILD_PHPUNIT"
  refute_output --partial "SITE_PHPUNIT"
  assert_line "PHPBIN:php8.3"
  assert_line "PWD:${FAKE_BUILD}/current"
  assert_line "ARGS:--bootstrap=${FAKE_BUILD}/current/web/core/tests/bootstrap.php --display-all-issues ${FAKE_BUILD}/current/${FAKE_MODULE}"
  # The developer's SIMPLETEST_DB and base URL are for the site only.
  assert_line "SIMPLETEST_DB:sqlite://localhost//var/lib/module-developer/clean_module/current/web/sites/default/files/db.sqlite"
  assert_line "SIMPLETEST_BASE_URL:unset"
  assert_line "BROWSERTEST_OUTPUT_DIRECTORY:${FAKE_BUILD}/current/web/sites/simpletest/browser_output"
  assert_output --partial "Testing the current build with SQLite"
}

@test "build: phpunit uses a copy of the module's phpunit.xml.dist at the build root, then removes it" {
  printf '<phpunit bootstrap="web/core/tests/bootstrap.php"/>\n' > "${FAKE_MODULE}/phpunit.xml.dist"
  ddev mutagen sync >/dev/null 2>&1 || true
  fake_build current
  run in_container_run "${FAKE_MODULE}" "SHIM_EXIT=3" variants run current phpunit src
  assert_failure 3
  assert_line --regexp "^ARGS:--configuration=${FAKE_BUILD}/current/\.module-developer-phpunit-[A-Za-z0-9]+\.xml ${FAKE_BUILD}/current/${FAKE_MODULE}/src\$"
  assert_line 'CONFIG:file <phpunit bootstrap="web/core/tests/bootstrap.php"/>'
  run ddev exec "ls -A ${FAKE_BUILD}/current"
  refute_output --partial ".module-developer-phpunit-"
}

@test "build: parallel-lint runs the build's binary on its PHP, over the live files" {
  _site_shims
  fake_build current
  run in_container_run "${FAKE_MODULE}" "" variants run current parallel-lint
  assert_success
  assert_output --partial "BUILD_PARALLEL_LINT"
  refute_output --partial "SITE_PARALLEL_LINT"
  assert_line "PHPBIN:php8.3"
  # parallel-lint doesn't follow symlinks, so not the build's module folder.
  assert_line "PWD:/var/www/html/${FAKE_MODULE}"
  assert_line "ARGS:-e php,module,install,theme,inc,profile --exclude vendor --exclude node_modules ."
}

@test "build: MODULE_DEVELOPER_DRUPAL_ROOT and MODULE_DEVELOPER_PHP set directly; exit codes propagate" {
  fake_build max-php
  run in_container_run "${FAKE_MODULE}" "MODULE_DEVELOPER_DRUPAL_ROOT=${FAKE_BUILD}/max-php SHIM_EXIT=5" phpstan
  assert_failure 5
  assert_line "PHPBIN:php8.5"
  assert_line "PWD:${FAKE_BUILD}/max-php/${FAKE_MODULE}"

  run in_container_run "${FAKE_MODULE}" "MODULE_DEVELOPER_DRUPAL_ROOT=${FAKE_BUILD}/max-php MODULE_DEVELOPER_PHP=8.3 SHIM_EXIT=2" parallel-lint
  assert_failure 2
  assert_line "PHPBIN:php8.3"
  assert_output --partial "BUILD_PARALLEL_LINT"

  # `variants run` always uses the build's PHP.
  run in_container_run "${FAKE_MODULE}" "MODULE_DEVELOPER_PHP=8.3" variants run max-php phpunit
  assert_success
  assert_line "PHPBIN:php8.5"
}

@test "site: MODULE_DEVELOPER_PHP runs the site's tools on that PHP" {
  _site_shims
  run in_container_run "" "MODULE_DEVELOPER_PHP=8.5" phpstan --version
  assert_success
  assert_line "PHPBIN:php8.5"
  assert_output --partial "SITE_PHPSTAN"
  run in_container_run "" "MODULE_DEVELOPER_PHP=php9.9" phpunit
  assert_failure 1
  assert_output --partial "MODULE_DEVELOPER_PHP is php9.9, and php9.9 isn't in the web container."
  run in_container_run "" "MODULE_DEVELOPER_DRUPAL_ROOT=/var/www/html" phpunit
  assert_success
  assert_output --partial "SITE_PHPUNIT"
  refute_output --partial "PHPBIN:"
}

@test "build: missing, failed, being built or not a build is refused; stale runs with a warning" {
  run in_container_run "${FAKE_MODULE}" "" variants run next-minor phpstan
  assert_failure 1
  assert_line "next-minor isn't built for clean_module. Run 'ddev variants build next-minor' first."

  fake_build current failed
  run in_container_run "${FAKE_MODULE}" "" variants run current phpstan
  assert_failure 1
  assert_output --partial "The current build of clean_module failed (composer install failed), so it can't be used."
  refute_output --partial "BUILD_PHPSTAN"

  fake_build current building
  run ddev exec "cd /var/www/html/${FAKE_MODULE} && flock ${FAKE_BUILD}/.current.lock env BASH_ENV= PATH=${FAKE_SHIMS}:\$PATH MODULE_DEVELOPER_TEMPLATES_BASE_URL=${FAKE_BASE_URL} bash /var/www/html/.ddev/commands/web/variants run current phpunit"
  assert_failure 1
  assert_output --partial "The current build of clean_module is being built right now."
  refute_output --partial "BUILD_PHPUNIT"

  run in_container_run "${FAKE_MODULE}" "MODULE_DEVELOPER_DRUPAL_ROOT=/tmp" phpstan
  assert_failure 1
  assert_output --partial "MODULE_DEVELOPER_DRUPAL_ROOT is /tmp, which isn't a variant build"

  fake_build current
  printf '{"name": "drupal/clean_module"}\n' > "${FAKE_MODULE}/composer.json"
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "${FAKE_MODULE}" "" variants run current parallel-lint
  assert_success
  assert_output --partial "Warning: the current build of clean_module is stale (composer.json changed)."
  assert_output --partial "BUILD_PARALLEL_LINT"
}

@test "build: variants run argument errors exit 2" {
  run in_container_run "${FAKE_MODULE}" "" variants run current phpcs
  assert_failure 2
  assert_output --partial "'ddev variants run' runs parallel-lint, phpstan or phpunit, not phpcs."
  run in_container_run "${FAKE_MODULE}" "" variants run current
  assert_failure 2
  run in_container_run "${FAKE_MODULE}" "" variants run nope phpstan
  assert_failure 2
  assert_output --partial "Unknown variant: nope"
}
