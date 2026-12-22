#!/usr/bin/env bats

# allow_failure precedence and --strict in `ddev checks`.
#
# Each test makes one tool fail with a project-local shim that exits 1, skips
# every other job, and asserts whether `checks` reports it as ⚠ or ✗ and what
# it exits with. Precedence, first match wins (as in Drupal GitLab Templates):
#   1. the per-tool variable ("1" / "0")
#   2. _ALL_VALIDATE_ALLOW_FAILURE ("1" / "0"; validate jobs only)
#   3. the job-level `allow_failure:` in the active .gitlab-ci.yml
#   4. the template default: ⚠ for phpcs, phpstan, eslint, stylelint and
#      cspell; ✗ for composer-lint and phpunit. --strict turns only this one ✗.

load helpers

MODULE="web/modules/custom/clean_module"

setup_file() {
  set -eu -o pipefail

  export PROJNAME="test-module-developer-allow-failure"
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
  rm -rf vendor web/core
  rm -f "${MODULE}/test.html.twig"
  rm -f .gitlab-ci.yml phpcs.xml phpunit.xml
}

setup() {
  _cleanup
}

teardown() {
  _cleanup
}

# Print a `variables:` block that skips every job except the one whose SKIP_*
# variable is given, followed by any extra variable lines given as arguments.
# Usage: _vars_except SKIP_PHPCS ['  _PHPCS_ALLOW_FAILURE: "1"' ...]
_vars_except() {
  local keep="${1}" v
  shift
  echo "variables:"
  for v in SKIP_COMPOSER_LINT SKIP_PHPCS SKIP_PHPSTAN SKIP_ESLINT SKIP_STYLELINT SKIP_CSPELL SKIP_PHPUNIT; do
    [ "${v}" = "${keep}" ] || echo "  ${v}: \"1\""
  done
  for v in "$@"; do
    echo "${v}"
  done
}

# phpcs fails: a project phpcs.xml makes the command exec the project binary
# directly, with no download.
_failing_phpcs() {
  make_shim vendor/bin/phpcs FAILING_PHPCS 1
  echo '<?xml version="1.0"?><ruleset name="Test"/>' > phpcs.xml
}

_failing_parallel_lint() {
  make_shim vendor/bin/parallel-lint FAILING_PARALLEL_LINT 1
}

# phpunit fails: checks needs the test bootstrap and behat/mink to run it, and
# a project phpunit.xml makes the command exec the project binary directly.
_failing_phpunit() {
  make_shim vendor/bin/phpunit FAILING_PHPUNIT 1
  mkdir -p web/core/tests vendor/behat/mink
  echo '<?php' > web/core/tests/bootstrap.php
  echo '<phpunit/>' > phpunit.xml
}

# Run the checks script in the container with extra environment variables
# (web_environment can't be changed per test without a restart).
# Usage: _checks_with_env "VAR=value ..." [checks args...]
_checks_with_env() {
  local env="${1}"
  shift
  ddev exec "cd /var/www/html && ${env} bash .ddev/commands/web/checks $*"
}

# ---------------------------------------------------------------------------
# Template defaults
# ---------------------------------------------------------------------------

@test "default: a phpcs failure is a warning, as in CI, and checks exits 0" {
  _failing_phpcs
  _vars_except SKIP_PHPCS > .gitlab-ci.yml

  run ddev checks "${MODULE}"
  assert_success
  assert_output --partial "FAILING_PHPCS"
  assert_output --partial "⚠  PHP CodeSniffer  (warning — allowed to fail by default, as in CI; --strict makes this ✗)"
  assert_output --partial "Result: passed with warnings"
}

@test "default: the same applies with no .gitlab-ci.yml at all" {
  _failing_phpcs
  # Without a file nothing is skipped; only phpcs is shimmed to fail, so assert
  # on its own summary line rather than the overall result.
  run ddev checks "${MODULE}"
  assert_output --partial "CI settings from: (no .gitlab-ci.yml found)"
  assert_output --partial "⚠  PHP CodeSniffer  (warning — allowed to fail by default"
}

@test "default: a Composer lint failure is a hard failure" {
  _failing_parallel_lint
  _vars_except SKIP_COMPOSER_LINT > .gitlab-ci.yml

  run ddev checks "${MODULE}"
  assert_failure
  assert_output --partial "  ✗  Composer lint"
  assert_output --partial "Result: FAILED"
}

