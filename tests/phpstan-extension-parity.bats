#!/usr/bin/env bats

# PHPStan extension parity: in the no-config path, `ddev phpstan` must switch off
# phpstan-strict-rules and shipmonk/dead-code-detector when extension-installer
# registers them (drupal.org CI doesn't have them), and must leave everything
# alone otherwise, because PHPStan rejects parameters no extension declares.
#
# A shim vendor/bin/phpstan prints the generated temp config and every temp
# neon it includes, so the tests check exactly what PHPStan would be given.
# GeneratedConfig.php and the packages' rules.neon are minimal fakes that keep
# the real files' structure.

load helpers

setup_file() {
  set -eu -o pipefail

  export PROJNAME="test-module-developer-phpstan-ext"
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

setup() {
  cd "${TESTDIR}"
  rm -rf vendor
  rm -f phpstan.neon phpstan.neon.dist phpstan.dist.neon
  copy_fixture clean_module

  # Shim: print the --configuration file, then each temp neon it includes.
  mkdir -p vendor/bin
  cat > vendor/bin/phpstan <<'SHIM'
#!/usr/bin/env bash
for arg in "$@"; do
  case "${arg}" in
    --configuration=*) config="${arg#--configuration=}" ;;
  esac
done
if [ -z "${config:-}" ]; then
  echo "NO TEMP CONFIG"
  exit 0
fi
echo "== ${config}"
cat "${config}"
for inc in $(grep -o '/tmp/phpstan-[A-Za-z0-9]*\.neon' "${config}" | grep -vxF "${config}"); do
  echo "== ${inc}"
  cat "${inc}"
done
exit 0
SHIM
  chmod +x vendor/bin/phpstan
}

teardown() {
  cd "${TESTDIR}"
  rm -rf vendor
  remove_fixture clean_module
}

# Write a fake GeneratedConfig.php registering the given packages.
register_extensions() {
  mkdir -p vendor/phpstan/extension-installer/src
  {
    echo '<?php'
    echo 'namespace PHPStan\ExtensionInstaller;'
    echo 'final class GeneratedConfig {'
    echo '  public const EXTENSIONS = array ('
    for pkg in "$@"; do
      echo "    '${pkg}' => array ('install_path' => '/var/www/html/vendor/${pkg}', 'includes' => array (0 => 'rules.neon')),"
    done
    echo '  );'
    echo '}'
  } > vendor/phpstan/extension-installer/src/GeneratedConfig.php
}

install_strict_rules() {
  mkdir -p vendor/phpstan/phpstan-strict-rules
  printf '%s\n' \
    'parameters:' \
    '	strictRulesInstalled: true' \
    '	polluteScopeWithBlock: false' \
    '	checkFunctionNameCase: true' \
    '	strictRules:' \
    '		allRules: true' \
    '		booleansInLoopConditions: [%strictRules.allRules%, %featureToggles.bleedingEdge%]' \
    '		dynamicCallOnStaticMethod: %strictRules.allRules%' \
    '' \
    'parametersSchema:' \
    '	strictRules: structure([' \
    '		allRules: anyOf(bool(), arrayOf(bool())),' \
    '	])' \
    > vendor/phpstan/phpstan-strict-rules/rules.neon
}

# Usage: install_shipmonk modern|legacy
install_shipmonk() {
  mkdir -p vendor/shipmonk/dead-code-detector
  if [ "$1" = modern ]; then
    cat > vendor/shipmonk/dead-code-detector/rules.neon <<'NEON'
services:
    -
        class: ShipMonk\PHPStan\DeadCode\Rule\DeadCodeRule

parameters:
    shipmonkDeadCode:
        trackMixedAccess: null
        detect:
            deadMethods: true
            deadEnumCases: true
            deadProperties:
                neverRead: true
                neverWritten: true
        usageProviders:
            vendor:
                enabled: true

parametersSchema:
    shipmonkDeadCode: structure([
        detect: structure([
            deadMethods: bool()
        ])
    ])
NEON
  else
    cat > vendor/shipmonk/dead-code-detector/rules.neon <<'NEON'
parameters:
    shipmonkDeadCode:
        trackMixedAccess: null
        usageProviders:
            vendor:
                enabled: true
NEON
  fi
}

