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
  rm -f "${FAKE_MODULE}/phpstan.neon" "${FAKE_MODULE}/phpunit.xml.dist" "${FAKE_MODULE}/composer.json" \
        "${FAKE_MODULE}/.gitlab-ci.yml" "${FAKE_MODULE}/.deprecation-ignore.txt" "${FAKE_MODULE}/phpstan-baseline.neon" \
        "${FAKE_MODULE}/phpcs.xml" "${FAKE_MODULE}/junit.xml"
  rm -rf "${FAKE_MODULE}/tests" "${FAKE_MODULE}/modules"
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
  assert_output --partial "ARGS:-s --standard=/var/www/html/phpcs.xml --report-width=120 web/modules/custom/clean_module"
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
  assert_output --partial "ARGS:--standard=/var/www/html/phpcs.xml web/modules/custom/clean_module"
}

@test "phpcs: the module's config, then the site's, then CI's default from the cache; nothing is written into the project" {
  make_shim vendor/bin/phpcs LOCAL_PHPCS
  make_shim vendor/bin/phpcbf LOCAL_PHPCBF
  local cached="/var/lib/module-developer/cache/upstream/project--gitlab_templates@default-ref/assets/phpcs.xml.dist"
  ddev exec "rm -f ${cached} ${cached}.fetched-at"

  # Neither: CI's default for the templates ref, cached in the volume.
  run in_container_run "" "" phpcs "${FAKE_MODULE}"
  assert_success
  assert_line "ARGS:-s --standard=${cached} --report-width=120 ${FAKE_MODULE}"
  [ ! -e phpcs.xml.dist ]
  run ddev exec "grep -c drupal-contrib-project ${cached}"
  assert_output "1"
  run in_container_run "${FAKE_MODULE}" "" phpcbf
  assert_line "ARGS:--standard=${cached} ."

  # The site's config comes next.
  printf '<?xml version="1.0"?>\n<ruleset name="Site"/>\n' > phpcs.xml
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "" "" phpcs "${FAKE_MODULE}"
  assert_line "ARGS:-s --standard=/var/www/html/phpcs.xml --report-width=120 ${FAKE_MODULE}"

  # The module's own config wins, from the project root, the module, or a
  # subdirectory of it; phpcs's own order of names.
  printf '<?xml version="1.0"?>\n<ruleset name="Module"/>\n' > "${FAKE_MODULE}/phpcs.xml.dist"
  printf '<?xml version="1.0"?>\n<ruleset name="Module"/>\n' > "${FAKE_MODULE}/.phpcs.xml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "" "" phpcs "${FAKE_MODULE}/src"
  assert_line "ARGS:-s --standard=/var/www/html/${FAKE_MODULE}/.phpcs.xml --report-width=120 ${FAKE_MODULE}/src"
  run in_container_run "${FAKE_MODULE}/src" "" phpcbf
  assert_line "ARGS:--standard=/var/www/html/${FAKE_MODULE}/.phpcs.xml ."

  # A --standard of your own is left alone.
  run in_container_run "" "" phpcs --standard=PSR12 "${FAKE_MODULE}"
  assert_line "ARGS:-s --report-width=120 --standard=PSR12 ${FAKE_MODULE}"
  rm -f phpcs.xml "${FAKE_MODULE}/phpcs.xml.dist" "${FAKE_MODULE}/.phpcs.xml"
}

@test "phpcs: without the templates' default, the add-on's copy is used, with a note" {
  make_shim vendor/bin/phpcs LOCAL_PHPCS
  run in_container_run "" "MODULE_DEVELOPER_TEMPLATES_BASE_URL=file:///nonexistent DDEV_MODULE_DEVELOPER_DATA_DIR=/nonexistent-md" phpcs "${FAKE_MODULE}"
  assert_success
  assert_line "ARGS:-s --standard=/mnt/ddev_config/module-developer/config/phpcs.xml --report-width=120 ${FAKE_MODULE}"
  assert_output --partial "Note: the Drupal GitLab Templates' assets/phpcs.xml.dist couldn't be downloaded and isn't cached"
}

@test "phpcs: _PHPCS_EXTRA is appended as CI does, without --report-width=120 when it sets a width" {
  make_shim vendor/bin/phpcs LOCAL_PHPCS
  printf '<?xml version="1.0"?>\n<ruleset name="Site"/>\n' > phpcs.xml
  printf 'variables:\n  _PHPCS_EXTRA: "--severity=6 -p"\n' > "${FAKE_MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "" "" phpcs "${FAKE_MODULE}"
  assert_line "ARGS:-s --standard=/var/www/html/phpcs.xml --report-width=120 --severity=6 -p ${FAKE_MODULE}"

  # The phpcs job's own variables count too.
  printf 'phpcs:\n  variables:\n    _PHPCS_EXTRA: "--report-width=80"\n' > "${FAKE_MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "${FAKE_MODULE}" "" phpcs
  assert_line "ARGS:-s --standard=/var/www/html/phpcs.xml --report-width=80 ."
  rm -f phpcs.xml
}

@test "phpstan: _PHPSTAN_LEVEL and _PHPSTAN_EXTRA go to analyse, before your own arguments, on the site and a build" {
  _site_shims
  printf 'variables:\n  _PHPSTAN_LEVEL: "3"\n  _PHPSTAN_EXTRA: "--memory-limit=1G --debug"\n' > "${FAKE_MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "" "" phpstan analyse "${FAKE_MODULE}" --level=5
  assert_success
  assert_output --partial "SITE_PHPSTAN"
  assert_line --regexp "^ARGS:.*analyse --level=3 --memory-limit=1G --debug ${FAKE_MODULE} --level=5\$"
  # Not for other subcommands.
  run in_container_run "${FAKE_MODULE}" "" phpstan clear-result-cache
  refute_output --partial "--level=3"

  # A build: the variant's own phpstan job beats the top level.
  printf 'variables:\n  _PHPSTAN_LEVEL: "3"\nphpstan (next minor):\n  variables:\n    _PHPSTAN_LEVEL: "4"\n' > "${FAKE_MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  fake_build next-minor
  run in_container_run "${FAKE_MODULE}" "" variants run next-minor phpstan
  assert_success
  assert_line --regexp "^ARGS:analyse --autoload-file=${FAKE_BUILD}/next-minor/vendor/autoload.php --configuration=[^ ]+ --level=4 ${FAKE_BUILD}/next-minor/"
  fake_build current
  run in_container_run "${FAKE_MODULE}" "" variants run current phpstan
  assert_line --regexp "^ARGS:analyse --autoload-file=[^ ]+ --configuration=[^ ]+ --level=3 "
}

