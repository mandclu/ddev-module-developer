#!/usr/bin/env bats

# CI's `Drupal CMS` job: `ddev variants build drupal-cms`, `ddev variants run
# drupal-cms`, the drupal-cms row in `ddev variants list`, and its line in
# `ddev checks`.
#
# Tier 2 (no network): the upstream files come from tests/testdata/upstream/
# through MODULE_DEVELOPER_TEMPLATES_BASE_URL=file://… (test-only): main.yml
# (1.17.7) trimmed to its include list and the `Drupal CMS` job,
# scripts/get-dcms-tag.php and drupal_cms/ci/site-templates-ci-test.sh
# verbatim (drupal_cms tag 2.3.0, sha256 2936de94…, the copy variants.sh
# mirrors), and the release history get-dcms-tag.php reads
# (cms-release-history.xml, through the test-only
# MODULE_DEVELOPER_CMS_RELEASES_URL), which resolves CMS_STABLE ~2.0 to 2.3.0.
# Templates before 1.17.7 (main-1.17.6.yml, with drupal_cms's
# site-templates.ci.yml 2.2.10 verbatim) are published by
# _dcms_upstream_1176. composer, php8.3 and php8.5
# are PATH shims in .md-shims/ that log to .md-shims/log:
#   - composer fakes create-project, config, repository add, require, remove,
#     install and show; `exec drush -- …` logs the drush command with the
#     `php` it would run on; site:install writes settings.php and leaves
#     web/sites/default read-only, as Drupal's installer does; serve runs
#     PHP's built-in server with a router that answers every page, except
#     those in SHIM_PAGE_404, saying which PHP serves it.
#   - php8.3 / php8.5 log their name and run PHP scripts, -r and -S with the
#     image's php, and anything else (the composer shim) directly.
#
# The last test (tag `release`, nightly only) builds drupal-cms and runs it
# for real.

load helpers

MODULE="web/modules/custom/clean_module"
SHIMS="/var/www/html/.md-shims"
LOG="${SHIMS}/log"
BUILD="/var/lib/module-developer/clean_module/drupal-cms"

setup_file() {
  set -eu -o pipefail

  export PROJNAME="test-module-developer-drupal-cms"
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

_cleanup() {
  cd "${TESTDIR}"
  rm -rf vendor web/core phpcs.xml phpstan.neon phpunit.xml
  ddev exec "pkill -f -- '-S 127.0.0.1:' 2>/dev/null; chmod -R u+w ${FAKE_DATA} 2>/dev/null; rm -rf /var/www/html/${MODULE}/.git" >/dev/null 2>&1 || true
  fake_build_cleanup
  # A copy of an installed drupal-cms build's sites/default is read-only
  # (site:install leaves it 0555, and `variants copy` keeps modes), which
  # rm can't empty.
  chmod -R u+w .ddev/module-developer/variant-copies 2>/dev/null || true
  rm -rf .ddev/module-developer/variant-copies
  # Let Mutagen carry the deletions over before setup writes the same paths
  # again: a deletion synced late removes the new files.
  ddev mutagen sync >/dev/null 2>&1 || true
}

setup() {
  _cleanup
  copy_fixture clean_module
  add_test_class "${MODULE}"
  # A description, so that checks' Composer lint (composer validate) passes.
  printf '{\n  "name": "drupal/clean_module",\n  "type": "drupal-module",\n  "description": "A clean module.",\n  "license": "GPL-2.0-or-later"\n}\n' > "${MODULE}/composer.json"
  fake_build_setup
  _dcms_upstream
  _dcms_shims
  ddev mutagen sync >/dev/null 2>&1 || true
}

teardown() {
  _cleanup
}

# Publish main.yml (1.17.7) and drupal_cms's ci/site-templates-ci-test.sh at
# 2.3.0 beside the gitlab_templates fixtures fake_build_setup publishes.
_dcms_upstream() {
  local up="${TESTDIR}/.md-upstream"
  cp "${DIR}/tests/testdata/upstream/main.yml" \
    "${up}/project/gitlab_templates/-/raw/default-ref/includes/include.drupalci.main.yml"
  mkdir -p "${up}/project/drupal_cms/-/raw/2.3.0/ci"
  cp "${DIR}/tests/testdata/upstream/drupal_cms/ci/site-templates-ci-test.sh" "${up}/project/drupal_cms/-/raw/2.3.0/ci/"
}

# Publish the templates as they were before 1.17.7 instead: main.yml 1.17.6,
# which includes drupal_cms's site-templates.ci.yml 2.2.10.
_dcms_upstream_1176() {
  local up="${TESTDIR}/.md-upstream"
  cp "${DIR}/tests/testdata/upstream/main-1.17.6.yml" \
    "${up}/project/gitlab_templates/-/raw/default-ref/includes/include.drupalci.main.yml"
  mkdir -p "${up}/project/drupal_cms/-/raw/2.2.10"
  cp "${DIR}/tests/testdata/upstream/drupal_cms/site-templates.ci.yml" "${up}/project/drupal_cms/-/raw/2.2.10/"
  ddev exec "rm -rf /var/lib/module-developer/cache"
  ddev mutagen sync >/dev/null 2>&1 || true
}

_dcms_shims() {
  local d="${TESTDIR}/.md-shims" v
  : > "${d}/log"
  for v in 8.3 8.5; do
    cat > "${d}/php${v}" <<'SHIM'
#!/usr/bin/env bash
echo "PHPBIN:$(basename "$(readlink -f "$0")") ${1##*/}" >> /var/www/html/.md-shims/log
export SHIM_PHPBIN="$(basename "$(readlink -f "$0")")"
case "$1" in
  *.php | -r | -S) exec /usr/bin/php "$@" ;;
esac
exec "$@"
SHIM
  done

  cat > "${d}/composer" <<'SHIM'
#!/usr/bin/env bash
L=/var/www/html/.md-shims/log
echo "COMPOSER:$* @ $(pwd)" >> "$L"
case "$1" in
  create-project)
    env | grep -E '^COMPOSER_(HOME|NO_INTERACTION)=' | sort | sed 's/^/COMPOSER_ENV:/' >> "$L"
    echo "PHP_ON_PATH:$(readlink -f "$(command -v php)")" >> "$L"
    mkdir -p "$3/web/sites/default"
    echo '{"name": "drupal/recommended-project"}' > "$3/composer.json"
    echo '<?php // default' > "$3/web/sites/default/default.settings.php"
    ;;
  config)
    for a in "$@"; do case "$a" in --working-dir=*) wd="${a#--working-dir=}" ;; esac; done
    jq -r --arg k "$2" '.[$k] // empty' "${wd:-.}/composer.json"
    ;;
  require)
    [ -z "${SHIM_REQUIRE_FAIL:-}" ] || { echo "shim: your requirements could not be resolved" >&2; exit 2; }
    ;;
  install)
    mkdir -p vendor/bin
    echo '<?php class Drupal { const VERSION = "11.9.1"; }' > vendor/autoload.php
    ;;
  show) echo '{"name": "drupal/drupal_cms_starter", "versions": ["2.9.1"]}' ;;
  exec)
    shift 3   # exec drush --
    echo "DRUSH:$* @ $(pwd) php=$(readlink -f "$(command -v php)")" >> "$L"
    case "$1" in
      site:install)
        [ -z "${SHIM_INSTALL_FAIL:-}" ] || exit 1
        [ ! -e web/sites/default/settings.php ] || echo "DIRTY_SITES_DEFAULT" >> "$L"
        echo '<?php // installed' > web/sites/default/settings.php
        touch web/db.sqlite
        chmod 555 web/sites/default
        ;;
      serve)
        [ -z "${SHIM_SERVE_FAIL:-}" ] || { echo "shim: serve failed" >&2; exit 1; }
        echo "SERVE_PID:$$" >> "$L"
        exec php -S "$2" /var/www/html/.md-shims/router.php
        ;;
    esac
    ;;
