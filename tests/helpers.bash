#!/usr/bin/env bash
# Shared helpers for ddev-module-developer bats tests.
# Loaded by each test file via: load helpers

load "${BATS_TEST_DIRNAME}/test_helper/bats-support/load"
load "${BATS_TEST_DIRNAME}/test_helper/bats-assert/load"

# Test files may run at once (CI passes `bats --jobs`; see
# tests/run-shard.sh), each with its own project. Starting, stopping and
# deleting projects also starts or stops DDEV's shared router, and two of
# those at once can clash over its container, so they take a host-wide lock.
# Without flock (macOS), ddev runs as is.
ddev() {
  case "${1:-}" in
    start|stop|restart|delete|poweroff)
      if command -v flock >/dev/null 2>&1; then
        flock /tmp/ddev-module-developer-bats.lock ddev "$@"
        return
      fi
      ;;
  esac
  command ddev "$@"
}

# Copy a fixture directory from tests/testdata into the active DDEV project.
# Removes any stale destination first so deleted testdata files don't persist.
# Usage: copy_fixture <fixture-name> [<dest-module-name>]
copy_fixture() {
  local src="${1}" dest="${2:-${1}}"
  mkdir -p "${TESTDIR}/web/modules/custom"
  rm -rf "${TESTDIR}/web/modules/custom/${dest}"
  cp -r "${BATS_TEST_DIRNAME}/testdata/${src}" "${TESTDIR}/web/modules/custom/${dest}"
}

remove_fixture() {
  rm -rf "${TESTDIR}/web/modules/custom/${1}"
}

# Give a module a test class, so that `checks` runs PHPUnit on it: CI's
# phpunit jobs (and so `checks`) leave out a module where nothing matches
# **/tests/**/*Test.php, and clean_module has no tests.
# Usage: add_test_class <module dir>
add_test_class() {
  mkdir -p "${1}/tests/src/Unit"
  printf '<?php\n' > "${1}/tests/src/Unit/PlaceholderTest.php"
}

# Create an executable test binary that prints a sentinel, cwd, and arguments,
# then exits with <exit-code> (default 0).
# Usage: make_shim <path> <label> [<exit-code>]
make_shim() {
  local path="${1}" label="${2}" code="${3:-0}"
  mkdir -p "$(dirname "${path}")"
  cat > "${path}" <<SHIM
#!/usr/bin/env bash
echo "${label}"
echo "PWD:\$(pwd)"
echo "ARGS:\$*"
exit ${code}
SHIM
  chmod +x "${path}"
}

# Verify every tool binary is on PATH, all bundled configs are present,
# and all commands are registered with ddev.
#
# The commands checked are a core set every release has, every
# commands/web/<name> the installed version's manifest lists (so a release
# test checks that release's own commands), and any <command> given (the
# directory test passes the repo's commands/web/, so a command missing from
# install.yaml fails there).
# Usage: health_checks [<command>...]
health_checks() {
  # Every command binary must be on PATH inside the web container.
  # phpcompat is excluded: it is a DDEV command script that calls an isolated
  # /usr/local/phpcompat/vendor/bin/phpcs — no standalone binary is on PATH.
  # parallel-lint is installed at container build time. It is not asserted here
  # because older images (pre-rebuild) will not have it yet; fixtures.bats has
  # dedicated tests for both the installed and not-installed paths.
  for cmd in phpcs phpcbf phpstan phpmd rector stylelint eslint cspell phpunit; do
    run ddev exec "command -v ${cmd}"
    assert_success
    assert_output --partial "${cmd}"
  done

  # phpcompat: verify the isolated phpcs 3.x install that the command script uses.
  run ddev exec "test -x /usr/local/phpcompat/vendor/bin/phpcs"
  assert_success

  # phpcs must recognise the Drupal and DrupalPractice standards.
  run ddev exec "phpcs -i"
  assert_success
  assert_output --partial "Drupal"
  assert_output --partial "DrupalPractice"

  # All bundled config files must be present inside the container.
  for cfg in phpcs.xml phpstan.neon phpmd-ruleset.xml .stylelintrc.json .eslintrc.json; do
    run ddev exec "test -f /mnt/ddev_config/module-developer/config/${cfg}"
    assert_success
  done

  # Every command must appear in ddev help.
  local manifest="${TESTDIR}/.ddev/addon-metadata/module-developer/manifest.yaml"
  local -a installed
  run test -f "${manifest}"
  assert_success
  # project_files entries look like "    - commands/web/checks".
  installed=($(sed -n 's|^[[:space:]]*-[[:space:]]*commands/web/\([^[:space:]]*\)[[:space:]]*$|\1|p' "${manifest}"))
  # A manifest whose commands can't be read must not pass as "none to check".
  [ "${#installed[@]}" -gt 0 ]
  run ddev help
  assert_success
  for cmd in checks checks-fixes parallel-lint phpcs phpcbf phpstan phpmd rector stylelint eslint cspell phpunit phpcompat core-js-install "${installed[@]}" "$@"; do
    # As a command ("  <name>  <description>"), not a word in a description.
    assert_line --regexp "^[[:space:]]+${cmd}([[:space:]]|\$)"
  done

  # phpcs smoke-test: exit 0 (clean) or 1 (violations) are fine; 2+ is a fatal error.
  ddev exec "printf '<?php\necho 1;\n' > /tmp/smoke.php"
  run ddev phpcs /tmp/smoke.php
  [ "${status}" -le 1 ]
  ddev exec "rm -f /tmp/smoke.php"
}

