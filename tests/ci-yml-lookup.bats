#!/usr/bin/env bats

# .gitlab-ci.yml lookup and reader tests.
#
# Commands read CI variables from the "active" .gitlab-ci.yml: the first one
# found walking up from the target path (or the current directory), stopping at
# ${DDEV_APPROOT}. Values are read with yq. See module-developer/lib/init.sh.
#
# Most tests go through real commands with shims: `ddev checks` with every job
# skipped (fast, and the SKIP_* lines show which file was read), and
# `ddev parallel-lint` with a project-local shim that echoes its arguments (so
# _PARALLEL_LINT_EXTRA shows which file and value were read). The walk-up stop
# and the job-level readers are tested by sourcing init.sh directly.

load helpers

MODULE="web/modules/custom/clean_module"

setup_file() {
  set -eu -o pipefail

  export PROJNAME="test-module-developer-ci-yml-lookup"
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
  rm -rf vendor
  rm -f .gitlab-ci.yml \
        "${MODULE}/.gitlab-ci.yml" \
        "${MODULE}/src/.gitlab-ci.yml"
}

setup() {
  _cleanup
}

teardown() {
  _cleanup
}

# Every checks job skipped, so `ddev checks` runs nothing but still reports
# which SKIP_* variables it read.
_skip_all_yaml() {
  cat <<'YAML'
variables:
  SKIP_COMPOSER_LINT: "1"
  SKIP_PHPCS: "1"
  SKIP_PHPSTAN: "1"
  SKIP_ESLINT: "1"
  SKIP_STYLELINT: "1"
  SKIP_CSPELL: "1"
  SKIP_PHPUNIT: "1"
YAML
}

# Run an init.sh function inside the web container from the project root.
_in_container() {
  ddev exec "cd /var/www/html && source /mnt/ddev_config/module-developer/lib/init.sh && $1"
}

# ---------------------------------------------------------------------------
# Which file is active
# ---------------------------------------------------------------------------

@test "lookup: the module's .gitlab-ci.yml beats the project root's (checks from the project root)" {
  _skip_all_yaml > "${MODULE}/.gitlab-ci.yml"
  # The root file skips nothing; if it were read, phpcs etc. would run.
  cat > .gitlab-ci.yml <<'YAML'
variables:
  _PHPCS_ALLOW_FAILURE: "1"
YAML

  run ddev checks "${MODULE}"
  assert_success
  assert_output --partial "CI settings from: ${MODULE}/.gitlab-ci.yml"
  assert_output --partial "PHP CodeSniffer  (skipped — SKIP_PHPCS)"
  assert_output --partial "CSpell  (skipped — SKIP_CSPELL)"
  refute_output --partial "── PHP CodeSniffer"
}

@test "lookup: the module's .gitlab-ci.yml beats the project root's (parallel-lint)" {
  make_shim "${TESTDIR}/vendor/bin/parallel-lint" LOCAL_PARALLEL_LINT
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
variables:
  _PARALLEL_LINT_EXTRA: "--module-extra"
YAML
  cat > .gitlab-ci.yml <<'YAML'
variables:
  _PARALLEL_LINT_EXTRA: "--root-extra"
YAML

  run ddev parallel-lint "${MODULE}"
  assert_success
  assert_output --partial "--module-extra"
  refute_output --partial "--root-extra"
}

@test "lookup: the module and root files are not merged" {
  make_shim "${TESTDIR}/vendor/bin/parallel-lint" LOCAL_PARALLEL_LINT
  # The module file exists but doesn't set _PARALLEL_LINT_EXTRA; the root's
  # value must not leak in.
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
variables:
  SKIP_PHPCS: "1"
YAML
  cat > .gitlab-ci.yml <<'YAML'
variables:
  _PARALLEL_LINT_EXTRA: "--root-extra"
YAML

  run ddev parallel-lint "${MODULE}"
  assert_success
  refute_output --partial "--root-extra"
}

@test "lookup: only the project root file exists (checks on a module)" {
  _skip_all_yaml > .gitlab-ci.yml

  run ddev checks "${MODULE}"
  assert_success
  assert_output --partial "CI settings from: .gitlab-ci.yml"
  assert_output --partial "PHP CodeSniffer  (skipped — SKIP_PHPCS)"
}