esac
exit 0
SHIM

  cat > "${d}/router.php" <<'PHP'
<?php
$path = parse_url($_SERVER['REQUEST_URI'], PHP_URL_PATH);
file_put_contents('/var/www/html/.md-shims/log', "PAGE:$path\n", FILE_APPEND);
if (in_array($path, preg_split('/\s+/', trim((string) getenv('SHIM_PAGE_404'))), TRUE)) {
  http_response_code(404);
  return TRUE;
}
echo "served by " . getenv('SHIM_PHPBIN');
return TRUE;
PHP
  chmod +x "${d}"/*
}

# Run `ddev variants <args>` from the module, with the shims.
_variants() {
  in_container_run "${MODULE}" "${1}" variants "${@:2}"
}

# The shim log.
_log() {
  ddev exec "cat ${LOG}"
}

# Build drupal-cms with the shims (and <env>).
_build() {
  _variants "${1:-}" build drupal-cms
}

# A stamp field of the build.
_stamp() {
  ddev exec "jq -r '$1' ${BUILD}/.module-developer/stamp.json"
}

# The module's .gitlab-ci.yml: the JS jobs skipped, plus the given lines.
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
  ddev mutagen sync >/dev/null 2>&1 || true
}

# Passing project-local shims for the site's checks.
_site_shims() {
  make_shim vendor/bin/parallel-lint SHIM_PARALLEL_LINT
  make_shim vendor/bin/phpcs SHIM_PHPCS
  echo '<?xml version="1.0"?><ruleset name="Test"/>' > phpcs.xml
  make_shim vendor/bin/phpstan SHIM_PHPSTAN "${SHIM_PHPSTAN_EXIT:-0}"
  echo 'parameters: {}' > phpstan.neon
  make_shim vendor/bin/phpunit SHIM_PHPUNIT
  mkdir -p web/core/tests vendor/behat/mink
  echo '<?php' > web/core/tests/bootstrap.php
  echo '<phpunit/>' > phpunit.xml
  ddev mutagen sync >/dev/null 2>&1 || true
}

# Run checks on the module from the project root (exact exit code).
_checks() {
  local env="$1"
  shift
  ddev exec "cd /var/www/html && BASH_ENV= PATH=${SHIMS}:\$PATH MODULE_DEVELOPER_TEMPLATES_BASE_URL=${FAKE_BASE_URL} MODULE_DEVELOPER_CMS_RELEASES_URL=${FAKE_RELEASES_URL} ${env} bash .ddev/commands/web/checks --no-env-warnings $* ${MODULE}"
}

_summary() {
  printf '%s\n' "${output}" | sed -n '/^═/,$p'
}

# The drupal-cms row of `ddev variants list`.
_list_row() {
  run _variants "${1:-}" list
  assert_success
  printf '%s\n' "${output}" | grep '^drupal-cms '
}

# ---------------------------------------------------------------------------
# What CI's job would use
# ---------------------------------------------------------------------------

@test "list: a drupal-cms row with OPT_IN_TEST_DRUPAL_CMS, the PHP and the site template, from top-level and job variables" {
  run _list_row
  assert_output --regexp '^drupal-cms +no +- +8\.3 +- +not built +- +- +- +site template drupal/drupal_cms_starter:@stable, drupal_cms 2\.3\.0$'

  _ci_yml '  OPT_IN_TEST_DRUPAL_CMS: "1"' "  _DCMS_SITE_TEMPLATE_NAME: drupal/haven" "  _DCMS_SITE_TEMPLATE_VERSION: '1.x-dev'"
  run _list_row
  assert_output --regexp '^drupal-cms +yes +- +8\.3 .* site template drupal/haven:1\.x-dev, drupal_cms 2\.3\.0$'

  # The job's own variables beat the top-level ones, as in GitLab; a blank
  # version is @stable, as the script's ${SITE_TEMPLATE_VERSION:-@stable}.
  cat >> "${MODULE}/.gitlab-ci.yml" <<'YML'
'Drupal CMS':
  variables:
    SITE_TEMPLATE: drupal/drupal_cms_blank
    SITE_TEMPLATE_VERSION: ''
    PHP_VERSION: '8.5'
YML
  ddev mutagen sync >/dev/null 2>&1 || true
  run _list_row
  assert_output --regexp '^drupal-cms +yes +- +8\.5 .* site template drupal/drupal_cms_blank:@stable, drupal_cms 2\.3\.0$'
}

@test "list: DCMS_SOURCE as get-dcms-tag.php resolves it: CMS_STABLE's ~ to the latest supported release, _DRUPAL_CMS_TAG as given" {
  _ci_yml '  OPT_IN_TEST_DRUPAL_CMS: "1"'
  run _list_row
  assert_output --partial "drupal_cms 2.3.0"
  refute_output --partial "site-templates-ci-test.sh"

  # A newer release in the history is picked up once the cache is old.
  ddev exec "rm -rf /var/lib/module-developer/cache"
  perl -pi -e 's#<releases>#<releases><release><name>cms 2.3.1</name><version>2.3.1</version><tag>2.3.1</tag><status>published</status></release>#' \
    "${TESTDIR}/.md-upstream/cms-release-history.xml"
  cp -r "${TESTDIR}/.md-upstream/project/drupal_cms/-/raw/2.3.0" "${TESTDIR}/.md-upstream/project/drupal_cms/-/raw/2.3.1"
  ddev mutagen sync >/dev/null 2>&1 || true
  run _list_row
  assert_output --partial "drupal_cms 2.3.1"
  refute_output --partial "site-templates-ci-test.sh"

  # _DRUPAL_CMS_TAG beats CMS_STABLE; an exact tag is used as it is.
  _ci_yml '  OPT_IN_TEST_DRUPAL_CMS: "1"' "  _DRUPAL_CMS_TAG: '2.3.0'"
  run _list_row
  assert_output --partial "drupal_cms 2.3.0"

  # So is a CMS_STABLE the project sets, in the job's variables too.
  _ci_yml '  OPT_IN_TEST_DRUPAL_CMS: "1"'
  printf "'Drupal CMS':\n  variables:\n    CMS_STABLE: '2.3.0'\n" >> "${MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run _list_row
  assert_output --partial "drupal_cms 2.3.0"
}

@test "list: ci/site-templates-ci-test.sh is checked against the 2.3.0 copy; a different file, a missing one or an unresolved release is noted" {
  _ci_yml '  OPT_IN_TEST_DRUPAL_CMS: "1"'
  echo "# changed" >> "${TESTDIR}/.md-upstream/project/drupal_cms/-/raw/2.3.0/ci/site-templates-ci-test.sh"
  ddev mutagen sync >/dev/null 2>&1 || true
  run _list_row
  assert_output --partial "ci/site-templates-ci-test.sh at drupal_cms 2.3.0 differs from the 2.3.0 copy this add-on follows; results may differ from CI"

  # Cached: no download within the TTL, so the note stays from the cache.
  rm -rf "${TESTDIR}/.md-upstream/project/drupal_cms/-/raw/2.3.0"
  ddev mutagen sync >/dev/null 2>&1 || true
  run _list_row
  assert_output --partial "differs from the 2.3.0 copy"

  # drupal_cms tags before 2.3.0 have no ci/site-templates-ci-test.sh: CI's
  # job then fails.
  _ci_yml '  OPT_IN_TEST_DRUPAL_CMS: "1"' "  _DRUPAL_CMS_TAG: '2.2.8'"
  run _list_row
  assert_output --partial "drupal_cms 2.2.8 has no ci/site-templates-ci-test.sh (from _DRUPAL_CMS_TAG 2.2.8), so CI's job fails"

  # The release history unavailable, with nothing cached: ~2.0 stays as it is.
  _ci_yml '  OPT_IN_TEST_DRUPAL_CMS: "1"'
  ddev exec "rm -rf /var/lib/module-developer/cache"
  run _list_row "MODULE_DEVELOPER_CMS_RELEASES_URL=file:///nonexistent.xml"
  assert_output --partial "site template drupal/drupal_cms_starter:@stable; the Drupal CMS release for CMS_STABLE ~2.0 couldn't be resolved (the Drupal CMS releases are unavailable: could not download file:///nonexistent.xml"
  assert_output --partial "so ci/site-templates-ci-test.sh couldn't be checked against the 2.3.0 copy this add-on follows"
  refute_output --partial "drupal_cms ~2.0"
}

@test "list: main.yml with no Drupal CMS steps of either kind is noted" {
  ddev exec "rm -rf /var/lib/module-developer/cache"
  printf 'include:\n  - template: Jobs/Secret-Detection.gitlab-ci.yml\n' \
    > "${TESTDIR}/.md-upstream/project/gitlab_templates/-/raw/default-ref/includes/include.drupalci.main.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run _list_row
  assert_output --partial "the templates at default-ref take the Drupal CMS job's steps from neither drupal_cms's ci/site-templates-ci-test.sh nor its site-templates.ci.yml; this add-on follows its ci/site-templates-ci-test.sh 2.3.0"
}

@test "list: templates before 1.17.7: the site-templates.ci.yml main.yml includes is checked against the 2.2.10 copy" {
  _dcms_upstream_1176
  run _list_row
  assert_output --regexp 'site template drupal/drupal_cms_starter:@stable, drupal_cms 2\.2\.10$'
  refute_output --partial "site-templates.ci.yml"

  # A newer drupal_cms tag with the same content changes nothing.
  ddev exec "rm -rf /var/lib/module-developer/cache"
  sed -i.bak 's#/2.2.10/#/2.2.11/#' "${TESTDIR}/.md-upstream/project/gitlab_templates/-/raw/default-ref/includes/include.drupalci.main.yml"
  cp -r "${TESTDIR}/.md-upstream/project/drupal_cms/-/raw/2.2.10" "${TESTDIR}/.md-upstream/project/drupal_cms/-/raw/2.2.11"
  ddev mutagen sync >/dev/null 2>&1 || true
  run _list_row
  refute_output --partial "site-templates.ci.yml"

  echo "# changed" >> "${TESTDIR}/.md-upstream/project/drupal_cms/-/raw/2.2.11/site-templates.ci.yml"
  ddev exec "rm -rf /var/lib/module-developer/cache"
  ddev mutagen sync >/dev/null 2>&1 || true
  run _list_row
  assert_output --partial "site-templates.ci.yml at drupal_cms 2.2.11 differs from the 2.2.10 copy this add-on follows; results may differ from CI"
}

# ---------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------

@test "build: the composer steps of ci/site-templates-ci-test.sh, in order, with CI's arguments, on php8.3, from the build" {
  run _build
  assert_success
  assert_output --partial "Building drupal-cms for clean_module"
  assert_output --partial "CI's 'Drupal CMS' job: site template drupal/drupal_cms_starter:@stable, PHP 8.3"
  assert_output --partial "Steps of drupal_cms's ci/site-templates-ci-test.sh 2.3.0 (the same as its site-templates.ci.yml 2.2.10); CI's job would source drupal_cms 2.3.0's ci/site-templates-ci-test.sh (CMS_STABLE ~2.0; downloaded)"
  assert_output --partial "Built drupal-cms for clean_module: drupal/drupal_cms_starter 2.9.1, Drupal 11.9.1, PHP 8.3."
  refute_output --partial "Note:"

  run _log
  # Every composer call, in order, with where it ran.
  run bash -c "printf '%s\n' \"\$1\" | grep '^COMPOSER:'" _ "${output}"
  assert_line --index 0 "COMPOSER:create-project drupal/recommended-project drupal --no-install @ ${BUILD}"
  assert_line --index 1 "COMPOSER:config name --working-dir=${BUILD}/package @ ${BUILD}/drupal"
  assert_line --index 2 "COMPOSER:config type --working-dir=${BUILD}/package @ ${BUILD}/drupal"
  assert_line --index 3 "COMPOSER:repository add clean_module path ${BUILD}/package @ ${BUILD}/drupal"
  assert_line --index 4 "COMPOSER:require --no-install drupal/clean_module:@dev drupal/drupal_cms_starter:@stable drush/drush @ ${BUILD}/drupal"
  assert_line --index 5 "COMPOSER:remove --no-update drupal/core-recipe-unpack @ ${BUILD}/drupal"
  assert_line --index 6 "COMPOSER:install @ ${BUILD}/drupal"
  assert_line --index 7 "COMPOSER:show drupal/drupal_cms_starter --format=json @ ${BUILD}/drupal"

  run _log
  assert_line "PHPBIN:php8.3 composer"
  refute_line --partial "PHPBIN:php8.5"
  # CI's job has no terminal; the build has its own COMPOSER_HOME; php is
  # php8.3 for anything that runs `php`.
  assert_line "COMPOSER_ENV:COMPOSER_HOME=${BUILD}/.module-developer/composer-home"
  assert_line "COMPOSER_ENV:COMPOSER_NO_INTERACTION=1"
  assert_line "PHP_ON_PATH:${SHIMS}/php8.3"
}

@test "build: the package directory links the module's entries as mv ./* moves them: no dotfiles, nothing gitignored" {
  echo 'ignored_dir/' > "${MODULE}/.gitignore"
  mkdir -p "${MODULE}/ignored_dir"
  echo x > "${MODULE}/ignored_dir/x"
  _ci_yml
  ddev exec "cd /var/www/html/${MODULE} && git init -q && git add -A && git -c user.email=t@t -c user.name=t commit -qm init"
  run _build
  assert_success
  run ddev exec "cd ${BUILD}/package && ls -A"
  assert_output --partial "clean_module.info.yml"
  assert_output --partial "composer.json"
  refute_output --partial ".gitlab-ci.yml"
  refute_output --partial ".gitignore"
  refute_output --partial "ignored_dir"
  refute_output --partial ".git"
  # Relative links to the live module, which is never written to.
  run ddev exec "readlink ${BUILD}/package/composer.json"
  assert_output --regexp '^\.\./.*/web/modules/custom/clean_module/composer\.json$'
}

