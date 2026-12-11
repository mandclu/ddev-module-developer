#!/usr/bin/env bats

# Upstream version resolution (module-developer/lib/ci-versions.sh) and the
# read-only `ddev variants list`.
#
# No network: the upstream files come from tests/testdata/upstream/, copied
# into the test project under the same path layout as
# git.drupalcode.org/<repo>/-/raw/<ref>/includes/, and read through
# MODULE_DEVELOPER_TEMPLATES_BASE_URL=file://… (test-only). A missing or
# present php${V} is controlled with PATH shims. The cache lives in the
# project's real module-developer volume and is emptied before each test.

load helpers

MODULE="web/modules/custom/clean_module"
UPSTREAM_DIR=".md-upstream"
BASE_URL="file:///var/www/html/${UPSTREAM_DIR}"
CACHE_DIR="/var/lib/module-developer/cache"

setup_file() {
  set -eu -o pipefail

  export PROJNAME="test-module-developer-ci-versions"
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
  rm -rf "${UPSTREAM_DIR}" .md-shims
  rm -f .gitlab-ci.yml "${MODULE}/.gitlab-ci.yml"
  ddev exec "rm -rf ${CACHE_DIR}"
}

setup() {
  _cleanup
  _upstream default-ref
}

teardown() {
  _cleanup
}

# Publish the fixture upstream files for <ref>, optionally with sed
# expressions applied to both (e.g. to make a ref's values distinguishable).
# Usage: _upstream <ref> [<sed-expression>]
_upstream() {
  local ref="${1}" expr="${2:-}" name dest
  dest="${TESTDIR}/${UPSTREAM_DIR}/project/gitlab_templates/-/raw/${ref}/includes"
  mkdir -p "${dest}"
  for name in hidden-variables variables; do
    if [ -n "${expr}" ]; then
      sed -e "${expr}" "${DIR}/tests/testdata/upstream/${name}.yml" > "${dest}/include.drupalci.${name}.yml"
    else
      cp "${DIR}/tests/testdata/upstream/${name}.yml" "${dest}/include.drupalci.${name}.yml"
    fi
  done
}

# Run `variants list` from the project root with extra environment
# assignments. The base URL defaults to the fixture; pass
# MODULE_DEVELOPER_TEMPLATES_BASE_URL=… to override it.
# Usage: _list "<VAR=value …>" [<args>…]
_list() {
  local env="${1}"
  shift
  ddev exec "cd /var/www/html && MODULE_DEVELOPER_TEMPLATES_BASE_URL=${BASE_URL} ${env} bash .ddev/commands/web/variants list $*"
}

# Assert the `variants list` row for <variant> matches an extended regex
# (columns are space-padded, so use ' +' between them).
# Usage: _assert_row <variant> <regex>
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
# The volume
# ---------------------------------------------------------------------------

@test "volume: the project-scoped volume is mounted and writable by the web user" {
  run docker volume inspect "${PROJNAME}-module-developer"
  assert_success

  run ddev exec 'id -u; stat -c "%u %a" /var/lib/module-developer; touch /var/lib/module-developer/probe && rm /var/lib/module-developer/probe && echo writable'
  assert_success
  assert_output --partial "writable"
  # Owned by the web user, not root.
  local uid
  uid="$(printf '%s\n' "${output}" | sed -n 1p)"
  assert_line --index 1 --regexp "^${uid} "
}

# ---------------------------------------------------------------------------
# Defaults and opt-ins
# ---------------------------------------------------------------------------

@test "list: upstream defaults with no .gitlab-ci.yml, every variant not built" {
  run _list ""
  assert_success
  assert_output --partial "CI settings from: (no .gitlab-ci.yml found; upstream defaults)"
  assert_output --partial "Without a pipeline, ddev checks runs no variants (only those named with --variants)."
  assert_output --partial "Templates:        project/gitlab_templates @ default-ref (default)"
  assert_output --partial "Upstream files:   downloaded just now"
  _assert_row current        'yes +~11\.0 +8\.3 +- +not built +- +- +- *$'
  _assert_row max-php        'no +~11\.0 +8\.5 +- +not built +- +- +- *$'
  _assert_row previous-minor 'no +~11\.3\.0 +8\.3 +- +not built +- +- +- *$'
  _assert_row previous-major 'no +~10\.0 +8\.1 +- +not built +- +- +- +PHP 8\.1 not in image$'
  _assert_row next-minor     'no +11\.5\.x-dev +8\.3 +dev +not built +- +- +- *$'
  _assert_row next-major     'no +main-dev +8\.5 +dev +not built +- +- +- *$'
}

