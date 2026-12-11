#!/usr/bin/env bats

# `ddev variants build | clean | shell | copy` and the build status in
# `ddev variants list`.
#
# Tier 2 (no network): the upstream files, expand_composer_json.php and
# symlink_project.php included, come from tests/testdata/upstream/ through
# MODULE_DEVELOPER_TEMPLATES_BASE_URL=file://… (test-only). composer, git
# and the php${V} binaries are PATH shims in .md-shims/ that log what they
# were called with:
#   - php8.3 / php8.5 log their name, then run PHP scripts and `-r` with the
#     image's php, and anything else (the composer shim) directly.
#   - composer copies the expanded composer.json aside and writes a fake
#     vendor/ (whose autoload.php loads the image's symfony/filesystem, which
#     symlink_project.php needs), web/core with a "patched" file, and a
#     composer.lock pinning drupal/core to a commit.
#   - git fakes `fetch` and `checkout` (checkout writes core's test files and
#     a different copy of the patched file) and passes everything else to the
#     real git.
# The real upstream scripts run, so the expanded composer.json and the
# module folder's links are what CI's scripts produce.
#
# The last test (tag `release`, nightly only) builds `current` for real.

load helpers

MODULE="web/modules/custom/clean_module"
UPSTREAM_DIR=".md-upstream"
BASE_URL="file:///var/www/html/${UPSTREAM_DIR}"
SHIMS="/var/www/html/.md-shims"
LOG="${SHIMS}/log"
DATA="/var/lib/module-developer"
BUILD="${DATA}/clean_module"
LOCKED_REF="0123456789abcdef0123456789abcdef01234567"

setup_file() {
  set -eu -o pipefail

  export PROJNAME="test-module-developer-variants-build"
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
  rm -rf "${UPSTREAM_DIR}" .md-shims .ddev/module-developer/variant-copies
  ddev exec "find ${DATA} -mindepth 1 -maxdepth 1 -exec rm -rf {} +; rm -rf /var/www/html/${MODULE}/.git"
}

setup() {
  _cleanup
  copy_fixture clean_module
  _upstream
  _shims
  ddev mutagen sync >/dev/null 2>&1 || true
}

teardown() {
  _cleanup
}

# Publish the fixture upstream files and scripts for default-ref.
_upstream() {
  local name base="${TESTDIR}/${UPSTREAM_DIR}/project/gitlab_templates/-/raw/default-ref"
  mkdir -p "${base}/includes" "${base}/scripts"
  for name in hidden-variables variables; do
    cp "${DIR}/tests/testdata/upstream/${name}.yml" "${base}/includes/include.drupalci.${name}.yml"
  done
  cp "${DIR}/tests/testdata/upstream/scripts/"*.php "${base}/scripts/"
}

_shims() {
  local d="${TESTDIR}/.md-shims" v
  mkdir -p "${d}"
  : > "${d}/log"

  for v in 8.3 8.5; do
    cat > "${d}/php${v}" <<'SHIM'
#!/usr/bin/env bash
echo "PHPBIN:$(basename "$0") ${1##*/}" >> /var/www/html/.md-shims/log
case "$1" in
  *.php | -r | -S) exec /usr/bin/php "$@" ;;
esac
exec "$@"
SHIM
  done

  cat > "${d}/composer" <<'SHIM'
#!/usr/bin/env bash
L=/var/www/html/.md-shims/log
echo "COMPOSER_ARGS:$*" >> "$L"
echo "COMPOSER_PWD:$(pwd)" >> "$L"
env | grep -E '^COMPOSER_' | sort | sed 's/^/COMPOSER_ENV:/' >> "$L"
case "$1" in
  global | require) exit 0 ;;
  show) exit "${SHIM_DRUSH_SHOW:-0}" ;;
  install)
    if [ -n "${SHIM_COMPOSER_FAIL:-}" ]; then echo "shim: composer install failed" >&2; exit 1; fi
    cp composer.json /var/www/html/.md-shims/expanded.json
    v="${SHIM_CORE_VERSION:-11.9.1}"
    mkdir -p vendor/composer vendor/bin web/core/lib
    printf '%s\n' '<?php' "require_once '/usr/local/composer/vendor/autoload.php';" \
      "require_once __DIR__ . '/../web/core/lib/Drupal.php';" > vendor/autoload.php
    printf '<?php class Drupal { const VERSION = "%s"; }\n' "$v" > web/core/lib/Drupal.php
    echo patched > web/core/core.patched
    echo '{"packages":[{"name":"drupal/core","installation-source":"dist"}]}' > vendor/composer/installed.json
    printf '{"packages":[{"name":"drupal/core","version":"%s","source":{"type":"git","url":"https://github.com/drupal/core.git","reference":"%s"}}],"packages-dev":[]}\n' \
      "$v" "0123456789abcdef0123456789abcdef01234567" > composer.lock
    ;;