@test "build: the stamp records the inputs, what was installed, and the drupal_cms ref and file checked" {
  run _build
  assert_success
  run _stamp '[.status, .variant, .inputs.template, .inputs.template_version, .inputs.php, .installed_core, .installed_template, .extension, .package_type, .drupal_cms_ref, .drupal_cms_file, .drupal_cms_from, (.site_templates_sha | .[0:8])] | join(" ")'
  assert_output "built drupal-cms drupal/drupal_cms_starter @stable 8.3 11.9.1 2.9.1 clean_module drupal-module 2.3.0 ci/site-templates-ci-test.sh CMS_STABLE ~2.0 2936de94"
  # The drupal_cms ref is recorded, not an input: the steps don't use it.
  run _stamp '.inputs | has("drupal_cms_ref")'
  assert_output "false"
  # web/sites/default as built, for each run to start from.
  run ddev exec "ls ${BUILD}/.module-developer/sites-default"
  assert_output "default.settings.php"

  # A fresh build isn't rebuilt without --force.
  run _build
  assert_success
  assert_output --partial "drupal-cms for clean_module is already built and up to date"
}

@test "build: a composer.json without name or type, or none, is refused before anything runs, as is a missing php\${V}" {
  rm "${MODULE}/composer.json"
  ddev mutagen sync >/dev/null 2>&1 || true
  run _build
  assert_failure
  assert_output --partial "Can't build drupal-cms for clean_module: the module has no composer.json, which CI's Drupal CMS job needs ('test -f composer.json' fails)"
  run _stamp '.status + " " + .failed_step'
  assert_output "failed preflight"

  echo '{"name": "drupal/clean_module"}' > "${MODULE}/composer.json"
  ddev mutagen sync >/dev/null 2>&1 || true
  run _build
  assert_failure
  assert_output --partial "the module's composer.json has no type, which CI's Drupal CMS job needs"

  echo '{}' > "${MODULE}/composer.json"
  ddev mutagen sync >/dev/null 2>&1 || true
  run _build
  assert_failure
  assert_output --partial "the module's composer.json has no name or type"

  printf '{"name": "drupal/clean_module", "type": "drupal-module"}\n' > "${MODULE}/composer.json"
  _ci_yml "  PHP_VERSION: '7.4'"
  run _build
  assert_failure
  assert_output --partial "Can't build drupal-cms for clean_module: PHP 7.4 not in image: the web container has no php7.4"
  run _log
  refute_output --partial "COMPOSER:"
}