@test "parallel-lint: _PARALLEL_LINT_EXTRA as CI's composer-lint job sees it: the job, the top level, then the environment" {
  make_shim vendor/bin/parallel-lint LOCAL_PARALLEL_LINT
  # The job's own variables beat the top level, and $VAR references expand.
  printf 'variables:\n  MY_FLAGS: "--show-deprecated"\n  _PARALLEL_LINT_EXTRA: "--top"\ncomposer-lint:\n  variables:\n    _PARALLEL_LINT_EXTRA: "--job $MY_FLAGS"\n' > "${FAKE_MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "" "_PARALLEL_LINT_EXTRA=--env" parallel-lint "${FAKE_MODULE}"
  assert_success
  assert_line --regexp "^ARGS:.* --job --show-deprecated ${FAKE_MODULE}\$"

  # Not set in the file: the environment.
  printf 'variables:\n  SKIP_PHPCS: "1"\n' > "${FAKE_MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "" "_PARALLEL_LINT_EXTRA=--env" parallel-lint "${FAKE_MODULE}"
  assert_line --regexp "^ARGS:.* --env ${FAKE_MODULE}\$"

  # Set to '' in the file: that beats the environment, as a set variable does in CI.
  printf 'variables:\n  _PARALLEL_LINT_EXTRA: ""\n' > "${FAKE_MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "" "_PARALLEL_LINT_EXTRA=--env" parallel-lint "${FAKE_MODULE}"
  assert_line --regexp "^ARGS:.*node_modules ${FAKE_MODULE}\$"
}

@test "lint variables: upstream's default last; an empty value counts (eslint, stylelint, cspell)" {
  local yml="/var/www/html/${FAKE_MODULE}/.gitlab-ci.yml"
  _var() {
    ddev exec "cd /var/www/html && $1 MODULE_DEVELOPER_TEMPLATES_BASE_URL=${FAKE_BASE_URL} bash -c 'source /mnt/ddev_config/module-developer/lib/init.sh && ddev_module_developer_ci_versions_ensure ${yml} && { ddev_module_developer_ci_job_env_var ${yml} $2 $3; echo \"|rc=\$?\"; }'"
  }
  printf 'variables:\n  SKIP_PHPCS: "1"\nstylelint:\n  variables:\n    _STYLELINT_EXTRA: "--job"\n' > "${FAKE_MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run _var "" eslint _ESLINT_EXTRA
  assert_output "--quiet|rc=0"
  run _var "_ESLINT_EXTRA=--env" eslint _ESLINT_EXTRA
  assert_output "--env|rc=0"
  run _var "" stylelint _STYLELINT_EXTRA
  assert_output "--job|rc=0"
  # Another job's variables don't apply.
  run _var "" cspell _STYLELINT_EXTRA
  assert_output "|rc=0"
  run _var "" cspell _CSPELL_MINWORDLENGTH
  assert_output "4|rc=0"
  run _var "" cspell _CSPELL_NOT_A_VARIABLE
  assert_output "|rc=1"

  # `_ESLINT_EXTRA: ''`, as upstream suggests for seeing warnings, gives no --quiet.
  printf 'eslint:\n  variables:\n    _ESLINT_EXTRA: ""\n' > "${FAKE_MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run _var "_ESLINT_EXTRA=--env" eslint _ESLINT_EXTRA
  assert_output "|rc=0"
}

@test "cspell: _CSPELL_EXTRA and _CSPELL_SHOW_PROGRESS reach the cspell command line, as in CI" {
  make_shim web/core/node_modules/.bin/cspell CORE_CSPELL
  printf 'cspell:\n  variables:\n    _CSPELL_EXTRA: "--no-color --unique"\n' > "${FAKE_MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "${FAKE_MODULE}" "" cspell README.md
  assert_success
  assert_output --partial "CORE_CSPELL"
  assert_line "ARGS:-c .cspell.json --show-suggestions --show-context --no-progress --no-color --unique README.md"

  printf 'variables:\n  _CSPELL_SHOW_PROGRESS: "1"\n' > "${FAKE_MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "${FAKE_MODULE}" "" cspell README.md
  assert_line "ARGS:-c .cspell.json --show-suggestions --show-context README.md"
  [ ! -e "${FAKE_MODULE}/.cspell.json" ]
}