# ---------------------------------------------------------------------------
# A fake variant build (tier 2, no network)
# ---------------------------------------------------------------------------
#
# fake_build_setup publishes the fixture upstream files (served through the
# test-only MODULE_DEVELOPER_TEMPLATES_BASE_URL=file://…) and writes php8.3 /
# php8.5 shims that print "PHPBIN:<name>" and run their arguments (a PHP
# script or -r with the image's php).
# fake_build <variant> [<status>] then makes a build of clean_module in the
# module-developer volume by hand: vendor/bin/{phpstan,phpunit,parallel-lint}
# shims that print a BUILD_* label, their working directory, arguments and
# test environment, a bootstrap and behat/mink, the module folder and build
# root linked back to the live module as `variants build` links them, and a
# stamp whose inputs come from the add-on's own _mdv_inputs, so the build is
# fresh. SHIM_EXIT sets the shims' exit code; SHIM_SHOW_INFO and
# SHIM_KILL_PARENT are described in the shim.
#
# The Drupal CMS release history get-dcms-tag.php reads is the fixture
# cms-release-history.xml, through the test-only
# MODULE_DEVELOPER_CMS_RELEASES_URL (FAKE_RELEASES_URL), so nothing reaches
# updates.drupal.org.
#
# in_container_run "<dir>" "<VAR=value …>" <command> [<args>…] runs a command
# script in the container from <dir> (relative to /var/www/html), with the
# shims first on PATH and BASH_ENV cleared (DDEV's
# /etc/bash.nointeractive.bashrc rebuilds PATH in every non-interactive bash).
# Calling the script with bash keeps its exact exit code.

FAKE_SHIMS="/var/www/html/.md-shims"
FAKE_BASE_URL="file:///var/www/html/.md-upstream"
FAKE_RELEASES_URL="file:///var/www/html/.md-upstream/cms-release-history.xml"
FAKE_DATA="/var/lib/module-developer"
FAKE_BUILD="${FAKE_DATA}/clean_module"
FAKE_MODULE="web/modules/custom/clean_module"

fake_build_setup() {
  local name base="${TESTDIR}/.md-upstream/project/gitlab_templates/-/raw/default-ref" v
  mkdir -p "${base}/includes" "${base}/scripts" "${TESTDIR}/.md-shims"
  for name in hidden-variables variables; do
    cp "${DIR}/tests/testdata/upstream/${name}.yml" "${base}/includes/include.drupalci.${name}.yml"
  done
  cp "${DIR}/tests/testdata/upstream/scripts/"*.php "${base}/scripts/"
  cp "${DIR}/tests/testdata/upstream/cms-release-history.xml" "${TESTDIR}/.md-upstream/"
  mkdir -p "${base}/assets"
  cp -R "${DIR}/tests/testdata/upstream/assets/." "${base}/assets/"
  for v in 8.3 8.5; do
    cat > "${TESTDIR}/.md-shims/php${v}" <<'SHIM'
#!/usr/bin/env bash
echo "PHPBIN:$(basename "$0")"
# -S: PHP's built-in server, which tells which PHP it is for (SHIM_PHPBIN).
export SHIM_PHPBIN="$(basename "$0")"
case "$1" in
  *.php | -r | -S) exec /usr/bin/php "$@" ;;