@test "build: composer require failing fails the build at that step, with the reason in the stamp" {
  run _build "SHIM_REQUIRE_FAIL=1"
  assert_failure
  assert_output --partial "ERROR: composer require failed: drupal/clean_module, drupal/drupal_cms_starter:@stable and drush/drush can't be installed together (see the log)"
  run _stamp '.status + " | " + .failed_step'
  assert_output "failed | composer require --no-install drupal/clean_module:@dev drupal/drupal_cms_starter:@stable drush/drush"
  run _log
  refute_line --partial "COMPOSER:install"
}

@test "build: a DCMS_SOURCE with no ci/site-templates-ci-test.sh fails as CI's job does; a new DCMS_SOURCE lets checks retry it" {
  _site_shims
  _ci_yml '  OPT_IN_TEST_DRUPAL_CMS: "1"' "  _DRUPAL_CMS_TAG: '2.2.8'"
  run _build
  assert_failure
  assert_output --partial "Can't build drupal-cms for clean_module: drupal_cms 2.2.8 has no ci/site-templates-ci-test.sh (from _DRUPAL_CMS_TAG 2.2.8), so CI's job fails: could not download ${FAKE_BASE_URL}/project/drupal_cms/-/raw/2.2.8/ci/site-templates-ci-test.sh"
  run _stamp '[.status, .failed_step, .drupal_cms_ref] | join(" | ")'
  assert_output "failed | curl ci/site-templates-ci-test.sh | 2.2.8"
  run _log
  refute_output --partial "COMPOSER:"

  # The job failing, by its allow_failure (manual: ⚠), not a - line.
  run _checks ""
  assert_success
  assert_output --partial "  ⚠  Drupal CMS · drupal_cms 2.2.8 · drupal_cms_starter @stable · PHP 8.3  (build failed — drupal_cms 2.2.8 has no ci/site-templates-ci-test.sh"
  run _variants "" run drupal-cms
  assert_failure
  assert_output --partial "See \"The drupal-cms build fails: drupal_cms has no ci/site-templates-ci-test.sh\" in TROUBLESHOOTING.md."

  # A tag that has it makes the failed build stale, so it is retried.
  _ci_yml '  OPT_IN_TEST_DRUPAL_CMS: "1"' "  _DRUPAL_CMS_TAG: '2.3.0'"
  run _checks ""
  assert_line "  -  Drupal CMS · drupal_cms 2.2.8 · drupal_cms_starter @stable · PHP 8.3  (stale build — the last build failed; DCMS_SOURCE 2.2.8 → 2.3.0; skipped — no terminal to ask on; --stale-builds=rebuild or --stale-builds=use runs it)"
  run _checks "" --stale-builds=rebuild
  assert_success
  assert_output --partial "  ✓  Drupal CMS (drupal_cms 2.3.0 · drupal_cms_starter 2.9.1 · Drupal 11.9.1 · PHP 8.3)"
}