@test "list: each OPT_IN_TEST_* variable opts its own variant in" {
  local pair var variant other
  for pair in OPT_IN_TEST_MAX_PHP:max-php OPT_IN_TEST_PREVIOUS_MINOR:previous-minor \
              OPT_IN_TEST_PREVIOUS_MAJOR:previous-major OPT_IN_TEST_NEXT_MINOR:next-minor \
              OPT_IN_TEST_NEXT_MAJOR:next-major; do
    var="${pair%%:*}"
    variant="${pair#*:}"
    printf 'variables:\n  %s: "1"\n' "${var}" > "${MODULE}/.gitlab-ci.yml"
    run _list "" "${MODULE}"
    assert_success
    _assert_row "${variant}" 'yes '
    _assert_row current 'yes '
    for other in max-php previous-minor previous-major next-minor next-major; do
      [ "${other}" = "${variant}" ] || _assert_row "${other}" 'no '
    done
  done
}

@test "list: the value: form and an unquoted 1 both opt in" {
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
variables:
  OPT_IN_TEST_NEXT_MINOR:
    value: '1'
    description: 'opt in'
  OPT_IN_TEST_MAX_PHP: 1
YAML
  run _list "" "${MODULE}"
  assert_success
  _assert_row next-minor 'yes '
  _assert_row max-php 'yes '
}

@test "list: OPT_IN_TEST_CURRENT=0 opts out of current" {
  printf 'variables:\n  OPT_IN_TEST_CURRENT: "0"\n' > "${MODULE}/.gitlab-ci.yml"
  run _list "" "${MODULE}"
  assert_success
  _assert_row current 'no +~11\.0 +8\.3 +- +not built +- +- +- *$'
}

@test "list: the module's .gitlab-ci.yml is used when listing from the project root" {
  printf 'variables:\n  OPT_IN_TEST_NEXT_MAJOR: "1"\n' > .gitlab-ci.yml
  printf 'variables:\n  OPT_IN_TEST_NEXT_MINOR: "1"\n' > "${MODULE}/.gitlab-ci.yml"
  run _list "" "${MODULE}"
  assert_success
  assert_output --partial "CI settings from: ${MODULE}/.gitlab-ci.yml"
  _assert_row next-minor 'yes '
  _assert_row next-major 'no '
}

# ---------------------------------------------------------------------------
# Suppressed variants
# ---------------------------------------------------------------------------

@test "list: a blank CORE_* suppresses its variant, with the reason" {
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
variables:
  OPT_IN_TEST_PREVIOUS_MINOR: "1"
  CORE_PREVIOUS_MINOR: ''
  CORE_MAJOR_DEVELOPMENT: ''
YAML
  run _list "" "${MODULE}"
  assert_success
  _assert_row previous-minor 'yes +- +8\.3 +- +not built +- +- +- +CORE_PREVIOUS_MINOR is blank$'
  _assert_row next-major     'no +- +8\.5 +dev +not built +- +- +- +CORE_MAJOR_DEVELOPMENT is blank$'
  _assert_row next-minor     'no +11\.5\.x-dev .*not built +- +- +- *$'
}

@test "list: a blank CORE_* upstream suppresses the variant too" {
  _upstream default-ref "s/^  CORE_PREVIOUS_MINOR: .*/  CORE_PREVIOUS_MINOR: ''/"
  run _list ""
  assert_success
  _assert_row previous-minor '.*CORE_PREVIOUS_MINOR is blank$'
}