@test "default: a phpunit failure is a hard failure" {
  _failing_phpunit
  _vars_except SKIP_PHPUNIT > .gitlab-ci.yml

  run ddev checks "${MODULE}"
  assert_failure
  assert_output --partial "FAILING_PHPUNIT"
  assert_output --partial "  ✗  PHPUnit"
}

# ---------------------------------------------------------------------------
# Per-tool variable
# ---------------------------------------------------------------------------

@test "per-tool: _PHPCS_ALLOW_FAILURE \"1\" is a warning" {
  _failing_phpcs
  _vars_except SKIP_PHPCS '  _PHPCS_ALLOW_FAILURE: "1"' > .gitlab-ci.yml

  run ddev checks "${MODULE}"
  assert_success
  assert_output --partial "⚠  PHP CodeSniffer  (warning — allow_failure is set: _PHPCS_ALLOW_FAILURE)"
}

@test "per-tool: _PHPCS_ALLOW_FAILURE \"0\" is a hard failure, overriding the template default" {
  _failing_phpcs
  _vars_except SKIP_PHPCS '  _PHPCS_ALLOW_FAILURE: "0"' > .gitlab-ci.yml

  run ddev checks "${MODULE}"
  assert_failure
  assert_output --partial "  ✗  PHP CodeSniffer"
  assert_output --partial "Result: FAILED"
}

@test "per-tool: _PHPCS_ALLOW_FAILURE \"0\" beats _ALL_VALIDATE_ALLOW_FAILURE \"1\" and a job-level key" {
  _failing_phpcs
  {
    _vars_except SKIP_PHPCS '  _PHPCS_ALLOW_FAILURE: "0"' '  _ALL_VALIDATE_ALLOW_FAILURE: "1"'
    printf 'phpcs:\n  allow_failure: true\n'
  } > .gitlab-ci.yml

  run ddev checks "${MODULE}"
  assert_failure
  assert_output --partial "  ✗  PHP CodeSniffer"
}

@test "per-tool: _COMPOSER_LINT_ALLOW_FAILURE \"1\" makes Composer lint a warning" {
  _failing_parallel_lint
  _vars_except SKIP_COMPOSER_LINT '  _COMPOSER_LINT_ALLOW_FAILURE: "1"' > .gitlab-ci.yml

  run ddev checks "${MODULE}"
  assert_success
  assert_output --partial "⚠  Composer lint  (warning — allow_failure is set: _COMPOSER_LINT_ALLOW_FAILURE)"
}

@test "per-tool: a value other than \"1\" or \"0\" is ignored, as upstream" {
  _failing_phpcs
  _vars_except SKIP_PHPCS '  _PHPCS_ALLOW_FAILURE: "yes"' > .gitlab-ci.yml

  run ddev checks "${MODULE}"
  assert_success
  assert_output --partial "⚠  PHP CodeSniffer  (warning — allowed to fail by default"
}

# ---------------------------------------------------------------------------
# Global variable
# ---------------------------------------------------------------------------

@test "global: _ALL_VALIDATE_ALLOW_FAILURE \"1\" makes Composer lint a warning" {
  _failing_parallel_lint
  _vars_except SKIP_COMPOSER_LINT '  _ALL_VALIDATE_ALLOW_FAILURE: "1"' > .gitlab-ci.yml

  run ddev checks "${MODULE}"
  assert_success
  assert_output --partial "⚠  Composer lint  (warning — allow_failure is set: _ALL_VALIDATE_ALLOW_FAILURE)"
}

@test "global: _ALL_VALIDATE_ALLOW_FAILURE \"0\" makes phpcs a hard failure" {
  _failing_phpcs
  _vars_except SKIP_PHPCS '  _ALL_VALIDATE_ALLOW_FAILURE: "0"' > .gitlab-ci.yml

  run ddev checks "${MODULE}"
  assert_failure
  assert_output --partial "  ✗  PHP CodeSniffer"
}

@test "global: per-tool \"1\" beats _ALL_VALIDATE_ALLOW_FAILURE \"0\"" {
  _failing_phpcs
  _vars_except SKIP_PHPCS '  _ALL_VALIDATE_ALLOW_FAILURE: "0"' '  _PHPCS_ALLOW_FAILURE: "1"' > .gitlab-ci.yml

  run ddev checks "${MODULE}"
  assert_success
  assert_output --partial "⚠  PHP CodeSniffer  (warning — allow_failure is set: _PHPCS_ALLOW_FAILURE)"
}