@test "build: with the release history unavailable, the steps still run, with a note; a cached history is used offline" {
  run _build "MODULE_DEVELOPER_CMS_RELEASES_URL=file:///nonexistent.xml"
  assert_success
  assert_output --partial "CI's job would source ci/site-templates-ci-test.sh from the drupal_cms release CMS_STABLE ~2.0 resolves to (not resolved here; see the note)"
  assert_output --partial "Note: the Drupal CMS release for CMS_STABLE ~2.0 couldn't be resolved (the Drupal CMS releases are unavailable:"
  run _stamp '.drupal_cms_ref'
  assert_output "~2.0"

  # Once cached, the history is used whatever its age when it can't be
  # downloaded.
  run _variants "" build drupal-cms --force
  assert_success
  refute_output --partial "Note:"
  rm "${TESTDIR}/.md-upstream/cms-release-history.xml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run _variants "MODULE_DEVELOPER_UPSTREAM_CACHE_TTL=0" build drupal-cms --force
  assert_success
  assert_output --partial "CI's job would source drupal_cms 2.3.0's ci/site-templates-ci-test.sh (CMS_STABLE ~2.0; downloaded)"
  refute_output --partial "Note:"
}

@test "build: templates before 1.17.7: the steps of the site-templates.ci.yml main.yml includes, its ref and sha in the stamp" {
  _dcms_upstream_1176
  run _build
  assert_success
  assert_output --partial "the templates include drupal_cms 2.2.10's site-templates.ci.yml (downloaded)"
  refute_output --partial "Note:"
  run _stamp '[.drupal_cms_ref, .drupal_cms_file, (.site_templates_sha | .[0:8])] | join(" ")'
  assert_output "2.2.10 site-templates.ci.yml 7938a168"
  run _log
  run bash -c "printf '%s\n' \"\$1\" | grep '^COMPOSER:' | head -n 1" _ "${output}"
  assert_output "COMPOSER:create-project drupal/recommended-project drupal --no-install @ ${BUILD}"
}

@test "status: stale when composer.json, the top-level files, the template, its version or PHP change; aged like -dev builds" {
  run _build
  assert_success
  run _list_row
  assert_output --regexp ' fresh +11\.9\.1 '

  touch "${MODULE}/NEWFILE.txt"
  ddev mutagen sync >/dev/null 2>&1 || true
  run _list_row
  assert_output --partial "stale"
  assert_output --partial "the module's top-level files changed"
  rm "${MODULE}/NEWFILE.txt"

  echo '{"name": "drupal/clean_module", "type": "drupal-module", "require": {"drupal/token": "^1"}}' > "${MODULE}/composer.json"
  _ci_yml "  _DCMS_SITE_TEMPLATE_NAME: drupal/haven" "  _DCMS_SITE_TEMPLATE_VERSION: '1.x-dev'" "  PHP_VERSION: '8.5'"
  run _list_row
  assert_output --partial "composer.json changed; site template drupal/drupal_cms_starter → drupal/haven; site template version @stable → 1.x-dev; PHP 8.3 → 8.5"

  # Back to the built inputs (setup's composer.json), then older than the age limit.
  printf '{\n  "name": "drupal/clean_module",\n  "type": "drupal-module",\n  "description": "A clean module.",\n  "license": "GPL-2.0-or-later"\n}\n' > "${MODULE}/composer.json"
  _ci_yml
  ddev exec "f=${BUILD}/.module-developer/stamp.json && jq '.built_at -= 8 * 86400' \$f > \$f.tmp && mv \$f.tmp \$f"
  run _list_row
  assert_output --partial "stale"
  assert_output --partial "build is 8 days old (limit 7, MODULE_DEVELOPER_DEV_BUILD_MAX_AGE; CI installs the latest releases)"
  run _list_row "MODULE_DEVELOPER_DEV_BUILD_MAX_AGE=0"
  assert_output --regexp ' fresh +11\.9\.1 '
  run _list_row "MODULE_DEVELOPER_DEV_BUILD_MAX_AGE=10"
  assert_output --regexp ' fresh +11\.9\.1 '
}

# ---------------------------------------------------------------------------
# Run
# ---------------------------------------------------------------------------

@test "run: a fresh site:install of the template on SQLite, the module enabled, served on php8.3, / and /user/login visited" {
  _build
  ddev exec ": > ${LOG}"
  run _variants "" run drupal-cms
  assert_success
  assert_output --partial "==> drush site:install --db-url=sqlite://localhost/db.sqlite --yes ../recipes/drupal_cms_starter"
  assert_output --partial "==> drush pm:enable clean_module --yes"
  assert_output --regexp "Serving on http://127\.0\.0\.1:2[0-9]{4} "
  assert_line "Visited / (HTTP 200)"
  assert_line "Visited /user/login (HTTP 200)"

  run _log
  assert_line "DRUSH:site:install --db-url=sqlite://localhost/db.sqlite --yes ../recipes/drupal_cms_starter @ ${BUILD}/drupal php=${SHIMS}/php8.3"
  assert_line "DRUSH:pm:enable clean_module --yes @ ${BUILD}/drupal php=${SHIMS}/php8.3"
  assert_line --regexp "^DRUSH:serve 127\.0\.0\.1:2[0-9]{4} @ ${BUILD}/drupal php=${SHIMS}/php8\.3$"
  assert_line "PAGE:/user/login"
  # drush serve's php -S runs on php8.3, CI's PHP.
  assert_line "PHPBIN:php8.3 -S"
  refute_line --partial "PHPBIN:php8.5"

  # Nothing is left running.
  run ddev exec "pgrep -f -- '[-]S 127.0.0.1:' || echo none"
  assert_output "none"

  # A second run starts from the build's web/sites/default again, although
  # the installer left it read-only.
  ddev exec ": > ${LOG}"
  run _variants "" run drupal-cms
  assert_success
  run _log
  refute_line "DIRTY_SITES_DEFAULT"
}

@test "run: a theme uses theme:install and a recipe 'drush recipe', as in CI; other types fail" {
  printf '{"name": "drupal/clean_module", "type": "drupal-theme"}\n' > "${MODULE}/composer.json"
  ddev mutagen sync >/dev/null 2>&1 || true
  _build
  run _variants "" run drupal-cms
  assert_success
  assert_output --partial "==> drush theme:install clean_module --yes"

  printf '{"name": "drupal/clean_module", "type": "drupal-recipe"}\n' > "${MODULE}/composer.json"
  ddev mutagen sync >/dev/null 2>&1 || true
  _build
  run _variants "" run drupal-cms
  assert_success
  assert_output --partial "==> drush recipe ../recipes/clean_module"

  printf '{"name": "drupal/clean_module", "type": "library"}\n' > "${MODULE}/composer.json"
  ddev mutagen sync >/dev/null 2>&1 || true
  _build
  run _variants "" run drupal-cms
  assert_failure
  assert_output --partial "Unsupported package type: library"
}