@test "list: max PHP is suppressed when CORE_PHP_MAX equals CORE_PHP_MIN" {
  printf "variables:\n  OPT_IN_TEST_MAX_PHP: '1'\n  CORE_PHP_MAX: '8.3'\n" > "${MODULE}/.gitlab-ci.yml"
  run _list "" "${MODULE}"
  assert_success
  _assert_row max-php 'yes +~11\.0 +8\.3 +- +not built +- +- +- +CORE_PHP_MAX equals CORE_PHP_MIN \(8\.3\)$'
}

@test "list: max PHP with its own PHP_VERSION isn't suppressed when CORE_PHP_MAX equals CORE_PHP_MIN" {
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
variables:
  CORE_PHP_MAX: '8.3'
'composer (max PHP version)':
  variables:
    PHP_VERSION: '8.4'
YAML
  run _list "" "${MODULE}"
  assert_success
  _assert_row max-php 'no +~11\.0 +8\.4 +- +not built +- +- +- *$'
}

# ---------------------------------------------------------------------------
# Overrides
# ---------------------------------------------------------------------------

@test "list: top-level overrides of CORE_* and _TARGET_PHP follow through the references" {
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
variables:
  CORE_NEXT_MINOR: '11.6.x-dev'
  _TARGET_PHP: $CORE_PHP_MAX
YAML
  run _list "" "${MODULE}"
  assert_success
  # _TARGET_PHP reaches the variants that don't set PHP_VERSION themselves.
  _assert_row current        '.* +~11\.0 +8\.5 '
  _assert_row previous-minor '.* +~11\.3\.0 +8\.5 '
  _assert_row next-minor     '.* +11\.6\.x-dev +8\.5 +dev '
  # ...but not the ones that do.
  _assert_row previous-major '.* +~10\.0 +8\.1 '
  _assert_row next-major     '.* +main-dev +8\.5 '
}

@test "list: job-level DRUPAL_CORE and PHP_VERSION under composer (…) override the variant" {
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
variables:
  # A top-level DRUPAL_CORE doesn't reach the composer jobs: each sets its own.
  DRUPAL_CORE: '10.1.0'
composer:
  variables:
    DRUPAL_CORE: '~11.2.0'
'composer (next minor)':
  variables:
    DRUPAL_CORE: 11.4.x-dev
    PHP_VERSION: '8.4'
'composer (previous major)':
  variables:
    PHP_VERSION:
      value: '8.3'
YAML
  run _list "" "${MODULE}"
  assert_success
  _assert_row current        '.* +~11\.2\.0 +8\.3 '
  _assert_row next-minor     '.* +11\.4\.x-dev +8\.4 +dev '
  _assert_row previous-major '.* +~10\.0 +8\.3 +- +not built +- +- +- *$'
  _assert_row max-php        '.* +~11\.0 +8\.5 '
}

# ---------------------------------------------------------------------------
# PHP binaries
# ---------------------------------------------------------------------------

@test "list: a PHP version with no php\${V} binary is reported, and a PATH shim makes it available" {
  printf "variables:\n  CORE_PHP_MAX: '9.9'\n" > "${MODULE}/.gitlab-ci.yml"
  run _list "" "${MODULE}"
  assert_success
  _assert_row max-php '.* +9\.9 +- +not built +- +- +- +PHP 9\.9 not in image$'

  make_shim "${TESTDIR}/.md-shims/php9.9" "SHIM:php9.9"
  run _list "PATH=/var/www/html/.md-shims:\$PATH" "${MODULE}"
  assert_success
  _assert_row max-php '.* +9\.9 +- +not built +- +- +- *$'
}

# ---------------------------------------------------------------------------
# Cache and offline behaviour
# ---------------------------------------------------------------------------

@test "cache: a second run within the TTL reads the cache, not the download base" {
  run _list ""
  assert_success
  assert_output --partial "downloaded just now"

  # The base URL now points nowhere; within the TTL nothing is downloaded.
  run _list "MODULE_DEVELOPER_TEMPLATES_BASE_URL=file:///nonexistent"
  assert_success
  assert_output --regexp "Upstream files:   cached, downloaded [0-9-]+ [0-9:]+ UTC \([0-9]+s ago\)"
  _assert_row current 'yes +~11\.0 +8\.3 '
}