@test "phpstan: nothing is neutralised without extension-installer" {
  install_strict_rules
  install_shipmonk modern

  run ddev phpstan web/modules/custom/clean_module
  assert_success
  refute_output --partial "strictRules"
  refute_output --partial "shipmonkDeadCode"
}

@test "phpstan: installed but unregistered packages are left alone" {
  register_extensions mglaman/phpstan-drupal
  install_strict_rules
  install_shipmonk modern

  run ddev phpstan web/modules/custom/clean_module
  assert_success
  refute_output --partial "strictRules"
  refute_output --partial "shipmonkDeadCode"
}

@test "phpstan: registered strict-rules is switched off, core params reset" {
  register_extensions phpstan/phpstan-strict-rules
  install_strict_rules

  run ddev phpstan web/modules/custom/clean_module
  assert_success
  assert_output --partial "allRules: false"
  assert_output --partial "booleansInLoopConditions: false"
  assert_output --partial "dynamicCallOnStaticMethod: false"
  assert_output --partial "checkFunctionNameCase: false"
  assert_output --partial "polluteScopeWithBlock: true"
  # strictRulesInstalled is not a core param and must not be touched.
  refute_output --partial "strictRulesInstalled"
  refute_output --partial "shipmonkDeadCode"
}

@test "phpstan: registered shipmonk is switched off using the installed detect shape" {
  register_extensions shipmonk/dead-code-detector
  install_shipmonk modern

  run ddev phpstan web/modules/custom/clean_module
  assert_success
  assert_output --partial "deadMethods: false"
  assert_output --partial "deadEnumCases: false"
  assert_output --partial "neverRead: false"
  assert_output --partial "neverWritten: false"
  # Only the detect block is copied.
  refute_output --partial "usageProviders"
  refute_output --partial "strictRules"
}

@test "phpstan: shipmonk without a detect block falls back to ignoreErrors" {
  register_extensions shipmonk/dead-code-detector
  install_shipmonk legacy

  run ddev phpstan web/modules/custom/clean_module
  assert_success
  assert_output --partial "identifier: shipmonk.deadMethod"
  assert_output --partial "identifier: shipmonk.deadConstant"
  refute_output --partial "detect:"
}

@test "phpstan: a package the module requires itself is not neutralised" {
  register_extensions phpstan/phpstan-strict-rules shipmonk/dead-code-detector
  install_strict_rules
  install_shipmonk modern
  cat > web/modules/custom/clean_module/composer.json <<'JSON'
{"name": "drupal/clean_module", "require-dev": {"shipmonk/dead-code-detector": "^1"}}
JSON

  run ddev phpstan web/modules/custom/clean_module
  assert_success
  assert_output --partial "allRules: false"
  refute_output --partial "shipmonkDeadCode"
}

@test "phpstan: a project phpstan.neon disables neutralisation" {
  register_extensions phpstan/phpstan-strict-rules
  install_strict_rules
  cat > phpstan.neon <<'NEON'
parameters:
  level: 0
NEON

  run ddev phpstan web/modules/custom/clean_module
  assert_success
  refute_output --partial "strictRules"
}

@test "phpstan: neutralising temp neons are removed afterwards" {
  register_extensions phpstan/phpstan-strict-rules shipmonk/dead-code-detector
  install_strict_rules
  install_shipmonk modern

  ddev phpstan web/modules/custom/clean_module
  run ddev exec "ls /tmp/phpstan-*.neon 2>/dev/null | wc -l | tr -d ' '"
  assert_output "0"
}