@test "run: PAGES as the job sees it; a page that fails stops the run with exit 1, and the server is still stopped" {
  _build
  _ci_yml
  cat >> "${MODULE}/.gitlab-ci.yml" <<'YML'
'Drupal CMS':
  variables:
    PAGES: '/node /user/register'
YML
  ddev mutagen sync >/dev/null 2>&1 || true
  run _variants "" run drupal-cms
  assert_success
  assert_line "Visited /node (HTTP 200)"
  assert_line "Visited /user/register (HTTP 200)"
  refute_output --partial "Visited / (HTTP"

  run _variants "SHIM_PAGE_404=/node" run drupal-cms
  assert_failure
  assert_line "Failed to visit /node (HTTP 404)"
  refute_output --partial "/user/register"
  run ddev exec "pgrep -f -- '[-]S 127.0.0.1:' || echo none"
  assert_output "none"
}

@test "run: a failed install or a server that doesn't start fails the run" {
  _build
  run _variants "SHIM_INSTALL_FAIL=1" run drupal-cms
  assert_failure
  assert_output --partial "Installing Drupal with drupal/drupal_cms_starter failed."

  run _variants "SHIM_SERVE_FAIL=1" run drupal-cms
  assert_failure
  assert_output --partial "drush serve didn't start; its output is in ${BUILD}/.module-developer/drush-serve.log"
  assert_output --partial "shim: serve failed"
}

@test "run: refused when not built or failed, or with a tool; a stale build runs after a warning" {
  run _variants "" run drupal-cms
  assert_failure
  assert_output --partial "drupal-cms isn't built for clean_module. Run 'ddev variants build drupal-cms' first."

  run _variants "" run drupal-cms phpstan
  [ "${status}" -eq 2 ]
  assert_output --partial "'ddev variants run drupal-cms' runs CI's Drupal CMS job checks, not phpstan"

  run _build "SHIM_REQUIRE_FAIL=1"
  assert_failure
  run _variants "" run drupal-cms
  assert_failure
  assert_output --partial "The drupal-cms build of clean_module failed (composer require failed:"

  _build
  echo '{"name": "drupal/clean_module", "type": "drupal-module", "description": "x"}' > "${MODULE}/composer.json"
  ddev mutagen sync >/dev/null 2>&1 || true
  run _variants "" run drupal-cms
  assert_success
  assert_output --partial "Warning: the drupal-cms build of clean_module is stale (composer.json changed)."

  # The tools can't be pointed at it.
  run in_container_run "${MODULE}" "MODULE_DEVELOPER_DRUPAL_ROOT=${BUILD}" phpstan
  assert_failure
  assert_output --partial "MODULE_DEVELOPER_DRUPAL_ROOT is the drupal-cms build, which CI runs no parallel-lint, phpcs, phpstan or phpunit job against."
}

@test "run: the server is stopped on TERM and INT, and when the run is killed outright" {
  _build
  cat > "${TESTDIR}/.md-shims/kill-run.sh" <<'SCRIPT'
#!/usr/bin/env bash
# kill-run.sh <signal>: start a run, wait for its server, send <signal> to
# the run, and say whether a server is left 3s later.
# INT goes to the run's process group, as Ctrl-C in a terminal sends it (job
# control gives the background run a group of its own, without SIGINT
# ignored); TERM and KILL to the run only.
cd /var/www/html/web/modules/custom/clean_module
set -m
BASH_ENV= PATH=/var/www/html/.md-shims:$PATH bash /var/www/html/.ddev/commands/web/variants run drupal-cms > /tmp/kill-run.log 2>&1 &
pid=$!
for i in $(seq 1 100); do pgrep -f -- '[-]S 127.0.0.1:' >/dev/null && break; sleep 0.2; done
pgrep -f -- '[-]S 127.0.0.1:' >/dev/null && echo "SERVER_UP"
if [ "$1" = "INT" ]; then kill -INT -- "-${pid}"; else kill "-$1" "${pid}"; fi
wait "${pid}" 2>/dev/null
echo "RUN_EXIT:$?"
sleep 3
pgrep -f -- '[-]S 127.0.0.1:' >/dev/null && echo "SERVER_LEFT" || echo "SERVER_GONE"
SCRIPT
  chmod +x "${TESTDIR}/.md-shims/kill-run.sh"
  ddev mutagen sync >/dev/null 2>&1 || true

  # The shim's pages wait, so the run is still visiting them when it is
  # signalled.
  sed -i.bak 's#^echo "served by "#usleep(2000000); echo "served by "#' "${TESTDIR}/.md-shims/router.php"
  ddev mutagen sync >/dev/null 2>&1 || true
  for sig in TERM INT KILL; do
    run ddev exec "MODULE_DEVELOPER_TEMPLATES_BASE_URL=${FAKE_BASE_URL} MODULE_DEVELOPER_CMS_RELEASES_URL=${FAKE_RELEASES_URL} bash ${SHIMS}/kill-run.sh ${sig}"
    assert_line "SERVER_UP"
    assert_line "SERVER_GONE"
  done
}

# ---------------------------------------------------------------------------
# checks
# ---------------------------------------------------------------------------

@test "checks: OPT_IN_TEST_DRUPAL_CMS 1 adds one Drupal CMS line, last, run against the fresh build; no opt-in, no line" {
  _site_shims
  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"'
  run _checks ""
  assert_success
  refute_output --partial "Drupal CMS"

  _ci_yml '  OPT_IN_TEST_NEXT_MINOR: "1"' '  OPT_IN_TEST_DRUPAL_CMS: "1"'
  run _checks ""
  assert_success
  assert_line "  -  Drupal CMS · drupal_cms_starter @stable · PHP 8.3  (not built)"

  _build
  run _checks ""
  assert_success
  assert_output --partial "Visited /user/login (HTTP 200)"
  assert_line "  -  PHPUnit (next minor · 11.5.x-dev · PHP 8.3)  (not built)"
  # The Drupal CMS line is the summary's last result line.
  local last
  last="$(_summary | grep -E '^  (✓|⚠|✗|-)  ' | tail -1)"
  [ "${last}" = "  ✓  Drupal CMS (drupal_cms 2.3.0 · drupal_cms_starter 2.9.1 · Drupal 11.9.1 · PHP 8.3)" ]
}