esac
exit 0
SHIM

  cat > "${d}/git" <<'SHIM'
#!/usr/bin/env bash
L=/var/www/html/.md-shims/log
args=("$@")
dir=.
if [ "$1" = "-C" ]; then dir="$2"; shift 2; fi
if [ "$1" = "-c" ]; then shift 2; fi
case "$1" in
  fetch)
    echo "GIT:fetch ${*:2}" >> "$L"
    case "${SHIM_GIT_FETCH_FAIL:-}" in
      all) exit 128 ;;
      sha) case "${*: -1}" in refs/tags/*) ;; *) exit 128 ;; esac ;;
    esac
    exit 0
    ;;
  checkout)
    echo "GIT:checkout ${*:2}" >> "$L"
    mkdir -p "${dir}/tests"
    echo '<?php // from source' > "${dir}/tests/bootstrap.php"
    echo 'from source' > "${dir}/core.patched"
    exit 0
    ;;
esac
exec /usr/bin/git "${args[@]}"
SHIM
  chmod +x "${d}"/*
}

# Run the variants script from the module directory, so the exit code isn't
# flattened by `ddev`, with the shims first on PATH and extra environment
# assignments. BASH_ENV is cleared: DDEV's /etc/bash.nointeractive.bashrc
# rebuilds PATH in every non-interactive bash, which would drop the shims.
# Usage: _variants "<VAR=value …>" <subcommand> [<args>…]
_variants() {
  local env="${1}"
  shift
  ddev exec "cd /var/www/html/${MODULE} && BASH_ENV= PATH=${SHIMS}:\$PATH MODULE_DEVELOPER_TEMPLATES_BASE_URL=${BASE_URL} ${env} bash /var/www/html/.ddev/commands/web/variants $*"
}

_log() {
  ddev exec "cat ${LOG}"
}

_clear_log() {
  ddev exec ": > ${LOG}"
}

_stamp() {
  ddev exec "jq -r '${2}' ${BUILD}/${1}/.module-developer/stamp.json"
}

_ci_yml() {
  printf '%s\n' "$@" > "${MODULE}/.gitlab-ci.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
}

# Assert the `variants list` row for <variant> matches an extended regex.
_assert_row() {
  local line
  line="$(printf '%s\n' "${output}" | grep -E "^${1} " || true)"
  if ! printf '%s\n' "${line}" | grep -Eq "^${1} +${2}"; then
    echo "Row for ${1}: '${line}'"
    echo "Expected: ^${1} +${2}"
    echo "Full output:"
    echo "${output}"
    return 1
  fi
}

# ---------------------------------------------------------------------------
# build: what runs
# ---------------------------------------------------------------------------

@test "build: runs the composer job with the variant's PHP, environment and arguments" {
  _ci_yml 'variables:' '  COMPOSER_NO_AUDIT: "1"'
  run _variants "" build current
  assert_success
  assert_output --partial "Building current for clean_module"
  assert_output --partial "Drupal core ~11.0, PHP 8.3 (${SHIMS}/php8.3)"
  assert_output --partial "Built current for clean_module: Drupal 11.9.1, PHP 8.3."

  run _log
  # Composer runs with php8.3 (CORE_PHP_MIN through _TARGET_PHP), in the build root.
  assert_line "PHPBIN:php8.3 composer"
  assert_line "PHPBIN:php8.3 expand_composer_json.php"
  assert_line "PHPBIN:php8.3 symlink_project.php"
  assert_line "COMPOSER_ARGS:install --prefer-dist"
  assert_line "COMPOSER_PWD:${BUILD}/current"
  # Its own COMPOSER_HOME; the project's Composer cache; CI's COMPOSER_* variables.
  assert_line "COMPOSER_ENV:COMPOSER_HOME=${BUILD}/current/.module-developer/composer-home"
  assert_line "COMPOSER_ENV:COMPOSER_CACHE_DIR=/mnt/ddev-project-cache/composer"
  assert_line "COMPOSER_ENV:COMPOSER_NO_INTERACTION=1"
  assert_line "COMPOSER_ENV:COMPOSER_NO_AUDIT=1"
  # drush is "installed" (the shim's `show` succeeds), so not required.
  refute_output --partial "COMPOSER_ARGS:require"
  # No Lenient plugin without _LENIENT_ALLOW_LIST.
  refute_output --partial "COMPOSER_ARGS:global"
  # The locked core commit is shallow-fetched.
  assert_line "GIT:fetch -q --depth 1 origin ${LOCKED_REF}"
  assert_line "GIT:checkout -q FETCH_HEAD"

  # expand_composer_json.php got DRUPAL_CORE and PROJECT_NAME.
  run ddev exec "jq -r '.name, .\"require-dev\"[\"drupal/core-recommended\"], .\"require-dev\"[\"drupal/core-dev\"], .\"minimum-stability\"' ${SHIMS}/expanded.json"
  assert_success
  assert_output "$(printf '%s\n' drupal/clean_module '~11.0' '~11.0' dev)"
}

@test "build: max-php uses php8.5; next-minor overrides the module's minimum-stability" {
  printf '{"name": "drupal/clean_module", "minimum-stability": "stable"}\n' > "${MODULE}/composer.json"
  ddev mutagen sync >/dev/null 2>&1 || true

  run _variants "" build max-php
  assert_success
  run _log
  assert_line "PHPBIN:php8.5 composer"
  refute_output --partial "PHPBIN:php8.3"
  run ddev exec "jq -r '.\"minimum-stability\", .\"require-dev\"[\"drupal/core-recommended\"]' ${SHIMS}/expanded.json"
  assert_output "$(printf '%s\n' stable '~11.0')"

  run _variants "" build next-minor
  assert_success
  run ddev exec "jq -r '.\"minimum-stability\", .\"require-dev\"[\"drupal/core-recommended\"]' ${SHIMS}/expanded.json"
  assert_output "$(printf '%s\n' dev '11.5.x-dev')"
}

@test "build: _LENIENT_ALLOW_LIST, _COMPOSER_PATCHES_FILE and COMPOSER_EXTRA as CI passes them" {
  echo '{"patches": {}}' > "${MODULE}/patches.json"
  _ci_yml 'variables:' '  _LENIENT_ALLOW_LIST: "token, pathauto"' '  _COMPOSER_PATCHES_FILE: patches.json' \
    '  COMPOSER_EXTRA: "--no-progress --no-scripts"'
  run _variants "" build current
  assert_success

  run _log
  assert_line "COMPOSER_ARGS:global config --no-plugins allow-plugins.mglaman/composer-drupal-lenient true"
  assert_line "COMPOSER_ARGS:global require mglaman/composer-drupal-lenient"
  assert_line "COMPOSER_ARGS:install --prefer-dist --no-progress --no-scripts"
  # The global require goes to the build's own COMPOSER_HOME.
  assert_line "COMPOSER_ENV:COMPOSER_HOME=${BUILD}/current/.module-developer/composer-home"

  run ddev exec "jq -c '.extra[\"drupal-lenient\"][\"allowed-list\"], .extra[\"patches-file\"]' ${SHIMS}/expanded.json"
  assert_output "$(printf '%s\n' '["drupal/token","drupal/pathauto"]' '"patches.json"')"
  # The patches file reached the build root as a link to the live file.
  run ddev exec "readlink ${BUILD}/current/patches.json"
  assert_output "../../../../www/html/${MODULE}/patches.json"
}

@test "build: requires drush when it's missing, as CI's require-drush step does" {
  run _variants "SHIM_DRUSH_SHOW=1" build current
  assert_success
  run _log
  assert_line "COMPOSER_ARGS:require --dev --update-with-all-dependencies --prefer-dist drush/drush"
  run _stamp current .drush
  assert_output "installed"
}

# ---------------------------------------------------------------------------
# build: what it produces
# ---------------------------------------------------------------------------

@test "build: the stamp records the inputs, installed core and status" {
  run _variants "" build current
  assert_success

  run _stamp current '[.status, .variant, .module, .installed_core, .core_ref, .inputs.core, .inputs.php, .inputs.templates, .inputs.source, .inputs.composer_json] | join(" ")'
  assert_output "built current clean_module 11.9.1 ${LOCKED_REF} ~11.0 8.3 project/gitlab_templates@default-ref ${MODULE} none"
  run _stamp current '.inputs.expand_script'
  assert_output "$(shasum -a 256 "${DIR}/tests/testdata/upstream/scripts/expand_composer_json.php" | cut -d' ' -f1)"
  run _stamp current '(.built_at > 0) and (.input_hash | length == 64)'
  assert_output "true"
}

@test "build: core's test files come from the locked commit; patched files are kept" {
  run _variants "" build current
  assert_success
  run ddev exec "cat ${BUILD}/current/web/core/tests/bootstrap.php ${BUILD}/current/web/core/core.patched; test -f ${BUILD}/current/web/core/.env && echo env; test -e ${BUILD}/current/web/core/.git || echo no-git"
  assert_output "$(printf '%s\n' '<?php // from source' patched env no-git)"
}

@test "build: relative symlinks back to the live module; Composer's write targets are copied" {
  mkdir -p "${MODULE}/recipes/demo" "${MODULE}/vendor/foo"
  echo "root = true" > "${MODULE}/.editorconfig"
  echo "{}" > "${MODULE}/recipes/demo/recipe.yml"
  ddev mutagen sync >/dev/null 2>&1 || true
  run _variants "" build current
  assert_success

  # In the project folder, from symlink_project.php, made relative.
  run ddev exec "readlink ${BUILD}/current/${MODULE}/src; readlink -f ${BUILD}/current/${MODULE}/src"
  assert_line --index 0 "../../../../../../../../www/html/${MODULE}/src"
  assert_line --index 1 "/var/www/html/${MODULE}/src"
  run ddev exec "find ${BUILD}/current/${MODULE} -maxdepth 1 -type l -lname '/*'"
  assert_output ""

  # At the build root: links for the rest, copies of what Composer writes.
  run ddev exec "cd ${BUILD}/current && readlink src clean_module.info.yml && test ! -L composer.json && test ! -L .editorconfig && test ! -L recipes && test -f recipes/demo/recipe.yml && test ! -e vendor/foo && echo ok"
  assert_line --index 0 "../../../../www/html/${MODULE}/src"
  assert_line --index 1 "../../../../www/html/${MODULE}/clean_module.info.yml"
  assert_line --index 2 "ok"
  # The live source is untouched.
  run ddev exec "cat /var/www/html/${MODULE}/.editorconfig; test ! -e /var/www/html/${MODULE}/composer.json && echo no-composer-json"
  assert_output "$(printf '%s\n' 'root = true' no-composer-json)"
}

@test "build: a module repository's gitignored entries stay out, as in a CI clone" {
  mkdir -p "${MODULE}/node_modules/x"
  printf 'node_modules/\n' > "${MODULE}/.gitignore"
  ddev mutagen sync >/dev/null 2>&1 || true
  ddev exec "cd /var/www/html/${MODULE} && git init -q"
  run _variants "" build current
  assert_success
  run ddev exec "cd ${BUILD}/current && ls -A . ${MODULE}"
  assert_success
  assert_output --partial ".gitignore"
  refute_output --partial "node_modules"
}

@test "build: a top-level web/ directory fails, as CI's _WEB_ROOT check does" {
  mkdir -p "${MODULE}/web/x"
  ddev mutagen sync >/dev/null 2>&1 || true
  run _variants "" build current
  assert_failure 1
  assert_output --partial "contains a top-level directory named 'web' which is the same as the variable _WEB_ROOT"
  run _stamp current '.status'
  assert_output "failed"
}

@test "build: no temporary files are left, after success and after failure" {
  run _variants "" build current
  assert_success
  run ddev exec "cd ${BUILD}/current && ls -A . .module-developer"
  refute_output --partial "expand_composer_json.php"
  refute_output --partial "symlink_project.php"
  refute_output --partial "tmp"
  refute_output --partial "step"

  run _variants "SHIM_GIT_FETCH_FAIL=all" build current --force
  assert_failure 1
  run ddev exec "cd ${BUILD}/current && ls -A . .module-developer"
  refute_output --partial "expand_composer_json.php"
  refute_output --partial "symlink_project.php"
  refute_output --partial "tmp"
}

# ---------------------------------------------------------------------------
# build: when it doesn't run, or fails
# ---------------------------------------------------------------------------

@test "build: a fresh build is skipped; --force rebuilds" {
  run _variants "" build current
  assert_success
  _clear_log

  run _variants "" build current
  assert_success
  assert_output --partial "current for clean_module is already built and up to date (Drupal 11.9.1"
  run _log
  refute_output --partial "COMPOSER_ARGS:install"

  run _variants "" build current --force
  assert_success
  run _log
  assert_output --partial "COMPOSER_ARGS:install --prefer-dist"
}

@test "build: a failed composer install exits 1 and records the status failed" {
  run _variants "SHIM_COMPOSER_FAIL=1" build current
  assert_failure 1
  assert_output --partial "shim: composer install failed"
  assert_output --partial "Building current for clean_module FAILED (composer install --prefer-dist)."
  run _stamp current '[.status, .failed_step, .error] | join("|")'
  assert_output "failed|composer install --prefer-dist|composer install failed"

  run _variants "" list
  _assert_row current 'yes +~11\.0 +8\.3 +- +failed +- +[0-9.]+[KMG] +[0-9]+s +composer install failed$'

  # A build that started and failed has a log, and running against it says where.
  run _variants "" run current phpstan
  assert_failure 1
  assert_output --partial "The current build of clean_module failed (composer install failed), so it can't be used. Fix the problem and run 'ddev variants build current'; the log is ${DATA}/clean_module/current/.module-developer/build.log."
}

@test "build: a missing php\${V} exits 1 and records failed; an existing build isn't touched" {
  run _variants "" build previous-major
  assert_failure 1
  assert_output --partial "Can't build previous-major for clean_module: PHP 8.1 not in image"
  run _stamp previous-major '.status'
  assert_output "failed"
  run _variants "" list
  _assert_row previous-major 'no +~10\.0 +8\.1 +- +failed +- .* +PHP 8\.1 not in image: the web container has no php8\.1$'

  # The preflight refused it, so nothing was built and there is no log to
  # point at; the missing PHP has a TROUBLESHOOTING.md entry.
  run _variants "" run previous-major phpstan
  assert_failure 1
  assert_output --partial "The previous-major build of clean_module failed (PHP 8.1 not in image: the web container has no php8.1), so it can't be used. It was refused before anything was built, so there is no build log. Fix the problem and run 'ddev variants build previous-major'. See \"A variant needs a PHP version the web container doesn't have\" in TROUBLESHOOTING.md."
  refute_output --partial "build.log"

  # With a good build in place, a build that can't start leaves it alone.
  run _variants "" build max-php
  assert_success
  _ci_yml 'composer (max PHP version):' '  variables:' '    PHP_VERSION: "9.9"'
  run _variants "" build max-php --force
  assert_failure 1
  assert_output --partial "The existing build is left as it was."
  run _stamp max-php '.status'
  assert_output "built"
}

@test "build: a release falls back to fetching its tag; a -dev core doesn't" {
  run _variants "SHIM_GIT_FETCH_FAIL=sha" build current
  assert_success
  run _log
  assert_line "GIT:fetch -q --depth 1 origin ${LOCKED_REF}"
  assert_line "GIT:fetch -q --depth 1 origin refs/tags/11.9.1"

  run _variants "SHIM_GIT_FETCH_FAIL=sha SHIM_CORE_VERSION=11.5.x-dev" build current --force
  assert_failure 1
  assert_output --partial "could not fetch drupal/core ${LOCKED_REF} from https://github.com/drupal/core.git"
  refute_output --partial "refs/tags/11.5.x-dev"
}

@test "build: argument errors exit 2; no module exits 1" {
  run _variants "" build
  assert_failure 2
  assert_output --partial "Missing <variant>"
  run _variants "" build nope
  assert_failure 2
  assert_output --partial "Unknown variant: nope"
  run ddev exec "cd /var/www/html && BASH_ENV= PATH=${SHIMS}:\$PATH MODULE_DEVELOPER_TEMPLATES_BASE_URL=${BASE_URL} bash .ddev/commands/web/variants build current"
  assert_failure 1
  assert_output --partial "No module found at ."
}

# ---------------------------------------------------------------------------
# list
# ---------------------------------------------------------------------------

@test "list: a fresh build shows the installed core, size and age" {
  run _variants "" build current
  assert_success
  run _variants "" list
  assert_success
  assert_output --partial "Builds:           ${BUILD}/ (module ${MODULE})"
  assert_output --regexp "VARIANT +OPTED IN +CORE +PHP +STABILITY +STATUS +INSTALLED +SIZE +AGE +NOTE"
  _assert_row current 'yes +~11\.0 +8\.3 +- +fresh +11\.9\.1 +[0-9.]+[KMG] +[0-9]+s *$'
  _assert_row max-php 'no +~11\.0 +8\.5 +- +not built +- +- +- *$'
}

@test "list: a build goes stale when composer.json, the PHP version or the upstream script changes" {
  run _variants "" build current
  assert_success

  echo '{"name": "drupal/clean_module"}' > "${MODULE}/composer.json"
  ddev mutagen sync >/dev/null 2>&1 || true
  run _variants "" list
  _assert_row current 'yes +~11\.0 +8\.3 +- +stale +11\.9\.1 .* +composer\.json changed$'

  _ci_yml 'variables:' '  _TARGET_PHP: "8.5"'
  run _variants "" list
  _assert_row current 'yes +~11\.0 +8\.5 +- +stale +11\.9\.1 .* +composer\.json changed; PHP 8\.3 → 8\.5$'

  # A stale build is rebuilt without --force.
  run _variants "" build current
  assert_success
  assert_output --partial "Rebuilding: the build is stale (composer.json changed; PHP 8.3 → 8.5)."

  # A changed upstream script (after the cache refreshes) makes it stale too.
  echo "// changed" >> "${TESTDIR}/${UPSTREAM_DIR}/project/gitlab_templates/-/raw/default-ref/scripts/expand_composer_json.php"
  ddev mutagen sync >/dev/null 2>&1 || true
  run _variants "MODULE_DEVELOPER_UPSTREAM_CACHE_TTL=0" list
  _assert_row current '.* +stale +11\.9\.1 .* +expand_composer_json\.php changed upstream$'
}

@test "list: the templates ref's name doesn't make a build stale; IGNORE_PROJECT_DRUPAL_CORE_VERSION, _COMPOSER_SYMLINK and COMPOSER_* variables do" {
  run _variants "" build current
  assert_success

  # The same templates under another name (a pinned commit for default-ref).
  local up="${TESTDIR}/${UPSTREAM_DIR}/project/gitlab_templates/-/raw"
  rm -rf "${up}/36d594cc"
  cp -R "${up}/default-ref" "${up}/36d594cc"
  _ci_yml 'include:' "  - project: 'project/gitlab_templates'" "    ref: '36d594cc'" "    file: ['/includes/include.drupalci.main.yml']"
  run _variants "" list
  assert_output --partial "Templates:        project/gitlab_templates @ 36d594cc"
  _assert_row current 'yes +~11\.0 +8\.3 +- +fresh +11\.9\.1 '
  run _stamp current '.inputs.templates'
  assert_output "project/gitlab_templates@default-ref"

  _ci_yml 'variables:' '  _COMPOSER_SYMLINK: "0"'
  run _variants "" list
  _assert_row current '.* +stale +11\.9\.1 .* +_COMPOSER_SYMLINK - → 0$'

  _ci_yml "'composer':" '  variables:' '    IGNORE_PROJECT_DRUPAL_CORE_VERSION: "0"'
  run _variants "" list
  _assert_row current '.* +stale +11\.9\.1 .* +IGNORE_PROJECT_DRUPAL_CORE_VERSION 1 → 0$'

  _ci_yml 'variables:' '  COMPOSER_NO_AUDIT: "1"'
  run _variants "" list
  _assert_row current '.* +stale +11\.9\.1 .* +COMPOSER_\* variables changed$'
  rm -rf "${up}/36d594cc"
}

# ---------------------------------------------------------------------------
# clean
# ---------------------------------------------------------------------------

@test "clean: one variant, then --all for this module only" {
  run _variants "" build current
  assert_success
  run _variants "" build max-php
  assert_success
  # Another module's build, which a module-scoped clean must not touch.
  ddev exec "mkdir -p ${DATA}/other_module/current/.module-developer"

  run _variants "" clean max-php
  assert_success
  assert_output --regexp "Removed the max-php build for clean_module \([0-9.]+[KMG]\)\."
  run ddev exec "cd ${BUILD} && LC_ALL=C ls -A"
  assert_output "$(printf '%s\n' .current.lock current)"
  run _variants "" clean max-php
  assert_success
  assert_output "No max-php build for clean_module; nothing to remove."

  run _variants "" build next-minor
  assert_success
  run _variants "" clean --all
  assert_success
  assert_output --regexp "^Removed 2 build\(s\) for clean_module \([0-9.]+[KMG]\)\.$"
  run ddev exec "LC_ALL=C ls -A ${DATA}; ls ${DATA}/other_module"
  assert_output "$(printf '%s\n' cache other_module current)"
  run _variants "" clean --all
  assert_success
  assert_output "No builds for clean_module; nothing to remove."
}

@test "clean: --everywhere (every module, keeps the cache), --everywhere --everything (empties the volume)" {
  run _variants "" build current
  assert_success
  ddev exec "mkdir -p ${DATA}/other_module/current/.module-developer ${DATA}/other_module/next-major"

  # --everything needs --everywhere; --all (this module) isn't enough.
  run _variants "" clean --everything
  assert_failure 2
  assert_output --partial "it needs --everywhere"
  run _variants "" clean --all --everything
  assert_failure 2
  assert_output --partial "it needs --everywhere"

  run _variants "" clean --everywhere
  assert_success
  assert_output --partial "Removed 3 build(s) for 2 module(s) from the module-developer volume; the upstream cache is kept."
  run ddev exec "ls -A ${DATA}; ls ${DATA}/cache/upstream"
  assert_output "$(printf '%s\n' cache project--gitlab_templates@default-ref)"

  run _variants "" build current
  assert_success
  run _variants "" clean --everywhere --everything
  assert_success
  assert_output --partial "Emptied the module-developer volume"
  run ddev exec "ls -A ${DATA}"
  assert_output ""
}

# Run SQL as root on the test project's db server.
_sql() {
  ddev exec "mysql --no-defaults -h db -u root --password=root -N -B --raw -e \"$1\""
}

# Make the named databases, granted to db as phpunit's build runs do.
_make_dbs() {
  local d
  for d in "$@"; do
    _sql "CREATE DATABASE IF NOT EXISTS \\\`${d}\\\`; GRANT ALL PRIVILEGES ON \\\`${d//_/\\\\_}\\\`.* TO 'db'@'%'" >/dev/null
  done
}

_dbs() {
  _sql "SELECT schema_name FROM information_schema.schemata WHERE schema_name LIKE 'variant%' OR schema_name = 'keep_me' ORDER BY 1"
}

@test "clean: drops the build databases with their grants: one variant, --all, --everywhere" {
  _make_dbs variant_clean_module__next_minor variant_clean_module__current variant_other_module__current
  # Not a build database (no __<variant>): never dropped.
  _sql "CREATE DATABASE IF NOT EXISTS variant_notes; CREATE DATABASE IF NOT EXISTS keep_me" >/dev/null

  # No build left, but the database is dropped, and its grant revoked.
  run _variants "" clean next-minor
  assert_success
  assert_output $'No next-minor build for clean_module; nothing to remove.\nDropped the database variant_clean_module__next_minor.'
  run _sql "SHOW GRANTS FOR db@'%'"
  refute_output --partial 'next\_minor'
  assert_output --partial 'variant\_clean\_module\_\_current'

  run _variants "" build current
  assert_success
  run _variants "" clean --all
  assert_success
  assert_line "Dropped the database variant_clean_module__current."
  refute_output --partial "other_module"
  run _dbs
  assert_output $'keep_me\nvariant_notes\nvariant_other_module__current'

  _make_dbs variant_clean_module__max_php
  run _variants "" clean --everywhere
  assert_success
  assert_line "Dropped the database variant_clean_module__max_php."
  assert_line "Dropped the database variant_other_module__current."
  run _dbs
  assert_output $'keep_me\nvariant_notes'
  run _sql "SHOW GRANTS FOR db@'%'"
  refute_output --partial 'variant'

  _make_dbs variant_clean_module__next_major
  run _variants "" clean --everywhere --everything
  assert_success
  assert_line "Dropped the database variant_clean_module__next_major."
  run _dbs
  assert_output $'keep_me\nvariant_notes'
  _sql "DROP DATABASE variant_notes; DROP DATABASE keep_me" >/dev/null
}

@test "clean: an unreachable db server is a warning, not a failure" {
  mkdir -p .md-shims/nodb
  printf '#!/usr/bin/env bash\necho "ERROR 2002 (HY000): Can'"'"'t connect to server on '"'"'db'"'"'" >&2\nexit 1\n' > .md-shims/nodb/mysql
  chmod +x .md-shims/nodb/mysql
  ddev mutagen sync >/dev/null 2>&1 || true
  run _variants "DDEV_DATABASE=mariadb:11.8 PATH=${SHIMS}/nodb:\$PATH" clean --all
  assert_success
  assert_line "No builds for clean_module; nothing to remove."
  assert_line "Warning: couldn't reach the db server to drop the build databases (ERROR 2002 (HY000): Can't connect to server on 'db')."
}

@test "db name: variant_<module>__<variant>; long module names are shortened with a hash" {
  run ddev exec "source /mnt/ddev_config/module-developer/lib/init.sh; source /mnt/ddev_config/module-developer/lib/ci-versions.sh; source /mnt/ddev_config/module-developer/lib/variants.sh
    ddev_module_developer_variant_db_name clean_module next-minor; echo
    ddev_module_developer_variant_db_name My-Theme current; echo
    n=\$(ddev_module_developer_variant_db_name a_very_long_module_name_that_goes_on_and_on_and_on_forever previous-minor); echo \$n \${#n}
    m=\$(ddev_module_developer_variant_db_name a_very_long_module_name_that_goes_on_and_on_and_on_forever_2 previous-minor); [ \"\$n\" != \"\$m\" ] && echo distinct"
  assert_success
  assert_line --index 0 "variant_clean_module__next_minor"
  assert_line --index 1 "variant_my_theme__current"
  assert_line --index 2 --regexp "^variant_a_very_long_module_name_that_g_[0-9a-f]{8}__previous_minor 63$"
  assert_line --index 3 "distinct"
}

# ---------------------------------------------------------------------------
# copy and shell
# ---------------------------------------------------------------------------

@test "copy: into a gitignored folder, with relative links that resolve from the copy" {
  run _variants "" copy current .
  assert_failure 1
  assert_output --partial "current isn't built for clean_module"

  run _variants "" build current
  assert_success
  run _variants "" copy current "${MODULE}"
  assert_success
  assert_output --partial "Copied to .ddev/module-developer/variant-copies/clean_module/current/${MODULE} ("

  local copies="${TESTDIR}/.ddev/module-developer/variant-copies"
  ddev mutagen sync >/dev/null 2>&1 || true
  run cat "${copies}/.gitignore"
  assert_line --index 1 "*"
  # The module links were rewritten for the copy's location: relative, and
  # they resolve on the host.
  run readlink "${copies}/clean_module/current/${MODULE}/src"
  assert_output "../../../../../../../../../${MODULE}/src"
  run cat "${copies}/clean_module/current/${MODULE}/clean_module.info.yml"
  assert_success
  assert_output --partial "name:"

  # A path outside the build is refused.
  run _variants "" copy current ../../etc
  assert_failure 1
  assert_output --partial "isn't inside the current build"
  run _variants "" copy current
  assert_failure 2
}

@test "shell: runs in the build with the variant's PHP as php and vendor/bin on PATH" {
  run _variants "" shell current
  assert_failure 1
  assert_output --partial "current isn't built for clean_module"

  run _variants "" build current
  assert_success
  run ddev exec "cd /var/www/html/${MODULE} && printf 'pwd\nreadlink \"\$(command -v php)\"\necho \"\$PATH\"\necho \"\$COMPOSER_HOME\"\n' | BASH_ENV= PATH=${SHIMS}:\$PATH MODULE_DEVELOPER_TEMPLATES_BASE_URL=${BASE_URL} bash /var/www/html/.ddev/commands/web/variants shell current 2>/dev/null"
  assert_success
  assert_line --index 0 "${BUILD}/current"
  assert_line --index 1 "${SHIMS}/php8.3"
  assert_line --index 2 --regexp "^${BUILD}/current/\.module-developer/bin:${BUILD}/current/vendor/bin:"
  assert_line --index 3 "${BUILD}/current/.module-developer/composer-home"
}

# ---------------------------------------------------------------------------
# A real build (nightly)
# ---------------------------------------------------------------------------

# bats test_tags=release
@test "release: a real build of current installs core with its test files; Unit, Kernel and Functional tests run on its database" {
  # The test classes from tests/testdata/phpunit_tests/ (passing ones first),
  # in place before the build, which links the module's top-level entries.
  mkdir -p "${MODULE}/tests/src"
  cp -r "${DIR}/tests/testdata/phpunit_tests/clean/." "${MODULE}/tests/src/"
  ddev mutagen sync >/dev/null 2>&1 || true

  # No shims and the real upstream: network, Packagist and github.com/drupal/core.
  run ddev exec "cd /var/www/html/${MODULE} && bash /var/www/html/.ddev/commands/web/variants build current"
  assert_success
  assert_output --partial "Built current for clean_module: Drupal "
  run ddev exec "cd ${BUILD}/current && test -f web/core/tests/bootstrap.php && test -f web/core/tests/Drupal/KernelTests/KernelTestBase.php && test -x vendor/bin/phpstan && readlink -f ${MODULE}/src"
  assert_success
  assert_output "/var/www/html/${MODULE}/src"
  run ddev exec "cd /var/www/html/${MODULE} && bash /var/www/html/.ddev/commands/web/variants list"
  assert_success
  _assert_row current 'yes +[^ ]+ +[0-9.]+ +- +fresh +[0-9]+\.[0-9]+\.[0-9]+'

  # The clean tests pass: Unit, Kernel and Functional (on the build's own
  # server, under /web as in CI), on the build's own database on the
  # project's db server. The test project has no Selenium, so there would be
  # nothing else to leave out.
  run ddev exec "cd /var/www/html/${MODULE} && bash /var/www/html/.ddev/commands/web/variants run current phpunit"
  assert_success
  assert_output --partial "database variant_clean_module__current (SIMPLETEST_DB=mysql://db:db@db/variant_clean_module__current)"
  assert_output --regexp "Serving the build at http://web:[0-9]+/web with PHP's built-in server \(php[0-9.]+, 4 workers\)\."
  refute_output --partial "Not run against a build"
  # Core's run-tests.sh runs them, as CI's job does, one process per class:
  # each passes, without a deprecation or a non-zero exit code.
  assert_output --partial "Running core's run-tests.sh"
  local c
  for c in Unit Kernel Functional; do
    assert_line --regexp "ModuleDeveloper${c}Test +1 passed\$"
  done
  # The Functional test's site was installed with a prefix and dropped; the
  # server's log is kept, with the test's requests in it (the built-in server
  # logs a connection, not its path, for what its router handles; the one
  # from 127.0.0.1 is the readiness check), and no server is left.
  run ddev exec "mysql --no-defaults -h db -u root --password=root -N -B -e \"SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = 'variant_clean_module__current'\""
  assert_output "0"
  run ddev exec "grep ' Accepted\$' ${BUILD}/current/.module-developer/php-server.log | grep -vc ' 127[.]0[.]0[.]1:'; ls ${BUILD}/current/.module-developer/ | grep -c '^php-server-' || true; pgrep -fc 'php-server-route[r]' || true"
  assert_line --index 0 --regexp '^[1-9][0-9]*$'
  assert_line --index 1 "0"
  assert_line --index 2 "0"
  run ddev exec "mysql --no-defaults -h db -u root --password=root -N -B -e \"SHOW DATABASES LIKE 'variant%'\""
  assert_output "variant_clean_module__current"

  # The dirty ones fail, both of them.
  cp -r "${DIR}/tests/testdata/phpunit_tests/dirty/." "${MODULE}/tests/src/"
  ddev mutagen sync >/dev/null 2>&1 || true
  run ddev exec "cd /var/www/html/${MODULE} && bash /var/www/html/.ddev/commands/web/variants run current phpunit"
  assert_failure
  for c in Unit Kernel Functional; do
    assert_line --regexp "ModuleDeveloper${c}Test +.*1 failed"
  done

  # clean drops the database and its grant.
  run ddev exec "cd /var/www/html/${MODULE} && bash /var/www/html/.ddev/commands/web/variants clean current"
  assert_success
  assert_output --partial "Dropped the database variant_clean_module__current."
  run ddev exec "mysql --no-defaults -h db -u root --password=root -N -B -e \"SHOW DATABASES LIKE 'variant%'; SHOW GRANTS FOR db@'%'\""
  refute_output --partial "variant"
  rm -rf "${MODULE}/tests"
}