@test "cache: past the TTL the files are downloaded again" {
  run _list ""
  assert_success
  _upstream default-ref "s/^  CORE_STABLE: .*/  CORE_STABLE: '~11.9'/"

  run _list ""
  assert_success
  _assert_row current 'yes +~11\.0 '

  run _list "MODULE_DEVELOPER_UPSTREAM_CACHE_TTL=0"
  assert_success
  assert_output --partial "downloaded just now"
  _assert_row current 'yes +~11\.9 '
}

@test "offline with a cache: the cached versions are used, and it says so" {
  run _list ""
  assert_success

  run _list "MODULE_DEVELOPER_TEMPLATES_BASE_URL=file:///nonexistent MODULE_DEVELOPER_UPSTREAM_CACHE_TTL=0"
  assert_success
  assert_output --regexp "Upstream files:   OFFLINE, using the cache from [0-9-]+ [0-9:]+ UTC \([0-9]+s ago\); could not download file:///nonexistent/"
  _assert_row current    'yes +~11\.0 +8\.3 +- +not built +- +- +- *$'
  _assert_row next-minor 'no +11\.5\.x-dev +8\.3 +dev +not built +- +- +- *$'
}

@test "offline without a cache: every variant is unknown" {
  printf 'variables:\n  OPT_IN_TEST_NEXT_MINOR: "1"\n' > "${MODULE}/.gitlab-ci.yml"
  run _list "MODULE_DEVELOPER_TEMPLATES_BASE_URL=file:///nonexistent" "${MODULE}"
  assert_success
  assert_output --partial "Upstream files:   OFFLINE and nothing cached, so versions are unknown"
  _assert_row current    '\? +\? +\? +- +unknown +- +- +- +upstream versions unavailable$'
  _assert_row next-minor 'yes +\? +\? +dev +unknown +- +- +- +upstream versions unavailable$'
  _assert_row next-major '\? +\? +\? +dev +unknown +- +- +- +upstream versions unavailable$'
}

@test "download failure: an HTTP error isn't called offline" {
  run _list "MODULE_DEVELOPER_TEMPLATES_BASE_URL=https://127.0.0.1:9"
  assert_success
  assert_output --partial "OFFLINE and nothing cached"

  # A 404 from a reachable server is a failed download, not offline. Use a
  # throwaway HTTP server inside the container to produce one.
  run ddev exec "cd /tmp && (timeout 10 python3 -m http.server 18765 >/dev/null 2>&1 &) && sleep 1 && cd /var/www/html && MODULE_DEVELOPER_TEMPLATES_BASE_URL=http://127.0.0.1:18765 bash .ddev/commands/web/variants list"
  assert_success
  assert_output --partial "DOWNLOAD FAILED and nothing cached"
  assert_output --partial "returned error: 404"
}

# ---------------------------------------------------------------------------
# Templates ref
# ---------------------------------------------------------------------------

@test "ref: a pinned include: ref: is downloaded and cached separately" {
  _upstream 1.17.1 "s/^  CORE_STABLE: .*/  CORE_STABLE: '~10.9'/"
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
include:
  - project: $_GITLAB_TEMPLATES_REPO
    ref: '1.17.1'
    file:
      - '/includes/include.drupalci.main.yml'
      - '/includes/include.drupalci.variables.yml'
      - '/includes/include.drupalci.workflows.yml'
YAML
  run _list "" "${MODULE}"
  assert_success
  assert_output --partial "Templates:        project/gitlab_templates @ 1.17.1 (from include: ref:)"
  _assert_row current 'yes +~10\.9 '

  run ddev exec "ls ${CACHE_DIR}/upstream"
  assert_success
  assert_output --partial "project--gitlab_templates@1.17.1"
}

@test "ref: the template's \$_GITLAB_TEMPLATES_REF include falls back to default-ref" {
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
include:
  - project: $_GITLAB_TEMPLATES_REPO
    ref: $_GITLAB_TEMPLATES_REF
    file:
      - '/includes/include.drupalci.main.yml'
YAML
  run _list "" "${MODULE}"
  assert_success
  assert_output --partial "Templates:        project/gitlab_templates @ default-ref (default)"
  _assert_row current 'yes +~11\.0 '
}