esac
exec "$@"
SHIM
  done
  chmod +x "${TESTDIR}/.md-shims/"php*

  cat > "${TESTDIR}/.md-shims/fake-build.sh" <<'SCRIPT'
#!/usr/bin/env bash
set -eu
variant="$1" status="${2:-built}"
M="/var/www/html/web/modules/custom/clean_module"
B="/var/lib/module-developer/clean_module/${variant}"
F="${B}/web/modules/custom/clean_module"
rm -rf "${B}"
mkdir -p "${B}/.module-developer" "${B}/vendor/bin" "${B}/vendor/behat/mink" "${B}/web/core/tests" "${F}"
echo '<?php' > "${B}/vendor/autoload.php"
echo '<?php' > "${B}/web/core/tests/bootstrap.php"
# What the build's server serves at its base URL: which PHP runs it, and the
# base path (CI's is /<web root>/).
echo '<?php echo "SERVED_BY:" . getenv("SHIM_PHPBIN") . " SCRIPT_NAME:" . $_SERVER["SCRIPT_NAME"];' > "${B}/web/index.php"
for tool in phpstan phpunit parallel-lint phpcs; do
  label="BUILD_$(printf '%s' "${tool}" | tr 'a-z-' 'A-Z_')"
  cat > "${B}/vendor/bin/${tool}" <<SHIM