@test "cspell: prepare-cspell.php and .cspell.json come from the upstream cache, also offline; none at all is an error" {
  make_shim web/core/node_modules/.bin/cspell CORE_CSPELL
  run in_container_run "${FAKE_MODULE}" "" cspell README.md
  assert_success
  assert_output --partial "CORE_CSPELL"
  run ddev exec "find ${FAKE_DATA}/cache -path '*/scripts/prepare-cspell.php' -o -path '*/assets/.cspell.json' | sort"
  assert_line --regexp "/assets/\.cspell\.json\$"
  assert_line --regexp "/scripts/prepare-cspell\.php\$"
  [ ! -e "${FAKE_MODULE}/.cspell.json" ]

  # Offline, with the cache expired: the cached copies.
  run in_container_run "${FAKE_MODULE}" "MODULE_DEVELOPER_TEMPLATES_BASE_URL=file:///nonexistent MODULE_DEVELOPER_UPSTREAM_CACHE_TTL=0" cspell README.md
  assert_success
  assert_output --partial "CORE_CSPELL"

  # Offline with no cache: an error, cspell doesn't run, and nothing is left behind.
  run in_container_run "${FAKE_MODULE}" "MODULE_DEVELOPER_TEMPLATES_BASE_URL=file:///nonexistent DDEV_MODULE_DEVELOPER_DATA_DIR=/nonexistent-md" cspell README.md
  assert_failure
  assert_output --partial "couldn't get the GitLab Templates' scripts/prepare-cspell.php"
  refute_output --partial "CORE_CSPELL"
  [ ! -e "${FAKE_MODULE}/.cspell.json" ]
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

@test "build: phpstan includes the module's baseline with the bundled config, and removes the temporary config" {
  printf 'parameters:\n  ignoreErrors: []\n' > "${FAKE_MODULE}/phpstan-baseline.neon"
  ddev mutagen sync >/dev/null 2>&1 || true
  fake_build current
  # The build's phpstan prints the config it was given.
  ddev exec "printf '%s\n' '#!/usr/bin/env bash' 'for a in \"\$@\"; do case \"\$a\" in --configuration=*) echo \"CONFIG:\$a\"; cat \"\${a#--configuration=}\";; esac; done' > ${FAKE_BUILD}/current/vendor/bin/phpstan"
  run in_container_run "${FAKE_MODULE}" "" variants run current phpstan
  assert_success
  assert_line --regexp "^CONFIG:--configuration=/tmp/phpstan-[A-Za-z0-9]+\.neon$"
  assert_line "  - /mnt/ddev_config/module-developer/config/phpstan.neon"
  assert_line "  - ${FAKE_BUILD}/current/${FAKE_MODULE}/phpstan-baseline.neon"
  run ddev exec "ls /tmp | grep -c '^phpstan-' || true"
  assert_output "0"
  rm -f "${FAKE_MODULE}/phpstan-baseline.neon"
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

@test "build: a flags-only run still gets the module, unless the flags choose the tests (--testsuite) or a value only looks like a path" {
  printf '<x/>\n' > "${FAKE_MODULE}/junit.xml"
  printf 'parameters:\n  level: 1\n' > "${FAKE_MODULE}/phpstan.neon"
  ddev mutagen sync >/dev/null 2>&1 || true
  fake_build current
  # An existing file as an option's value isn't the path to test or analyse.
  run in_container_run "${FAKE_MODULE}" "" variants run current phpunit --log-junit junit.xml
  assert_success
  assert_line --regexp "^ARGS:.* --log-junit [^ ]*junit\.xml ${FAKE_BUILD}/current/${FAKE_MODULE}\$"
  run in_container_run "${FAKE_MODULE}" "" variants run current phpstan -c phpstan.neon
  assert_success
  assert_line --regexp "^ARGS:analyse .* -c [^ ]*phpstan\.neon ${FAKE_BUILD}/current/${FAKE_MODULE}\$"
  # --testsuite chooses the tests: a path would make PHPUnit ignore it.
  run in_container_run "${FAKE_MODULE}" "" variants run current phpunit --testsuite unit
  assert_success
  assert_line --regexp "^ARGS:.* --testsuite unit\$"
}

@test "build: phpunit runs from the build root with its bootstrap and a database of its own" {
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
  assert_line "SIMPLETEST_DB:mysql://db:db@db/variant_clean_module__current"
  # The base URL is the build's own server, under /web as in CI.
  assert_line --regexp "^SIMPLETEST_BASE_URL:http://web:[0-9]+/web$"
  refute_output --partial "site.example"
  assert_line "BROWSERTEST_OUTPUT_DIRECTORY:${FAKE_BUILD}/current/web/sites/simpletest/browser_output"
  assert_output --regexp "Testing the current build with the (MariaDB|MySQL) [0-9.]+ database variant_clean_module__current"
  # APCu for the CLI, as CI's PHP has it: the web container's PHP loads APCu
  # with apc.enable_cli 0, so the add-on's ini follows PHP's own scan
  # directory (the empty entry).
  assert_line "PHP_INI_SCAN_DIR::/mnt/ddev_config/module-developer/php-apcu"
  run in_container_run "${FAKE_MODULE}" "MODULE_DEVELOPER_PHPUNIT_APCU=0" variants run current phpunit
  assert_success
  assert_line "PHP_INI_SCAN_DIR:unset"
  ddev exec "mysql --no-defaults -h db -u root --password=root -e 'DROP DATABASE IF EXISTS variant_clean_module__current'"
}

@test "build: phpunit uses a copy of the module's phpunit.xml.dist at the build root with _PHPUNIT_CONCURRENT 0, then removes it; run-tests.sh doesn't" {
  printf '<phpunit bootstrap="web/core/tests/bootstrap.php"/>\n' > "${FAKE_MODULE}/phpunit.xml.dist"
  printf 'phpunit:\n  variables:\n    _PHPUNIT_CONCURRENT: "0"\n' > "${FAKE_MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  fake_build current
  run in_container_run "${FAKE_MODULE}" "SHIM_EXIT=3" variants run current phpunit src
  assert_failure 3
  assert_line --regexp "^ARGS:--configuration=${FAKE_BUILD}/current/\.module-developer-phpunit-[A-Za-z0-9]+\.xml ${FAKE_BUILD}/current/${FAKE_MODULE}/src\$"
  assert_line 'CONFIG:file <phpunit bootstrap="web/core/tests/bootstrap.php"/>'
  run ddev exec "ls -A ${FAKE_BUILD}/current"
  refute_output --partial ".module-developer-phpunit-"

  # CI's default, run-tests.sh, runs PHPUnit with core's config only.
  rm -f "${FAKE_MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "${FAKE_MODULE}" "" variants run current phpunit src
  assert_success
  assert_output --partial "the module's phpunit.xml.dist isn't used: run-tests.sh (_PHPUNIT_CONCURRENT 1) runs PHPUnit with core's phpunit.xml.dist"
  refute_line --partial 'CONFIG:file <phpunit bootstrap="web/core/tests/bootstrap.php"/>'
}

# Core's phpunit.xml.dist (with a <source> and core's own suites), its
# version and its .deprecation-ignore.txt in a fake build, and Unit, Kernel
# and Functional tests in the live module (Kernel in a submodule too).
_core_config() {
  local variant="$1" version="$2"
  ddev exec "set -e; C=${FAKE_BUILD}/${variant}/web/core; mkdir -p \$C/lib
    printf '<?xml version=\"1.0\"?>\n<phpunit bootstrap=\"tests/bootstrap.php\"><source ignoreSuppressionOfDeprecations=\"true\"><include><directory>./lib</directory></include></source><testsuites><testsuite name=\"unit\"><directory>./tests</directory></testsuite></testsuites></phpunit>\n' > \$C/phpunit.xml.dist
    printf '<?php\nclass Drupal {\n  const VERSION = \x27${version}\x27;\n}\n' > \$C/lib/Drupal.php
    echo 'core-pattern' > \$C/.deprecation-ignore.txt"
}

_module_tests() {
  local d
  for d in tests/src/Unit tests/src/Kernel tests/src/Functional tests/src/FunctionalJavascript modules/sub/tests/src/Kernel; do
    mkdir -p "${FAKE_MODULE}/${d}"
    printf '<?php\n' > "${FAKE_MODULE}/${d}/Some${d##*/}Test.php"
  done
  ddev mutagen sync >/dev/null 2>&1 || true
}

@test "build: phpunit runs core's phpunit.xml.dist limited to the module's tests, with run-tests.sh's 11.5 deprecation flags" {
  _module_tests
  fake_build current
  _core_config current 11.5.0-dev
  run in_container_run "${FAKE_MODULE}" "" variants run current phpunit
  assert_success
  # Upstream's PHPUNIT_FAIL_ON_PHPUNIT_DEPRECATION: '0' leaves out
  # --fail-on-phpunit-deprecation, as in CI.
  assert_line --regexp "^ARGS:--configuration=${FAKE_BUILD}/current/web/core/\.module-developer-phpunit-[A-Za-z0-9]+\.xml --bootstrap=${FAKE_BUILD}/current/web/core/tests/bootstrap.php --display-all-issues --fail-on-deprecation\$"
  # Core's config as it is (its <source> reports @trigger_error deprecations),
  # with one suite of the module, less its FunctionalJavascript tests (the
  # test project has no WebDriver).
  assert_output --partial '<source ignoreSuppressionOfDeprecations="true">'
  assert_output --partial "<testsuite name=\"module-developer\"><directory>${FAKE_BUILD}/current/${FAKE_MODULE}</directory><exclude>${FAKE_BUILD}/current/${FAKE_MODULE}/tests/src/FunctionalJavascript</exclude></testsuite>"
  refute_output --partial '<testsuite name="unit">'
  assert_output --partial "Not run against a build: 1 FunctionalJavascript test classes (they need Selenium"
  assert_line "SYMFONY_DEPRECATIONS_HELPER:unset"
  run ddev exec "ls -A ${FAKE_BUILD}/current/web/core"
  refute_output --partial ".module-developer-phpunit-"

  # The environment beats upstream's default; the file beats both.
  run in_container_run "${FAKE_MODULE}" "PHPUNIT_FAIL_ON_PHPUNIT_DEPRECATION=1" variants run current phpunit
  assert_line --regexp "^ARGS:.* --fail-on-deprecation --fail-on-phpunit-deprecation\$"
  printf 'phpunit:\n  variables:\n    PHPUNIT_FAIL_ON_PHPUNIT_DEPRECATION: "1"\n' > "${FAKE_MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "${FAKE_MODULE}" "PHPUNIT_FAIL_ON_PHPUNIT_DEPRECATION=0" variants run current phpunit
  assert_line --regexp "^ARGS:.* --fail-on-deprecation --fail-on-phpunit-deprecation\$"
}

@test "build: a variant's own phpunit job sets the deprecation variables for its build" {
  _module_tests
  fake_build next-minor
  _core_config next-minor 11.5.0-dev
  printf 'variables:\n  OPT_IN_TEST_NEXT_MINOR: "1"\nphpunit (next minor):\n  variables:\n    PHPUNIT_FAIL_ON_PHPUNIT_DEPRECATION: "1"\n' > "${FAKE_MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "${FAKE_MODULE}" "" variants run next-minor phpunit
  assert_success
  assert_line --regexp "^ARGS:.* --fail-on-deprecation --fail-on-phpunit-deprecation\$"
  # The job of another variant doesn't apply.
  fake_build current
  _core_config current 11.5.0-dev
  run in_container_run "${FAKE_MODULE}" "" variants run current phpunit
  assert_line --regexp "^ARGS:.* --display-all-issues --fail-on-deprecation\$"
}

@test "build: on core 11.4, SYMFONY_DEPRECATIONS_HELPER defaults to disabled and adds no flags; the job's variables apply" {
  _module_tests
  fake_build current
  _core_config current 11.4.14
  run in_container_run "${FAKE_MODULE}" "" variants run current phpunit
  assert_success
  assert_line --regexp "^ARGS:--configuration=[^ ]+ --bootstrap=[^ ]+ --display-all-issues\$"
  assert_line "SYMFONY_DEPRECATIONS_HELPER:disabled"

  # Set by the project, the helper turns run-tests.sh's flags on; the
  # phpunit job's PHPUNIT_FAIL_ON_PHPUNIT_DEPRECATION beats the environment.
  printf 'variables:\n  SYMFONY_DEPRECATIONS_HELPER: "max[self]=0"\nphpunit:\n  variables:\n    PHPUNIT_FAIL_ON_PHPUNIT_DEPRECATION: "false"\n' > "${FAKE_MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "${FAKE_MODULE}" "PHPUNIT_FAIL_ON_PHPUNIT_DEPRECATION=1" variants run current phpunit
  assert_success
  assert_line --regexp "^ARGS:--configuration=[^ ]+ --bootstrap=[^ ]+ --display-all-issues --fail-on-deprecation\$"
  assert_line "SYMFONY_DEPRECATIONS_HELPER:max[self]=0"
}

@test "build: phpunit runs named test files as given, merges .deprecation-ignore.txt, and leaves a --configuration alone" {
  _module_tests
  echo 'module-pattern' > "${FAKE_MODULE}/.deprecation-ignore.txt"
  ddev mutagen sync >/dev/null 2>&1 || true
  fake_build current
  _core_config current 11.5.0-dev
  run in_container_run "${FAKE_MODULE}" "SHIM_EXIT=1" variants run current phpunit tests/src/Functional/SomeFunctionalTest.php
  assert_failure 1
  assert_output --partial "<testsuite name=\"module-developer\"><file>${FAKE_BUILD}/current/${FAKE_MODULE}/tests/src/Functional/SomeFunctionalTest.php</file></testsuite>"
  refute_output --partial "Not run against a build"
  # As CI: the module's file with core's appended, at the build root.
  run ddev exec "test ! -L ${FAKE_BUILD}/current/.deprecation-ignore.txt && cat ${FAKE_BUILD}/current/.deprecation-ignore.txt"
  assert_success
  assert_output "module-pattern
core-pattern"

  run in_container_run "${FAKE_MODULE}" "" variants run current phpunit --configuration=mine.xml
  assert_success
  assert_line --regexp "^ARGS:--bootstrap=[^ ]+ --display-all-issues --configuration=mine.xml ${FAKE_BUILD}/current/${FAKE_MODULE}\$"
}

@test "build: a module with only FunctionalJavascript tests and no WebDriver runs nothing and says so" {
  mkdir -p "${FAKE_MODULE}/tests/src/FunctionalJavascript"
  printf '<?php\n' > "${FAKE_MODULE}/tests/src/FunctionalJavascript/OnlyTest.php"
  ddev mutagen sync >/dev/null 2>&1 || true
  fake_build current
  _core_config current 11.5.0-dev
  run in_container_run "${FAKE_MODULE}" "" variants run current phpunit
  assert_success
  assert_output --partial "Not run against a build: 1 FunctionalJavascript test classes"
  assert_output --partial "There are no other tests to run."
  refute_output --partial "BUILD_PHPUNIT"
}

@test "build: _PHPUNIT_TESTGROUPS and _RUNTESTS_EXTRA's --types and --suppress-deprecations choose and run the tests as CI does" {
  _module_tests
  fake_build current
  _core_config current 11.5.0-dev
  printf 'variables:\n  _PHPUNIT_TESTGROUPS: "my_group, other"\n  _RUNTESTS_EXTRA: "--types PHPUnit-Unit,PHPUnit-Kernel --suppress-deprecations --concurrency 4 --class Foo"\n' > "${FAKE_MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "${FAKE_MODULE}" "" variants run current phpunit
  assert_success
  # The group (spaces removed, as CI does); no deprecation flags.
  assert_line --regexp "^ARGS:--configuration=${FAKE_BUILD}/current/web/core/\.module-developer-phpunit-[A-Za-z0-9]+\.xml --bootstrap=[^ ]+ --display-all-issues --group my_group,other\$"
  assert_line "SYMFONY_DEPRECATIONS_HELPER:disabled"
  # Unit and Kernel only: Functional and FunctionalJavascript are left out,
  # and FunctionalJavascript isn't reported as needing a WebDriver.
  assert_output --partial "<testsuite name=\"module-developer\"><directory>${FAKE_BUILD}/current/${FAKE_MODULE}</directory><exclude>${FAKE_BUILD}/current/${FAKE_MODULE}/tests/src/Functional</exclude><exclude>${FAKE_BUILD}/current/${FAKE_MODULE}/tests/src/FunctionalJavascript</exclude></testsuite>"
  refute_output --partial "Not run against a build"
  assert_output --partial "only the tests in tests/src/Unit, tests/src/Kernel run, as in CI."
  assert_output --partial "Not applied here from _RUNTESTS_EXTRA (no PHPUnit equivalent): --class Foo."
  refute_output --partial "--concurrency"

  # A named test file runs as given, without CI's group.
  run in_container_run "${FAKE_MODULE}" "" variants run current phpunit tests/src/Functional/SomeFunctionalTest.php
  assert_success
  assert_output --partial "CI's --group my_group,other isn't added: the arguments choose the tests"
  assert_line --regexp "^ARGS:--configuration=[^ ]+ --bootstrap=[^ ]+ --display-all-issues\$"
  assert_output --partial "<file>${FAKE_BUILD}/current/${FAKE_MODULE}/tests/src/Functional/SomeFunctionalTest.php</file>"

  # Only FunctionalJavascript: nothing CI runs, so nothing runs.
  printf 'variables:\n  _RUNTESTS_EXTRA: "--types PHPUnit-FunctionalJavascript"\n' > "${FAKE_MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "${FAKE_MODULE}" "" variants run current phpunit
  assert_success
  assert_output --partial "Not run against a build: 1 FunctionalJavascript test classes"
  refute_output --partial "BUILD_PHPUNIT"
}

@test "build: _PHPUNIT_CONCURRENT 0 runs as CI's phpunit binary mode: _PHPUNIT_EXTRA as is, no run-tests.sh flags, core's config without <source>" {
  _module_tests
  fake_build current
  _core_config current 11.5.0-dev
  printf 'phpunit:\n  variables:\n    _PHPUNIT_CONCURRENT: "0"\n    _PHPUNIT_TESTGROUPS: g\n    _PHPUNIT_EXTRA: "--testdox --stop-on-failure"\n' > "${FAKE_MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "${FAKE_MODULE}" "" variants run current phpunit
  assert_success
  assert_line --regexp "^ARGS:--configuration=[^ ]+ --bootstrap=[^ ]+ --display-all-issues --group g --testdox --stop-on-failure\$"
  refute_output --partial "<source"
  assert_output --partial "<testsuite name=\"module-developer\">"
}

# A run-tests.sh in <variant>'s build, which prints its arguments and the
# environment CI's job sets, then exits with SHIM_EXIT.
_runtests_shim() {
  ddev exec "set -e; S=${FAKE_BUILD}/$1/web/core/scripts; mkdir -p \$S
    printf '%s\n' '#!/usr/bin/env bash' 'echo RUNTESTS' 'echo \"PWD:\$(pwd)\"' 'echo \"ARGS:\$*\"' \
      'echo \"SYMFONY_DEPRECATIONS_HELPER:\${SYMFONY_DEPRECATIONS_HELPER-unset}\"' \
      'echo \"PHPUNIT_FAIL_ON_PHPUNIT_DEPRECATION:\${PHPUNIT_FAIL_ON_PHPUNIT_DEPRECATION-unset}\"' \
      'echo \"PATH_PHP:\$(readlink \"\$(command -v php)\")\"' \
      'while [ \$# -gt 0 ]; do [ \"\$1\" != --url ] || url=\"\$2\"; shift; done' \
      'echo \"SERVED:\$(curl -s --max-time 5 \"\$url/\" 2>/dev/null)\"' \
      'exit \${SHIM_EXIT:-0}' > \$S/run-tests.sh
    chmod +x \$S/run-tests.sh"
}

# The module's tests, without FunctionalJavascript (the test project has no
# WebDriver).
_module_tests_no_js() {
  local d
  for d in tests/src/Unit tests/src/Kernel; do
    mkdir -p "${FAKE_MODULE}/${d}"
    printf '<?php\n' > "${FAKE_MODULE}/${d}/Some${d##*/}Test.php"
  done
  ddev mutagen sync >/dev/null 2>&1 || true
}

@test "build: run-tests.sh runs as CI's phpunit job runs it, for the module's folder, at most 4 at a time" {
  _module_tests_no_js
  fake_build current
  _core_config current 11.4.14
  _runtests_shim current
  local B="${FAKE_BUILD}/current" P="${FAKE_BUILD}/current/${FAKE_MODULE}"
  run in_container_run "${FAKE_MODULE}" "" variants run current phpunit
  assert_success
  assert_line "RUNTESTS"
  assert_line "PWD:${B}"
  # CI's arguments in CI's order: no --php from core 11.4; CI's
  # _CONCURRENCY_THREADS (8) capped at 4; the build's database and server.
  assert_line --regexp "^ARGS:--concurrency 4 --repeat 1 --sqlite sites/default/files/\.sqlite --dburl [^ ]+ --url http://web:[0-9]+/web --xml ${B}/web/sites/default/files/simpletest --keep-results --verbose --non-html --directory ${P}\$"
  assert_line "SERVED:SERVED_BY:php8.3 SCRIPT_NAME:/web/index.php"
  # PHPUnit's '#!/usr/bin/env php' finds the build's PHP first.
  assert_line --regexp "^PATH_PHP:/.*php8\.3\$"
  # Core up to 11.4: CI's default, so run-tests.sh adds no deprecation flags.
  assert_line "SYMFONY_DEPRECATIONS_HELPER:disabled"
  assert_line "PHPUNIT_FAIL_ON_PHPUNIT_DEPRECATION:0"
  assert_output --partial "Running core's run-tests.sh, as CI's phpunit job does (_PHPUNIT_CONCURRENT 1), with --concurrency 4 (CI's _CONCURRENCY_THREADS is 8; at most MODULE_DEVELOPER_RUNTESTS_CONCURRENCY, 4)."
  refute_line "BUILD_PHPUNIT"

  # The exit code is run-tests.sh's.
  run in_container_run "${FAKE_MODULE}" "SHIM_EXIT=2" variants run current phpunit
  assert_failure 2

  # Up to core 11.3: --php; groups without --directory (not --all), after
  # _RUNTESTS_EXTRA; CI's concurrency when it is lower; the setting lowers it.
  _core_config current 11.3.5
  printf 'phpunit:\n  variables:\n    _PHPUNIT_TESTGROUPS: "a, b"\n    _RUNTESTS_EXTRA: "--types PHPUnit-Unit"\n    _CONCURRENCY_THREADS: "2"\n' > "${FAKE_MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "${FAKE_MODULE}" "" variants run current phpunit
  assert_success
  assert_line --regexp "^ARGS:--php [^ ]*php8\.3 --concurrency 2 .* --non-html --types PHPUnit-Unit a,b\$"
  run in_container_run "${FAKE_MODULE}" "MODULE_DEVELOPER_RUNTESTS_CONCURRENCY=1" variants run current phpunit
  assert_line --regexp "^ARGS:--php [^ ]+ --concurrency 1 "
  run in_container_run "${FAKE_MODULE}" "MODULE_DEVELOPER_RUNTESTS_CONCURRENCY=x" variants run current phpunit
  assert_output --partial "MODULE_DEVELOPER_RUNTESTS_CONCURRENCY is 'x', not a whole number above 0; using 4."
}

@test "build: one file or directory runs run-tests.sh on it; PHPUnit options or two paths run the phpunit binary, with a note" {
  _module_tests_no_js
  fake_build current
  _core_config current 11.4.14
  _runtests_shim current
  printf 'phpunit:\n  variables:\n    _PHPUNIT_TESTGROUPS: g\n' > "${FAKE_MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  local P="${FAKE_BUILD}/current/${FAKE_MODULE}"
  run in_container_run "${FAKE_MODULE}" "" variants run current phpunit tests/src/Unit
  assert_success
  assert_line --regexp "^ARGS:.* --non-html --directory ${P}/tests/src/Unit\$"
  assert_output --partial "CI's _PHPUNIT_TESTGROUPS (g) isn't passed to run-tests.sh: the arguments choose the tests (${P}/tests/src/Unit)."
  run in_container_run "${FAKE_MODULE}" "" variants run current phpunit tests/src/Unit/SomeUnitTest.php
  assert_line --regexp "^ARGS:.* --non-html --file ${P}/tests/src/Unit/SomeUnitTest.php\$"

  run in_container_run "${FAKE_MODULE}" "" variants run current phpunit --filter testFoo
  assert_success
  assert_line "BUILD_PHPUNIT"
  refute_line "RUNTESTS"
  assert_output --partial "CI's phpunit job runs core's run-tests.sh (_PHPUNIT_CONCURRENT 1); the phpunit binary runs here instead, because the arguments are PHPUnit's (--filter)."
  run in_container_run "${FAKE_MODULE}" "" variants run current phpunit tests/src/Unit tests/src/Kernel
  assert_line "BUILD_PHPUNIT"
  assert_output --partial "the phpunit binary runs here instead, because run-tests.sh takes one file or directory."

  # FunctionalJavascript tests and no WebDriver: the binary, which leaves
  # them out.
  mkdir -p "${FAKE_MODULE}/tests/src/FunctionalJavascript"
  printf '<?php\n' > "${FAKE_MODULE}/tests/src/FunctionalJavascript/SomeJsTest.php"
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "${FAKE_MODULE}" "" variants run current phpunit
  assert_line "BUILD_PHPUNIT"
  assert_output --partial "the phpunit binary runs here instead, so that the FunctionalJavascript tests, which need a WebDriver, can be left out."
  assert_output --partial "Not run against a build: 1 FunctionalJavascript test classes"
}

@test "build and site: an _PHPUNIT_EXTRA or _RUNTESTS_EXTRA for the wrong runner fails as CI's job does; _PHPUNIT_EXTRA is copied for run-tests.sh" {
  _module_tests
  fake_build current
  _core_config current 11.5.0-dev
  printf 'variables:\n  _PHPUNIT_CONCURRENT: "0"\n  _PHPUNIT_EXTRA: "--types PHPUnit-Unit"\n' > "${FAKE_MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "${FAKE_MODULE}" "" variants run current phpunit
  assert_failure 1
  assert_output --partial "ERROR: _PHPUNIT_EXTRA ('--types PHPUnit-Unit') contains run-tests.sh option(s), not supported by the 'phpunit' binary."
  refute_output --partial "BUILD_PHPUNIT"

  printf 'variables:\n  _RUNTESTS_EXTRA: "--filter Foo"\n' > "${FAKE_MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  make_shim vendor/bin/phpunit SITE_PHPUNIT
  run in_container_run "" "" phpunit "${FAKE_MODULE}"
  assert_failure 1
  assert_output --partial "ERROR: _RUNTESTS_EXTRA ('--filter Foo') contains 'phpunit' binary option(s), not supported by run-tests.sh."
  refute_output --partial "SITE_PHPUNIT"

  # CI's backwards-compatible copy: phpunit-only options dropped, --types kept.
  printf 'variables:\n  _PHPUNIT_EXTRA: "--testdox --types PHPUnit-Unit"\n' > "${FAKE_MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "${FAKE_MODULE}" "" variants run current phpunit
  assert_success
  assert_output --regexp "so CI copies it to _RUNTESTS_EXTRA as ' ?--types PHPUnit-Unit'"
  assert_output --partial "<exclude>${FAKE_BUILD}/current/${FAKE_MODULE}/tests/src/Kernel</exclude>"
  refute_line --regexp "^ARGS:.*--testdox"
}

@test "site: CI's --group and --types apply, through a copy of core's config that is removed afterwards" {
  _module_tests
  mkdir -p web/core/tests web/core/lib vendor/behat/mink vendor/bin
  echo '<?php' > web/core/tests/bootstrap.php
  printf '<?xml version="1.0"?>\n<phpunit><source><include><directory>./lib</directory></include></source></phpunit>\n' > web/core/phpunit.xml.dist
  printf '<?php\nclass Drupal {\n  const VERSION = \x2711.5.2\x27;\n}\n' > web/core/lib/Drupal.php
  cat > vendor/bin/phpunit <<'SHIM'
#!/usr/bin/env bash
echo "SITE_PHPUNIT"
echo "ARGS:$*"
for a in "$@"; do
  case "$a" in --configuration=*) echo "CONFIG:file $(tr -d '\n' < "${a#--configuration=}")" ;; esac
done
SHIM
  chmod +x vendor/bin/phpunit
  printf 'variables:\n  _PHPUNIT_TESTGROUPS: my_group\n  _RUNTESTS_EXTRA: "--types PHPUnit-Unit"\n' > "${FAKE_MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "" "" phpunit "${FAKE_MODULE}"
  assert_success
  assert_line --regexp "^ARGS:--configuration=/var/www/html/web/core/\.module-developer-phpunit-[A-Za-z0-9]+\.xml --bootstrap=/var/www/html/web/core/tests/bootstrap.php --display-all-issues --fail-on-deprecation --group my_group\$"
  assert_output --partial "<source>"
  assert_output --partial "<directory>/var/www/html/${FAKE_MODULE}</directory>"
  assert_output --partial "<exclude>/var/www/html/${FAKE_MODULE}/tests/src/Kernel</exclude>"
  assert_output --partial "<exclude>/var/www/html/${FAKE_MODULE}/modules/sub/tests/src/Kernel</exclude>"
  run ddev exec "ls -A /var/www/html/web/core"
  refute_output --partial ".module-developer-phpunit-"

  # Without --types, core's config in place, as before, with the group.
  printf 'variables:\n  _PHPUNIT_TESTGROUPS: my_group\n' > "${FAKE_MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "" "" phpunit "${FAKE_MODULE}"
  assert_success
  assert_line "ARGS:--configuration=/var/www/html/web/core/phpunit.xml.dist --bootstrap=/var/www/html/web/core/tests/bootstrap.php --display-all-issues --fail-on-deprecation --group my_group ${FAKE_MODULE}"
}

@test "site: without a project phpunit.xml, phpunit uses core's phpunit.xml.dist and run-tests.sh's deprecation flags" {
  make_shim vendor/bin/phpunit SITE_PHPUNIT
  mkdir -p web/core/tests web/core/lib vendor/behat/mink
  echo '<?php' > web/core/tests/bootstrap.php
  printf '<?xml version="1.0"?>\n<phpunit/>\n' > web/core/phpunit.xml.dist
  printf '<?php\nclass Drupal {\n  const VERSION = \x2711.5.2\x27;\n}\n' > web/core/lib/Drupal.php
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "" "" phpunit "${FAKE_MODULE}"
  assert_success
  assert_output --partial "SITE_PHPUNIT"
  assert_output --partial "ARGS:--configuration=/var/www/html/web/core/phpunit.xml.dist --bootstrap=/var/www/html/web/core/tests/bootstrap.php --display-all-issues --fail-on-deprecation ${FAKE_MODULE}"
  refute_output --partial "default variables couldn't be read"

  # Without the upstream files, their default can't apply, and a note says so.
  run in_container_run "" "MODULE_DEVELOPER_TEMPLATES_BASE_URL=file:///nonexistent DDEV_MODULE_DEVELOPER_DATA_DIR=/nonexistent-md" phpunit "${FAKE_MODULE}"
  assert_success
  assert_output --partial "ARGS:--configuration=/var/www/html/web/core/phpunit.xml.dist --bootstrap=/var/www/html/web/core/tests/bootstrap.php --display-all-issues --fail-on-deprecation --fail-on-phpunit-deprecation ${FAKE_MODULE}"
  assert_output --partial "Note: the Drupal GitLab Templates' default variables couldn't be read"

  printf '<?php\nclass Drupal {\n  const VERSION = \x2711.4.14\x27;\n}\n' > web/core/lib/Drupal.php
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "" "" phpunit "${FAKE_MODULE}"
  assert_success
  assert_output --partial "ARGS:--configuration=/var/www/html/web/core/phpunit.xml.dist --bootstrap=/var/www/html/web/core/tests/bootstrap.php --display-all-issues ${FAKE_MODULE}"
}

@test "site: phpunit with only flags tests the current directory in a module, as CI always passes the module" {
  make_shim vendor/bin/phpunit SITE_PHPUNIT
  mkdir -p web/core/tests web/core/lib vendor/behat/mink
  echo '<?php' > web/core/tests/bootstrap.php
  printf '<?xml version="1.0"?>\n<phpunit/>\n' > web/core/phpunit.xml.dist
  printf '<?php\nclass Drupal {\n  const VERSION = \x2711.5.2\x27;\n}\n' > web/core/lib/Drupal.php
  printf '<x/>\n' > "${FAKE_MODULE}/junit.xml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "${FAKE_MODULE}" "" phpunit --stop-on-failure
  assert_success
  assert_line --regexp "^ARGS:--configuration=/var/www/html/web/core/phpunit\.xml\.dist .* --stop-on-failure \.\$"
  # An option's value isn't a path, even when the file exists; -c gets the
  # path too, as CI's binary mode passes it with the module's config.
  run in_container_run "${FAKE_MODULE}" "" phpunit --log-junit junit.xml -c /var/www/html/web/core/phpunit.xml.dist
  assert_success
  assert_line --regexp "^ARGS:.* --log-junit junit\.xml -c /var/www/html/web/core/phpunit\.xml\.dist \.\$"
  # Listing tests and groups is scoped to the module too.
  run in_container_run "${FAKE_MODULE}" "" phpunit --list-groups
  assert_success
  assert_line --regexp "^ARGS:.* --list-groups \.\$"
  # The flags choose the tests, or run none: no path.
  for flags in "--testsuite unit" "--testsuite=unit" "--list-suites" "--version" "--help"; do
    run in_container_run "${FAKE_MODULE}" "" phpunit ${flags}
    assert_success
    assert_line --regexp "^ARGS:.* ${flags}\$"
  done
  # Outside a module, nothing is added: from the project root, . would
  # take in vendor/.
  run in_container_run "" "" phpunit --stop-on-failure
  assert_success
  assert_line --regexp "^ARGS:.* --stop-on-failure\$"
  # A project-root phpunit.xml gets it too: CI never sees that file.
  printf '<?xml version="1.0"?>\n<phpunit/>\n' > phpunit.xml
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "${FAKE_MODULE}" "" phpunit --group my_group
  assert_success
  assert_line "ARGS:--group my_group ."
}

@test "site: phpstan with only flags analyses the current directory in a module, as CI's analyze ." {
  make_shim vendor/bin/phpstan SITE_PHPSTAN
  printf 'parameters:\n  level: 1\n' > "${FAKE_MODULE}/phpstan.neon"
  ddev mutagen sync >/dev/null 2>&1 || true
  # The module's config (CI's . overrides its paths:); -c's value isn't a path.
  run in_container_run "${FAKE_MODULE}" "" phpstan --no-progress
  assert_success
  assert_line --regexp "^ARGS:.*analyse --no-progress \.\$"
  run in_container_run "${FAKE_MODULE}" "" phpstan analyse -c phpstan.neon
  assert_success
  assert_line --regexp "^ARGS:.*analyse -c phpstan\.neon \.\$"
  # Other subcommands, --version and --help: no path.
  run in_container_run "${FAKE_MODULE}" "" phpstan clear-result-cache
  assert_success
  assert_line --regexp "^ARGS:.*clear-result-cache\$"
  run in_container_run "${FAKE_MODULE}" "" phpstan analyse --help
  assert_success
  assert_line --regexp "^ARGS:.*analyse --help\$"
  # Outside a module, nothing is added.
  run in_container_run "" "" phpstan --no-progress
  assert_success
  assert_line --regexp "^ARGS:.*analyse --no-progress\$"
  # A project-root config gets it too: CI never sees that file.
  printf 'parameters:\n  level: 0\n  paths: [web/modules]\n' > phpstan.neon
  ddev mutagen sync >/dev/null 2>&1 || true
  run in_container_run "${FAKE_MODULE}" "" phpstan --no-progress
  assert_success
  assert_line "ARGS:analyse --no-progress ."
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

@test "build: phpcs runs the build's phpcs on its PHP from the build root, with CI's standard and basepath (current only)" {
  make_shim vendor/bin/phpcs SITE_PHPCS
  printf '<?xml version="1.0"?>\n<ruleset name="Site"/>\n' > phpcs.xml
  ddev mutagen sync >/dev/null 2>&1 || true
  fake_build current
  run in_container_run "${FAKE_MODULE}" "" variants run current phpcs
  assert_success
  assert_output --partial "BUILD_PHPCS"
  refute_output --partial "SITE_PHPCS"
  assert_line "PHPBIN:php8.3"
  # CI: cd $CI_PROJECT_DIR; phpcs $DRUPAL_PROJECT_FOLDER -s … --basepath=$DRUPAL_PROJECT_FOLDER
  # $_PHPCS_EXTRA, with the templates' phpcs.xml.dist when the module has no
  # config. The site root's phpcs.xml doesn't apply.
  assert_line "PWD:${FAKE_BUILD}/current"
  assert_line "ARGS:-s --standard=${FAKE_DATA}/cache/upstream/project--gitlab_templates@default-ref/assets/phpcs.xml.dist --basepath=${FAKE_BUILD}/current/${FAKE_MODULE} --report-width=120 ${FAKE_BUILD}/current/${FAKE_MODULE}"

  # The module's own config is linked at the build root, where phpcs finds it
  # itself; _PHPCS_EXTRA, a path in the module and your own flags.
  printf '<?xml version="1.0"?>\n<ruleset name="Module"><rule ref="Drupal"/></ruleset>\n' > "${FAKE_MODULE}/phpcs.xml"
  printf 'variables:\n  _PHPCS_EXTRA: "--report-width=80 -p"\n' > "${FAKE_MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  fake_build current
  run in_container_run "${FAKE_MODULE}" "" variants run current phpcs src --basepath=/x
  assert_success
  assert_line "ARGS:-s --report-width=80 -p ${FAKE_BUILD}/current/${FAKE_MODULE}/src --basepath=/x"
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
  run in_container_run "${FAKE_MODULE}" "" variants run current phpmd
  assert_failure 2
  assert_output --partial "'ddev variants run' runs parallel-lint, phpstan, phpunit, phpcs or composer-lint (both current only), not phpmd."
  run in_container_run "${FAKE_MODULE}" "" variants run next-minor phpcs
  assert_failure 2
  assert_output --partial "CI runs phpcs against the current codebase only, not next-minor's: use 'ddev variants run current phpcs'."
  run in_container_run "${FAKE_MODULE}" "" variants run current
  assert_failure 2
  run in_container_run "${FAKE_MODULE}" "" variants run nope phpstan
  assert_failure 2
  assert_output --partial "Unknown variant: nope"
}