@test "ref: a pinned include: ref: beats _GITLAB_TEMPLATES_REF, which is ignored with a note" {
  _upstream 1.17.1 "s/^  CORE_STABLE: .*/  CORE_STABLE: '~10.9'/"
  _upstream main "s/^  CORE_STABLE: .*/  CORE_STABLE: '~12.0'/"
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
include:
  - project: $_GITLAB_TEMPLATES_REPO
    ref: '1.17.1'
    file: '/includes/include.drupalci.main.yml'
variables:
  _GITLAB_TEMPLATES_REF: main
YAML
  run _list "" "${MODULE}"
  assert_success
  assert_output --partial "Templates:        project/gitlab_templates @ 1.17.1 (from include: ref:)"
  assert_output --partial "Note:             ignoring _GITLAB_TEMPLATES_REF: main; CI uses it only in manual, scheduled and"
  _assert_row current 'yes +~10\.9 '
}

@test "ref: _GITLAB_TEMPLATES_REF and _GITLAB_TEMPLATES_REPO in the file are ignored, as on push pipelines" {
  _upstream main "s/^  CORE_STABLE: .*/  CORE_STABLE: '~12.0'/"
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
include:
  - project: $_GITLAB_TEMPLATES_REPO
    ref: $_GITLAB_TEMPLATES_REF
    file: '/includes/include.drupalci.main.yml'
variables:
  _GITLAB_TEMPLATES_REF: main
  _GITLAB_TEMPLATES_REPO: issue/gitlab_templates-1234567
YAML
  run _list "" "${MODULE}"
  assert_success
  assert_output --partial "Templates:        project/gitlab_templates @ default-ref (default)"
  assert_output --partial "ignoring _GITLAB_TEMPLATES_REF: main, _GITLAB_TEMPLATES_REPO: issue/gitlab_templates-1234567"
  _assert_row current 'yes +~11\.0 '
}

@test "ref: an issue-fork include: project: is downloaded from the fork; its scripts aren't, as in CI" {
  local dest="${TESTDIR}/${UPSTREAM_DIR}/issue/gitlab_templates-1234567/-/raw/1234567-fix/includes"
  mkdir -p "${dest}"
  sed -e "s/^  CORE_STABLE: .*/  CORE_STABLE: '~11.7'/" "${DIR}/tests/testdata/upstream/hidden-variables.yml" > "${dest}/include.drupalci.hidden-variables.yml"
  cp "${DIR}/tests/testdata/upstream/variables.yml" "${dest}/include.drupalci.variables.yml"
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
include:
  - project: issue/gitlab_templates-1234567
    ref: 1234567-fix
    file: '/includes/include.drupalci.main.yml'
YAML
  run _list "" "${MODULE}"
  assert_success
  assert_output --partial "Templates:        issue/gitlab_templates-1234567 @ 1234567-fix (from include: ref:)"
  assert_output --partial "Scripts, assets:  project/gitlab_templates @ default-ref (default)"
  assert_output --partial "Note:             the include pins issue/gitlab_templates-1234567 @ 1234567-fix, but CI's jobs fetch scripts and assets from project/gitlab_templates @ default-ref unless _CURL_TEMPLATES_REPO and _CURL_TEMPLATES_REF are set too"
  _assert_row current 'yes +~11\.7 '
}

# Publish the fixture scripts for <ref>.
_upstream_scripts() {
  local dest="${TESTDIR}/${UPSTREAM_DIR}/project/gitlab_templates/-/raw/${1}/scripts"
  mkdir -p "${dest}"
  cp "${DIR}/tests/testdata/upstream/scripts/"*.php "${dest}/"
}