@test "global: _ALL_VALIDATE_ALLOW_FAILURE \"0\" beats a job-level allow_failure: true" {
  _failing_phpcs
  {
    _vars_except SKIP_PHPCS '  _ALL_VALIDATE_ALLOW_FAILURE: "0"'
    printf 'phpcs:\n  allow_failure: true\n'
  } > .gitlab-ci.yml

  run ddev checks "${MODULE}"
  assert_failure
  assert_output --partial "  ✗  PHP CodeSniffer"
}

@test "global: _ALL_VALIDATE_ALLOW_FAILURE \"1\" does not apply to phpunit, as in CI" {
  _failing_phpunit
  _vars_except SKIP_PHPUNIT '  _ALL_VALIDATE_ALLOW_FAILURE: "1"' > .gitlab-ci.yml

  run ddev checks "${MODULE}"
  assert_failure
  assert_output --partial "  ✗  PHPUnit"
}

# ---------------------------------------------------------------------------
# Job-level allow_failure:
# ---------------------------------------------------------------------------

@test "job-level: allow_failure: false on phpcs is a hard failure" {
  _failing_phpcs
  {
    _vars_except SKIP_PHPCS
    printf 'phpcs:\n  allow_failure: false\n'
  } > .gitlab-ci.yml

  run ddev checks "${MODULE}"
  assert_failure
  assert_output --partial "  ✗  PHP CodeSniffer"
}

@test "job-level: allow_failure: true on composer-lint makes Composer lint a warning" {
  _failing_parallel_lint
  {
    _vars_except SKIP_COMPOSER_LINT
    printf 'composer-lint:\n  allow_failure: true\n'
  } > .gitlab-ci.yml

  run ddev checks "${MODULE}"
  assert_success
  assert_output --partial "⚠  Composer lint  (warning — allow_failure: true on the 'composer-lint' job)"
}

@test "job-level: the per-tool variable beats it" {
  _failing_parallel_lint
  {
    _vars_except SKIP_COMPOSER_LINT '  _COMPOSER_LINT_ALLOW_FAILURE: "0"'
    printf 'composer-lint:\n  allow_failure: true\n'
  } > .gitlab-ci.yml

  run ddev checks "${MODULE}"
  assert_failure
  assert_output --partial "  ✗  Composer lint"
}

@test "job-level: the exit_codes map form falls through to the template default" {
  _failing_phpcs
  {
    _vars_except SKIP_PHPCS
    printf 'phpcs:\n  allow_failure:\n    exit_codes: [137]\n'
  } > .gitlab-ci.yml

  run ddev checks "${MODULE}"
  assert_success
  assert_output --partial "⚠  PHP CodeSniffer  (warning — allowed to fail by default"

  run ddev checks --strict "${MODULE}"
  assert_failure
  assert_output --partial "  ✗  PHP CodeSniffer  (--strict; CI allows this failure by default)"
}

@test "job-level: allow_failure: true on phpunit makes PHPUnit a warning" {
  _failing_phpunit
  {
    _vars_except SKIP_PHPUNIT
    printf 'phpunit:\n  allow_failure: true\n'
  } > .gitlab-ci.yml

  run ddev checks "${MODULE}"
  assert_success
  assert_output --partial "⚠  PHPUnit  (warning — allow_failure: true on the 'phpunit' job)"
  refute_output --partial "Deprecated: _PHPUNIT_ALLOW_FAILURE"
}

@test "job-level: a variant job's key doesn't apply to plain phpunit" {
  _failing_phpunit
  {
    _vars_except SKIP_PHPUNIT
    printf "'phpunit (previous minor)':\n  allow_failure: true\n"
  } > .gitlab-ci.yml

  run ddev checks "${MODULE}"
  assert_failure
  assert_output --partial "  ✗  PHPUnit"
}

# ---------------------------------------------------------------------------
# Job variables: SKIP_* and _*_ALLOW_FAILURE as the job's rules see them
# ---------------------------------------------------------------------------