#!/usr/bin/env bash
echo "${label}"
echo "PWD:\$(pwd)"
echo "ARGS:\$*"
echo "SIMPLETEST_DB:\${SIMPLETEST_DB-unset}"
echo "SIMPLETEST_BASE_URL:\${SIMPLETEST_BASE_URL-unset}"
echo "BROWSERTEST_OUTPUT_DIRECTORY:\${BROWSERTEST_OUTPUT_DIRECTORY-unset}"
echo "SYMFONY_DEPRECATIONS_HELPER:\${SYMFONY_DEPRECATIONS_HELPER-unset}"
echo "MINK_DRIVER_ARGS_WEBDRIVER:\${MINK_DRIVER_ARGS_WEBDRIVER-unset}"
echo "BROWSERTEST_OUTPUT_BASE_URL:\${BROWSERTEST_OUTPUT_BASE_URL-unset}"
echo "PHP_INI_SCAN_DIR:\${PHP_INI_SCAN_DIR-unset}"
if [ -n "\${SIMPLETEST_BASE_URL:-}" ]; then
  echo "SERVED:\$(curl -s --max-time 5 "\${SIMPLETEST_BASE_URL}/")"
  # The base URL without its slash (Apache redirects it), and a path outside
  # the web root.
  echo "SERVED_NOSLASH:\$(curl -s -o /dev/null --max-time 5 -w '%{http_code} %{redirect_url}' "\${SIMPLETEST_BASE_URL}")"
  echo "SERVED_OUTSIDE:\$(curl -s --max-time 5 -w ' %{http_code}' "\${SIMPLETEST_BASE_URL%/*}/vendor/autoload.php" | grep -o 'Not Found.* [0-9]*\$')"
fi
# SHIM_SLEEP: wait this long (killable: INT ends it), after saying so.
if [ -n "\${SHIM_SLEEP:-}" ]; then
  echo "SHIM_SLEEPING"
  sleep "\${SHIM_SLEEP}"
fi
# SHIM_SHOW_INFO: each *.info.yml below the working directory, whether it is
# a file in the build (a copy) or resolves to the live module, and its core
# line. SHIM_KILL_PARENT: kill the command that ran the shim, so that no trap
# of its own runs.
if [ -n "\${SHIM_SHOW_INFO:-}" ]; then
  find -L . -name '*.info.yml' | sort | while IFS= read -r f; do
    case "\$(realpath "\$f")" in /var/lib/module-developer/*) k=build ;; *) k=live ;; esac
    echo "INFO:\${f#./}:\${k}:\$(grep core_version_requirement "\$f")"
  done
fi
[ -z "\${SHIM_KILL_PARENT:-}" ] || kill -9 "\${PPID}"
# SHIM_HOOK: a script run with the tool's name during the run (to stop a
# WebDriver, say); when it fails, the shim exits with its exit code.
if [ -n "\${SHIM_HOOK:-}" ]; then
  bash "\${SHIM_HOOK}" ${tool} || exit \$?
fi
for a in "\$@"; do
  case "\$a" in
    --configuration=*)
      f="\${a#--configuration=}"
      if [ -L "\$f" ]; then echo "CONFIG:link"; else echo "CONFIG:file \$(tr -d '\n' < "\$f")"; fi
      ;;
  esac
done
exit \${SHIM_EXIT:-0}
SHIM
  chmod +x "${B}/vendor/bin/${tool}"
done
for e in $(ls -A "${M}"); do
  ln -s "$(realpath -s -m --relative-to="${F}" "${M}/${e}")" "${F}/${e}"
  ln -s "$(realpath -s -m --relative-to="${B}" "${M}/${e}")" "${B}/${e}"
done

# The add-on's libraries aren't written for `set -eu`.
set +eu
cd "${M}"
source /mnt/ddev_config/module-developer/lib/init.sh
source /mnt/ddev_config/module-developer/lib/ci-versions.sh
source /mnt/ddev_config/module-developer/lib/variants.sh
ddev_module_developer_ci_versions_load "$(ddev_module_developer_find_ci_yml "${M}")"
ddev_module_developer_variants_project "${M}"
scripts="$(ddev_module_developer_ci_versions_scripts_cache_dir)"
[ -s "${scripts}/expand_composer_json.php" ] && DDEV_MODULE_DEVELOPER_SCRIPTS_DIR="${scripts}"
jq -n --arg status "${status}" --arg variant "${variant}" --argjson inputs "$(_mdv_inputs "${M}" "${variant}")" \
  --argjson now "$(date +%s)" \
  '{format: 1, status: $status, variant: $variant, module: "clean_module", project_type: "module",
    inputs: $inputs, input_hash: "x", started_at: $now, built_at: $now, installed_core: "11.9.1",
    error: (if $status == "failed" then "composer install failed" else null end)}' \
  > "${B}/.module-developer/stamp.json"
SCRIPT
  chmod +x "${TESTDIR}/.md-shims/fake-build.sh"
  ddev mutagen sync >/dev/null 2>&1 || true
}

fake_build_cleanup() {
  cd "${TESTDIR}"
  rm -rf .md-upstream .md-shims
  ddev exec "find ${FAKE_DATA} -mindepth 1 -maxdepth 1 -exec rm -rf {} +" >/dev/null 2>&1 || true
}

fake_build() {
  ddev exec "BASH_ENV= PATH=${FAKE_SHIMS}:\$PATH MODULE_DEVELOPER_TEMPLATES_BASE_URL=${FAKE_BASE_URL} MODULE_DEVELOPER_CMS_RELEASES_URL=${FAKE_RELEASES_URL} bash ${FAKE_SHIMS}/fake-build.sh $*"
}

in_container_run() {
  local dir="$1" env="$2" cmd="$3"
  shift 3
  ddev exec "cd /var/www/html/${dir} && BASH_ENV= PATH=${FAKE_SHIMS}:\$PATH MODULE_DEVELOPER_TEMPLATES_BASE_URL=${FAKE_BASE_URL} MODULE_DEVELOPER_CMS_RELEASES_URL=${FAKE_RELEASES_URL} ${env} bash /var/www/html/.ddev/commands/web/${cmd} $*"
}

# write_tty_run <dir> writes <dir>/tty-run.sh, which runs a command on a
# pseudo-terminal (util-linux `script`) in the container, typing <answers>:
#   tty-run.sh <answers> <command> [<args>…]
write_tty_run() {
  mkdir -p "$1"
  cat > "$1/tty-run.sh" <<'SCRIPT'
#!/usr/bin/env bash
# tty-run.sh <answers> <command> [<args>…]: <answers> as printf %b, e.g. 'u\ny\n'.
# `script` exits only once its input ends, and ending the input before the
# command reads it would answer EOF; so the input stays open until the
# command, when it ends, removes the marker file. `script -e` then returns 0
# whatever the command's exit code was, so the code goes through a file.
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
  chmod +x "$1/tty-run.sh"
}