@test "ref: scripts and assets come from default-ref when the include is pinned without _CURL_TEMPLATES_REF, as in CI" {
  _upstream 1.17.1 "s/^  CORE_STABLE: .*/  CORE_STABLE: '~10.9'/"
  _upstream_scripts default-ref
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
include:
  - project: $_GITLAB_TEMPLATES_REPO
    ref: '1.17.1'
    file: '/includes/include.drupalci.main.yml'
YAML
  run _list "" "${MODULE}"
  assert_success
  assert_output --partial "Templates:        project/gitlab_templates @ 1.17.1 (from include: ref:)"
  assert_output --partial "Scripts, assets:  project/gitlab_templates @ default-ref (default)"
  assert_output --partial "Note:             the include pins 1.17.1, but CI's jobs fetch scripts and assets from default-ref unless _CURL_TEMPLATES_REF is set too (upstream's docs say to set them to the same values)."
  # The variables still come from the pinned ref; the scripts from default-ref.
  _assert_row current 'yes +~10\.9 '
  run ddev exec "ls ${CACHE_DIR}/upstream/project--gitlab_templates@default-ref/scripts/ ${CACHE_DIR}/upstream/project--gitlab_templates@1.17.1/"
  assert_output --partial "expand_composer_json.php"
  refute_output --regexp "^scripts\$"
}

@test "ref: _CURL_TEMPLATES_REF (and _CURL_TEMPLATES_REPO) say where scripts and assets come from" {
  _upstream 1.17.1
  _upstream_scripts 1.17.1
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
include:
  - project: $_GITLAB_TEMPLATES_REPO
    ref: '1.17.1'
    file: '/includes/include.drupalci.main.yml'
variables:
  PINNED: '1.17.1'
  _CURL_TEMPLATES_REF: $PINNED
YAML
  run _list "" "${MODULE}"
  assert_success
  assert_output --partial "Templates:        project/gitlab_templates @ 1.17.1 (from include: ref:)"
  refute_output --partial "Scripts, assets:"
  refute_output --partial "Note:"
  run ddev exec "ls ${CACHE_DIR}/upstream/project--gitlab_templates@1.17.1/scripts/"
  assert_output --partial "expand_composer_json.php"

  # Unpinned include, another repo and ref for the files.
  local dest="${TESTDIR}/${UPSTREAM_DIR}/issue/gitlab_templates-1234567/-/raw/1234567-fix/scripts"
  mkdir -p "${dest}"
  cp "${DIR}/tests/testdata/upstream/scripts/"*.php "${dest}/"
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
variables:
  _CURL_TEMPLATES_REPO: issue/gitlab_templates-1234567
  _CURL_TEMPLATES_REF: 1234567-fix
YAML
  run _list "" "${MODULE}"
  assert_success
  assert_output --partial "Templates:        project/gitlab_templates @ default-ref (default)"
  assert_output --partial "Scripts, assets:  issue/gitlab_templates-1234567 @ 1234567-fix (from _CURL_TEMPLATES_REF)"
  refute_output --partial "Note:"
  run ddev exec "ls ${CACHE_DIR}/upstream/issue--gitlab_templates-1234567@1234567-fix/scripts/"
  assert_output --partial "expand_composer_json.php"
}

@test "ref: a remote: include URL gives the ref" {
  _upstream 1.9.x "s/^  CORE_STABLE: .*/  CORE_STABLE: '~10.8'/"
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
include:
  - remote: 'https://git.drupalcode.org/project/gitlab_templates/-/raw/1.9.x/includes/include.drupalci.main.yml'
YAML
  run _list "" "${MODULE}"
  assert_success
  assert_output --partial "Templates:        project/gitlab_templates @ 1.9.x (from include: ref:)"
  _assert_row current 'yes +~10\.8 '
}

# ---------------------------------------------------------------------------
# Command surface
# ---------------------------------------------------------------------------

@test "variants: an unknown subcommand exits 2; help works as a ddev command" {
  # ddev itself exits 1 for any failing custom command, and reports the
  # script's own exit status.
  run ddev variants frobnicate
  assert_failure
  assert_output --partial "Unknown subcommand: frobnicate"
  assert_output --partial "exit status 2"

  run ddev variants help
  assert_success
  assert_output --partial "Usage: ddev variants list [path]"
}