@test "checks: --variants=drupal-cms runs it when not opted in; --no-variants and MODULE_DEVELOPER_VARIANTS=0 list it as not run" {
  _site_shims
  _ci_yml
  _build
  run _checks "" --variants=drupal-cms
  assert_success
  assert_output --partial "Variants named in --variants but not opted into in .gitlab-ci.yml (CI doesn't run them): drupal-cms"
  assert_output --partial "  ✓  Drupal CMS (drupal_cms 2.3.0 · drupal_cms_starter 2.9.1 · Drupal 11.9.1 · PHP 8.3)"

  run _checks "MODULE_DEVELOPER_VARIANTS=drupal-cms"
  assert_output --partial "  ✓  Drupal CMS ("

  _ci_yml '  OPT_IN_TEST_DRUPAL_CMS: "1"'
  run _checks "" --no-variants
  assert_success
  assert_line "  -  Drupal CMS · drupal_cms 2.3.0 · drupal_cms_starter @stable · PHP 8.3  (not run — --no-variants)"
  run _checks "MODULE_DEVELOPER_VARIANTS=0"
  assert_line "  -  Drupal CMS · drupal_cms 2.3.0 · drupal_cms_starter @stable · PHP 8.3  (not run — MODULE_DEVELOPER_VARIANTS is 0)"
}

@test "checks: allow_failure as in an MR pipeline: manual (the default) is ⚠ whatever the job's key; all and push-and-mr follow the key, else ✗" {
  _site_shims
  _build
  _ci_yml '  OPT_IN_TEST_DRUPAL_CMS: "1"'
  run _checks "SHIM_PAGE_404=/user/login"
  assert_success
  assert_line '  ⚠  Drupal CMS (drupal_cms 2.3.0 · drupal_cms_starter 2.9.1 · Drupal 11.9.1 · PHP 8.3)  (warning — allowed to fail: CI'"'"'s job is manual, _AUTORUN_DRUPAL_CMS is "none")'
  assert_output --partial "Result: passed with warnings"

  # The manual rule's allow_failure: true beats a job-level key.
  _ci_yml '  OPT_IN_TEST_DRUPAL_CMS: "1"' '  _AUTORUN_DRUPAL_CMS: push'
  printf "'Drupal CMS':\n  allow_failure: false\n" >> "${MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run _checks "SHIM_PAGE_404=/user/login"
  assert_success
  assert_output --partial '_AUTORUN_DRUPAL_CMS is "push")'

  # Autorun in an MR pipeline: `when: always`, so the job's key, else false.
  _ci_yml '  OPT_IN_TEST_DRUPAL_CMS: "1"' '  _AUTORUN_DRUPAL_CMS: all'
  run _checks "SHIM_PAGE_404=/user/login"
  [ "${status}" -eq 1 ]
  assert_line "  ✗  Drupal CMS (drupal_cms 2.3.0 · drupal_cms_starter 2.9.1 · Drupal 11.9.1 · PHP 8.3)"
  assert_output --partial "Result: FAILED"

  _ci_yml '  OPT_IN_TEST_DRUPAL_CMS: "1"' '  _AUTORUN_DRUPAL_CMS: push-and-mr'
  printf "'Drupal CMS':\n  allow_failure: true\n" >> "${MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run _checks "SHIM_PAGE_404=/user/login"
  assert_success
  assert_line "  ⚠  Drupal CMS (drupal_cms 2.3.0 · drupal_cms_starter 2.9.1 · Drupal 11.9.1 · PHP 8.3)  (warning — allow_failure: true on the 'Drupal CMS' job)"

  # --strict doesn't apply.
  _ci_yml '  OPT_IN_TEST_DRUPAL_CMS: "1"'
  run _checks "SHIM_PAGE_404=/user/login" --strict
  assert_output --partial '(warning — allowed to fail: CI'"'"'s job is manual'
}

@test "checks: a build that failed in a composer step counts by allow_failure; a preflight refusal is a - line" {
  _site_shims
  _ci_yml '  OPT_IN_TEST_DRUPAL_CMS: "1"' '  _AUTORUN_DRUPAL_CMS: all'
  run _build "SHIM_REQUIRE_FAIL=1"
  assert_failure
  run _checks ""
  [ "${status}" -eq 1 ]
  assert_line "  ✗  Drupal CMS · drupal_cms 2.3.0 · drupal_cms_starter @stable · PHP 8.3  (build failed — composer require failed: drupal/clean_module, drupal/drupal_cms_starter:@stable and drush/drush can't be installed together (see the log); 'ddev variants build drupal-cms' retries it)"

  _ci_yml '  OPT_IN_TEST_DRUPAL_CMS: "1"'
  run _checks ""
  assert_success
  assert_output --partial "  ⚠  Drupal CMS · drupal_cms 2.3.0 · drupal_cms_starter @stable · PHP 8.3  (build failed — composer require failed:"
  assert_output --partial "warning — allowed to fail: CI's job is manual"

  rm "${MODULE}/composer.json"
  ddev mutagen sync >/dev/null 2>&1 || true
  run _build
  assert_failure
  run _checks ""
  assert_success
  assert_line --partial "  -  Drupal CMS · drupal_cms_starter @stable · PHP 8.3  (build failed — the module has no composer.json"
}

@test "checks: a failed build becomes stale when its inputs change, so --stale-builds rebuilds it; unchanged, it isn't retried" {
  _site_shims
  _ci_yml '  OPT_IN_TEST_DRUPAL_CMS: "1"'
  run _build "SHIM_REQUIRE_FAIL=1"
  assert_failure
  ddev exec ": > ${LOG}"
  run _checks "" --stale-builds=rebuild
  assert_output --partial "  ⚠  Drupal CMS · drupal_cms 2.3.0 · drupal_cms_starter @stable · PHP 8.3  (build failed"
  run _log
  refute_output --partial "COMPOSER:create-project"

  echo '{"name": "drupal/clean_module", "type": "drupal-module", "description": "fixed"}' > "${MODULE}/composer.json"
  ddev mutagen sync >/dev/null 2>&1 || true
  run _checks ""
  assert_line "  -  Drupal CMS · drupal_cms 2.3.0 · drupal_cms_starter @stable · PHP 8.3  (stale build — the last build failed; composer.json changed; skipped — no terminal to ask on; --stale-builds=rebuild or --stale-builds=use runs it)"
  run _checks "" --stale-builds=use
  assert_output --partial "  ⚠  Drupal CMS · drupal_cms 2.3.0 · drupal_cms_starter @stable · PHP 8.3  (build failed — composer require failed:"
  run _checks "" --stale-builds=rebuild
  assert_success
  assert_output --partial "── Build Drupal CMS ──"
  assert_output --partial "  ✓  Drupal CMS (drupal_cms 2.3.0 · drupal_cms_starter 2.9.1 · Drupal 11.9.1 · PHP 8.3)"
}