@test "lookup: only the project root file exists (parallel-lint run from the module directory)" {
  make_shim "${TESTDIR}/vendor/bin/parallel-lint" LOCAL_PARALLEL_LINT
  cat > .gitlab-ci.yml <<'YAML'
variables:
  _PARALLEL_LINT_EXTRA: "--root-extra"
YAML

  cd "${TESTDIR}/${MODULE}"
  run ddev parallel-lint
  assert_success
  assert_output --partial "--root-extra"
}

@test "lookup: no .gitlab-ci.yml anywhere" {
  run _in_container "ddev_module_developer_find_ci_yml ${MODULE}; echo END"
  assert_success
  assert_output "END"
}

@test "lookup: a subdirectory target walks up to the module's file" {
  make_shim "${TESTDIR}/vendor/bin/parallel-lint" LOCAL_PARALLEL_LINT
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
variables:
  _PARALLEL_LINT_EXTRA: "--module-extra"
YAML

  run ddev parallel-lint "${MODULE}/src"
  assert_success
  assert_output --partial "--module-extra"

  # Same when run with no argument from inside the subdirectory.
  cd "${TESTDIR}/${MODULE}/src"
  run ddev parallel-lint
  assert_success
  assert_output --partial "--module-extra"
}

@test "lookup: a single-file target walks up to the module's file" {
  make_shim "${TESTDIR}/vendor/bin/parallel-lint" LOCAL_PARALLEL_LINT
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
variables:
  _PARALLEL_LINT_EXTRA: "--module-extra"
YAML

  run ddev parallel-lint "${MODULE}/clean_module.module"
  assert_success
  assert_output --partial "--module-extra"
}

@test "lookup: a glob target (as checks passes to stylelint) starts from its existing leading directory" {
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
variables:
  _STYLELINT_EXTRA: "--quiet"
YAML

  run _in_container "ddev_module_developer_find_ci_yml '${MODULE}/**/*.css'"
  assert_success
  assert_output "/var/www/html/${MODULE}/.gitlab-ci.yml"
}

@test "lookup: the walk stops at DDEV_APPROOT" {
  # A file above the (overridden) project root must not be found.
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
variables:
  SKIP_PHPCS: "1"
YAML

  run ddev exec "cd /var/www/html/${MODULE}/src && DDEV_APPROOT=/var/www/html/${MODULE}/src && source /mnt/ddev_config/module-developer/lib/init.sh && ddev_module_developer_find_ci_yml .; echo END"
  assert_success
  assert_output "END"

  # A file at DDEV_APPROOT itself is found.
  run ddev exec "cd /var/www/html/${MODULE}/src && DDEV_APPROOT=/var/www/html/${MODULE} && source /mnt/ddev_config/module-developer/lib/init.sh && ddev_module_developer_find_ci_yml ."
  assert_success
  assert_output "/var/www/html/${MODULE}/.gitlab-ci.yml"
}

@test "lookup: a start outside DDEV_APPROOT finds nothing" {
  _skip_all_yaml > .gitlab-ci.yml

  run _in_container "ddev_module_developer_find_ci_yml /tmp; echo END"
  assert_success
  assert_output "END"
}

# ---------------------------------------------------------------------------
# Reading values
# ---------------------------------------------------------------------------

@test "reader: the NAME: {value: ...} form" {
  make_shim "${TESTDIR}/vendor/bin/parallel-lint" LOCAL_PARALLEL_LINT
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
variables:
  _PARALLEL_LINT_EXTRA:
    value: "--value-form"
    description: "Extra parallel-lint flags."
YAML

  run ddev parallel-lint "${MODULE}"
  assert_success
  assert_output --partial "--value-form"
  refute_output --partial "description"
}

@test "reader: trailing comments are not part of the value" {
  make_shim "${TESTDIR}/vendor/bin/parallel-lint" LOCAL_PARALLEL_LINT
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
variables:
  _PARALLEL_LINT_EXTRA: "--quoted --two"   # a trailing comment
  SKIP_PHPCS: 1 # unquoted, with a comment
YAML

  run ddev parallel-lint "${MODULE}"
  assert_success
  assert_output --partial "--quoted --two ${MODULE}"
  refute_output --partial "trailing comment"

  run _in_container "ddev_module_developer_ci_var ${MODULE}/.gitlab-ci.yml SKIP_PHPCS"
  assert_success
  assert_output "1"
}