@test "job variables: SKIP_PHPCS under phpcs: skips it; a job's value beats the top level" {
  _failing_phpcs
  {
    _vars_except SKIP_PHPCS
    printf 'phpcs:\n  variables:\n    SKIP_PHPCS: "1"\n'
  } > .gitlab-ci.yml
  run ddev checks "${MODULE}"
  assert_success
  assert_output --partial "  -  PHP CodeSniffer  (skipped — SKIP_PHPCS)"
  refute_output --partial "FAILING_PHPCS"

  # Skipped at the top level, run by the job's own "0".
  {
    _vars_except ""
    printf 'phpcs:\n  variables:\n    SKIP_PHPCS: "0"\n'
  } > .gitlab-ci.yml
  run ddev checks "${MODULE}"
  assert_output --partial "FAILING_PHPCS"
  assert_output --partial "⚠  PHP CodeSniffer"
}

@test "job variables: _PHPCS_ALLOW_FAILURE under phpcs: and a \$VAR reference both apply" {
  _failing_phpcs
  {
    _vars_except SKIP_PHPCS
    printf 'phpcs:\n  variables:\n    _PHPCS_ALLOW_FAILURE: "0"\n'
  } > .gitlab-ci.yml
  run ddev checks "${MODULE}"
  assert_failure
  assert_output --partial "  ✗  PHP CodeSniffer"

  _vars_except SKIP_PHPCS '  STRICT_LINT: "0"' '  _PHPCS_ALLOW_FAILURE: $STRICT_LINT' > .gitlab-ci.yml
  run ddev checks "${MODULE}"
  assert_failure
  assert_output --partial "  ✗  PHP CodeSniffer"

  # _ALL_VALIDATE_ALLOW_FAILURE under the job counts too.
  {
    _vars_except SKIP_PHPCS
    printf 'phpcs:\n  variables:\n    _ALL_VALIDATE_ALLOW_FAILURE: "0"\n'
  } > .gitlab-ci.yml
  run ddev checks "${MODULE}"
  assert_failure
  assert_output --partial "  ✗  PHP CodeSniffer"
}

@test "job variables: a variant job's SKIP_PHPUNIT doesn't skip the plain phpunit" {
  _failing_phpunit
  {
    _vars_except SKIP_PHPUNIT
    printf "'phpunit (next minor)':\n  variables:\n    SKIP_PHPUNIT: \"1\"\n"
  } > .gitlab-ci.yml
  run ddev checks "${MODULE}"
  assert_failure
  assert_output --partial "  ✗  PHPUnit"
}

# ---------------------------------------------------------------------------
# --strict
# ---------------------------------------------------------------------------

@test "strict: --strict turns the template default into a hard failure" {
  _failing_phpcs
  _vars_except SKIP_PHPCS > .gitlab-ci.yml

  run ddev checks --strict "${MODULE}"
  assert_failure
  assert_output --partial "Strict mode:"
  assert_output --partial "  ✗  PHP CodeSniffer  (--strict; CI allows this failure by default)"
  assert_output --partial "Result: FAILED"
}

@test "strict: --strict after the path works too" {
  _failing_phpcs
  _vars_except SKIP_PHPCS > .gitlab-ci.yml

  run ddev checks "${MODULE}" --strict
  assert_failure
  assert_output --partial "  ✗  PHP CodeSniffer  (--strict"
}

@test "strict: an explicit per-tool \"1\" is still a warning" {
  _failing_phpcs
  _vars_except SKIP_PHPCS '  _PHPCS_ALLOW_FAILURE: "1"' > .gitlab-ci.yml

  run ddev checks --strict "${MODULE}"
  assert_success
  assert_output --partial "⚠  PHP CodeSniffer  (warning — allow_failure is set: _PHPCS_ALLOW_FAILURE)"
}

@test "strict: an explicit _ALL_VALIDATE_ALLOW_FAILURE \"1\" is still a warning" {
  _failing_phpcs
  _vars_except SKIP_PHPCS '  _ALL_VALIDATE_ALLOW_FAILURE: "1"' > .gitlab-ci.yml

  run ddev checks --strict "${MODULE}"
  assert_success
  assert_output --partial "⚠  PHP CodeSniffer  (warning — allow_failure is set: _ALL_VALIDATE_ALLOW_FAILURE)"
}

@test "strict: an explicit job-level allow_failure: true is still a warning" {
  _failing_phpcs
  {
    _vars_except SKIP_PHPCS
    printf 'phpcs:\n  allow_failure: true\n'
  } > .gitlab-ci.yml

  run ddev checks --strict "${MODULE}"
  assert_success
  assert_output --partial "⚠  PHP CodeSniffer  (warning — allow_failure: true on the 'phpcs' job)"
}