@test "checks: skipped after a hard failure, like the variant PHPUnit runs" {
  _site_shims
  _ci_yml '  OPT_IN_TEST_DRUPAL_CMS: "1"' '  _PHPSTAN_ALLOW_FAILURE: "0"'
  make_shim vendor/bin/phpstan SHIM_PHPSTAN 1
  ddev mutagen sync >/dev/null 2>&1 || true
  _build
  run _checks ""
  [ "${status}" -eq 1 ]
  assert_line "  -  Drupal CMS (drupal_cms 2.3.0 · drupal_cms_starter 2.9.1 · Drupal 11.9.1 · PHP 8.3)  (skipped — preceding checks failed)"
}

@test "checks: the prompt asks about a never-built drupal-cms; y builds it after the lint checks, then it runs" {
  _site_shims
  _ci_yml '  OPT_IN_TEST_DRUPAL_CMS: "1"'
  cat > "${TESTDIR}/.md-shims/tty-run.sh" <<'SCRIPT'
#!/usr/bin/env bash
# As in tests/checks-variants.bats: answers typed on a pseudo-terminal.
answers="$1"
shift
open="$(mktemp)"
code="${open}.rc"
script -q -c "$(printf '%q ' "$@"); echo \$? > $(printf '%q' "${code}"); rm -f $(printf '%q' "${open}")" /dev/null \
  < <(printf '%b' "${answers}"; while [ -e "${open}" ]; do sleep 0.2; done) | tr -d '\r'
rc="$(cat "${code}" 2>/dev/null || echo 125)"
rm -f "${open}" "${code}"
exit "${rc}"
SCRIPT
  chmod +x "${TESTDIR}/.md-shims/tty-run.sh"
  ddev mutagen sync >/dev/null 2>&1 || true
  run ddev exec "cd /var/www/html && bash ${SHIMS}/tty-run.sh 'y\n' env BASH_ENV= PATH=${SHIMS}:\$PATH MODULE_DEVELOPER_TEMPLATES_BASE_URL=${FAKE_BASE_URL} MODULE_DEVELOPER_CMS_RELEASES_URL=${FAKE_RELEASES_URL} bash .ddev/commands/web/checks --no-env-warnings ${MODULE}"
  assert_success
  assert_output --partial "Never built:"
  assert_output --partial "  Drupal CMS · drupal_cms_starter @stable · PHP 8.3"
  assert_output --partial "Variant builds after the lint checks: Drupal CMS"
  assert_output --partial "Built drupal-cms for clean_module: Drupal 11.9.1, PHP 8.3"
  assert_output --partial "  ✓  Drupal CMS (drupal_cms 2.3.0 · drupal_cms_starter 2.9.1 · Drupal 11.9.1 · PHP 8.3)"
}

# ---------------------------------------------------------------------------
# clean, shell, copy
# ---------------------------------------------------------------------------

@test "clean, shell and copy take drupal-cms; clean removes an installed build's read-only sites/default" {
  _build
  _variants "" run drupal-cms
  run ddev exec "stat -c %a ${BUILD}/drupal/web/sites/default"
  assert_output "555"

  run ddev exec "cd /var/www/html/${MODULE} && printf 'pwd\ncommand -v php\nreadlink \"\$(command -v php)\"\n' | BASH_ENV= PATH=${SHIMS}:\$PATH MODULE_DEVELOPER_TEMPLATES_BASE_URL=${FAKE_BASE_URL} MODULE_DEVELOPER_CMS_RELEASES_URL=${FAKE_RELEASES_URL} bash /var/www/html/.ddev/commands/web/variants shell drupal-cms 2>/dev/null"
  assert_success
  assert_line --index 0 "${BUILD}/drupal"
  assert_line --index 1 "${BUILD}/.module-developer/bin/php"
  assert_line --index 2 "${SHIMS}/php8.3"

  run _variants "" copy drupal-cms drupal/web/sites
  assert_success
  assert_output --partial "Copied to .ddev/module-developer/variant-copies/clean_module/drupal-cms/drupal/web/sites"
  # Copying again replaces the read-only copy.
  run _variants "" copy drupal-cms drupal/web/sites
  assert_success

  run _variants "" clean drupal-cms
  assert_success
  assert_output --partial "Removed the drupal-cms build for clean_module"
  refute_output --partial "database"
  run ddev exec "test -e ${BUILD} && echo LEFT || echo GONE"
  assert_output "GONE"

  _build
  _variants "" run drupal-cms
  run _variants "" clean --all
  assert_success
  assert_output --partial "Removed 1 build(s) for clean_module"
  run ddev exec "test -e ${BUILD} && echo LEFT || echo GONE"
  assert_output "GONE"
}

# ---------------------------------------------------------------------------
# Nightly: a real build and run
# ---------------------------------------------------------------------------

# bats test_tags=release
@test "release: a real drupal-cms build of clean_module, with the steps of the drupal_cms release CI resolves, as CI's job ends" {
  fake_build_cleanup
  run ddev variants build drupal-cms "${MODULE}"
  assert_output --partial "CI's job would source drupal_cms "
  refute_output --partial "couldn't be resolved"
  if [ "${status}" -ne 0 ]; then
    # Known upstream failure (2026-12-11): ci/site-templates-ci-test.sh runs
    # `composer create-project drupal/recommended-project` with no version,
    # which now gets 12.x (drupal/core 12), while every drupal_cms site
    # template still requires drupal/core ^11. CI's Drupal CMS job fails the
    # same way, on any PHP (on CI's PHP 8.3 Composer names core 12's PHP
    # requirement first; on 8.5, the templates' ^11). Only that failure is
    # accepted; once drupal_cms pins create-project or supports core 12, the
    # checks below run.
    assert_output --partial "Installing drupal/recommended-project (12."
    assert_output --partial "ERROR: composer require failed"
    assert_output --regexp 'drupal/core-recommended is locked to version 12\.|fixed to 12\.'
    run ddev exec "jq -r .failed_step ${BUILD}/.module-developer/stamp.json"
    assert_output --regexp '^composer require --no-install drupal/clean_module:@dev drupal/drupal_cms_starter:@stable drush/drush$'
    echo "# drupal-cms build failed as CI's Drupal CMS job does: recommended-project 12 vs site templates on core ^11" >&3
    return 0
  fi
  assert_output --partial "Built drupal-cms for clean_module: drupal/drupal_cms_starter "
  run ddev exec "readlink -f ${BUILD}/drupal/web/modules/contrib/clean_module"
  assert_output "${BUILD}/package"

  cd "${TESTDIR}/${MODULE}"
  run ddev variants run drupal-cms
  assert_success
  assert_output --partial "[success] Installation complete."
  assert_output --partial "[success] Module clean_module has been installed."
  assert_line "Visited / (HTTP 200)"
  assert_line "Visited /user/login (HTTP 200)"
  run ddev exec "test -s ${BUILD}/drupal/web/db.sqlite && echo SQLITE"
  assert_output "SQLITE"
  run ddev exec "pgrep -f -- '[-]S 127.0.0.1:' || echo none"
  assert_output "none"
  cd "${TESTDIR}"
}