@test "reader: single-quoted values keep inner spaces" {
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
variables:
  _CSPELL_WORDS: 'foo, bar'
YAML

  run _in_container "echo \"[\$(ddev_module_developer_ci_var ${MODULE}/.gitlab-ci.yml _CSPELL_WORDS)]\""
  assert_success
  assert_output "[foo, bar]"
}

@test "reader: another job's variable doesn't win over a top-level one" {
  make_shim "${TESTDIR}/vendor/bin/parallel-lint" LOCAL_PARALLEL_LINT
  # The job comes first in the file, which is what fooled the old grep.
  # (composer-lint:'s own variables do win: parallel-lint's job is that one.)
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
phpcs:
  variables:
    _PARALLEL_LINT_EXTRA: "--job-scoped"
variables:
  _PARALLEL_LINT_EXTRA: "--top-level"
YAML

  run ddev parallel-lint "${MODULE}"
  assert_success
  assert_output --partial "--top-level"
  refute_output --partial "--job-scoped"
}

@test "reader: a job-scoped variable alone is not read as a top-level one" {
  _skip_all_yaml > .gitlab-ci.yml
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
phpcs:
  variables:
    SKIP_PHPCS: "1"
YAML

  run _in_container "echo \"[\$(ddev_module_developer_ci_var ${MODULE}/.gitlab-ci.yml SKIP_PHPCS)]\""
  assert_success
  assert_output "[]"
}

@test "reader: job-level variables and allow_failure" {
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
variables:
  SKIP_PHPCS: "0"
phpcs:
  allow_failure: true
  variables:
    SKIP_PHPCS:
      value: "1"
"phpunit (previous minor)":
  allow_failure: false
phpstan:
  allow_failure:
    exit_codes: [137]
YAML
  local f="${MODULE}/.gitlab-ci.yml"

  run _in_container "ddev_module_developer_ci_job_var ${f} phpcs SKIP_PHPCS"
  assert_output "1"
  run _in_container "ddev_module_developer_ci_job_allow_failure ${f} phpcs"
  assert_output "true"
  run _in_container "ddev_module_developer_ci_job_allow_failure ${f} 'phpunit (previous minor)'"
  assert_output "false"
  # Absent job, and the exit_codes map form, print nothing.
  run _in_container "echo \"[\$(ddev_module_developer_ci_job_allow_failure ${f} eslint)]\""
  assert_output "[]"
  run _in_container "echo \"[\$(ddev_module_developer_ci_job_allow_failure ${f} phpstan)]\""
  assert_output "[]"
}

@test "reader: a file with GitLab !reference tags and include: parses" {
  cat > "${MODULE}/.gitlab-ci.yml" <<'YAML'
include:
  - project: $_GITLAB_TEMPLATES_REPO
    ref: $_GITLAB_TEMPLATES_REF
    file:
      - "/includes/include.drupalci.main.yml"
      - "/includes/include.drupalci.variables.yml"
      - "/includes/include.drupalci.workflows.yml"
variables:
  SKIP_COMPOSER_LINT: "1"
  SKIP_PHPCS: "1"
  SKIP_PHPSTAN: "1"
  SKIP_ESLINT: "1"
  SKIP_STYLELINT: "1"
  SKIP_CSPELL: "1"
  SKIP_PHPUNIT: "1"
phpunit:
  before_script:
    - !reference [.setup-webserver, before_script]
  rules:
    - !reference [.opt-in-current-rule]
    - when: on_success
YAML

  run ddev checks "${MODULE}"
  assert_success
  refute_output --partial "could not be parsed"
  assert_output --partial "CI settings from: ${MODULE}/.gitlab-ci.yml"
  assert_output --partial "PHPUnit  (skipped — SKIP_PHPUNIT)"
}

@test "reader: an unparseable file is reported and ignored" {
  make_shim "${TESTDIR}/vendor/bin/parallel-lint" LOCAL_PARALLEL_LINT
  printf 'variables:\n  _PARALLEL_LINT_EXTRA: [unclosed\n' > "${MODULE}/.gitlab-ci.yml"
  cat > .gitlab-ci.yml <<'YAML'
variables:
  _PARALLEL_LINT_EXTRA: "--root-extra"
YAML

  run ddev parallel-lint "${MODULE}"
  assert_success
  assert_output --partial "could not be parsed as YAML"
  # The walk stops at the broken file; it does not fall back to the root's.
  refute_output --partial "--root-extra"
}