@test "strict: MODULE_DEVELOPER_STRICT=1 turns the template default into a hard failure" {
  _failing_phpcs
  _vars_except SKIP_PHPCS > .gitlab-ci.yml

  run _checks_with_env "MODULE_DEVELOPER_STRICT=1" "${MODULE}"
  assert_failure
  assert_output --partial "  ✗  PHP CodeSniffer  (--strict"
}

@test "strict: --no-strict beats MODULE_DEVELOPER_STRICT=1" {
  _failing_phpcs
  _vars_except SKIP_PHPCS > .gitlab-ci.yml

  run _checks_with_env "MODULE_DEVELOPER_STRICT=1" --no-strict "${MODULE}"
  assert_success
  refute_output --partial "Strict mode:"
  assert_output --partial "⚠  PHP CodeSniffer  (warning — allowed to fail by default"
}

@test "strict: --strict beats MODULE_DEVELOPER_STRICT=0" {
  _failing_phpcs
  _vars_except SKIP_PHPCS > .gitlab-ci.yml

  run _checks_with_env "MODULE_DEVELOPER_STRICT=0" --strict "${MODULE}"
  assert_failure
  assert_output --partial "  ✗  PHP CodeSniffer  (--strict"
}

@test "flags: an unknown flag is still ignored" {
  _failing_phpcs
  _vars_except SKIP_PHPCS > .gitlab-ci.yml

  run ddev checks --no-such-flag "${MODULE}"
  assert_success
  assert_output --partial "Running Drupal GitLab CI checks on: ${MODULE}"
  assert_output --partial "⚠  PHP CodeSniffer"
}

# ---------------------------------------------------------------------------
# Deprecated _PHPUNIT_ALLOW_FAILURE
# ---------------------------------------------------------------------------

@test "deprecated: _PHPUNIT_ALLOW_FAILURE \"1\" still makes PHPUnit a warning, with a notice" {
  _failing_phpunit
  _vars_except SKIP_PHPUNIT '  _PHPUNIT_ALLOW_FAILURE: "1"' > .gitlab-ci.yml

  run ddev checks "${MODULE}"
  assert_success
  assert_output --partial "Deprecated: _PHPUNIT_ALLOW_FAILURE is not a Drupal GitLab CI variable. Set 'allow_failure: true' on the 'phpunit:' job in .gitlab-ci.yml instead."
  assert_output --partial "⚠  PHPUnit  (warning — allow_failure is set: _PHPUNIT_ALLOW_FAILURE)"
}

@test "deprecated: _PHPUNIT_ALLOW_FAILURE \"0\" beats a job-level allow_failure: true, with a notice" {
  _failing_phpunit
  {
    _vars_except SKIP_PHPUNIT '  _PHPUNIT_ALLOW_FAILURE: "0"'
    printf 'phpunit:\n  allow_failure: true\n'
  } > .gitlab-ci.yml

  run ddev checks "${MODULE}"
  assert_failure
  assert_output --partial "Deprecated: _PHPUNIT_ALLOW_FAILURE"
  assert_output --partial "  ✗  PHPUnit"
}

@test "checks: Twig follows CI file detection, allow_failure, strict mode and skip" {
  _vars_except SKIP_TWIG_CS_FIXER > .gitlab-ci.yml
  run ddev checks "${MODULE}"
  assert_success
  refute_output --partial "Twig CS Fixer"

  touch "${MODULE}/test.html.twig"
  run ddev checks "${MODULE}"
  assert_success
  assert_output --partial "Drupal core 11.5+"
  assert_output --partial "⚠  Twig CS Fixer"

  mkdir -p web/core
  touch web/core/.twig-cs-fixer.php
  make_shim vendor/bin/twig-cs-fixer FAILING_TWIG 1
  run ddev checks --strict "${MODULE}"
  assert_failure 1
  assert_output --partial "FAILING_TWIG"
  assert_output --partial "✗  Twig CS Fixer"

  echo '  _TWIG_CS_FIXER_ALLOW_FAILURE: "1"' >> .gitlab-ci.yml
  run ddev checks --strict "${MODULE}"
  assert_success
  assert_output --partial "⚠  Twig CS Fixer"

  echo '  SKIP_TWIG_CS_FIXER: "1"' >> .gitlab-ci.yml
  run ddev checks "${MODULE}"
  assert_success
  assert_output --partial "skipped — SKIP_TWIG_CS_FIXER"
  refute_output --partial "FAILING_TWIG"
}
