#!/usr/bin/env php
<?php

/**
 * @file
 * Populate a composer.json with the right dependencies.
 *
 * This script is used in modern Drupal, it is not used in Drupal 7 testing.
 *
 * The default input file is composer.json but this can be overridden using the
 * --input option.
 *
 * The output file defaults to the same as the input file, but can be overridden
 * using a custom environment variable named 'COMPOSER'.
 *
 * Options:
 *   --input {string}   Name of the file to read (optional).
 *   --suffix {string}  Suffix to append to the output filename. Useful for
 *                      avoiding overwriting the input during development.
 *   -v --verbose       Show verbose output.
 *
 * Positional arguments:
 *   Project name       Optional. If none then defaults to the environment
 *                      variable PROJECT_NAME and if that is empty will fall
 *                      back to CI_PROJECT_NAME.
 */

$options = getopt('v', ['input:', 'suffix:', 'verbose'], $rest_index);
$path = $options['input'] ?? 'composer.json';
$suffix = isset($options['suffix']) ? '.' . ltrim($options['suffix'], '.') : '';
$verbose = !empty(array_intersect(['v', 'verbose'], array_keys($options)));
!$verbose ?: print 'argv = ' . print_r($argv, TRUE) . "\noptions = " . print_r($options, TRUE) . "\nverbose = {$verbose}\nrest_index = {$rest_index}\n";
!$verbose ?: print "path = {$path}\nsuffix = {$suffix}\n";

set_error_handler("halt_on_warning");
$divider = "\n" . str_repeat('*', 60) . "\n";

// The optional project name should be entered after the options.
$project_name = array_slice($argv, $rest_index)[0] ?? getenv('PROJECT_NAME') ?: getenv('CI_PROJECT_NAME');
!$verbose ?: print "project_name = {$project_name}\n";
if (empty($project_name)) {
  throw new RuntimeException($divider . 'Unable to determine project name.' . $divider);
}
$ignore_project_core_version = (bool) getenv('IGNORE_PROJECT_DRUPAL_CORE_VERSION');
$minimum_stability_override = getenv('MINIMUM_STABILITY_OVERRIDE');

if (!file_exists($path)) {
  throw new RuntimeException($divider . "The input file {$path} does not exist." . $divider);
}
$json_project = json_decode(file_get_contents($path), TRUE);
!$verbose ?: print 'Initial $json_project = ' . print_r($json_project, TRUE) . PHP_EOL;
// Halt if the file failed to parse correctly into an array of values.
if (!is_array($json_project)) {
  throw new RuntimeException($divider . "The input file {$path} has malformed JSON data." . $divider);
}

if (!empty($minimum_stability_override)) {
  $json_project['minimum-stability'] = $minimum_stability_override;
}
$json_default = default_json($project_name);
!$verbose ?: print 'Initial $json_default = ' . print_r($json_default, TRUE) . PHP_EOL;

if (
  !empty($json_project['require-dev']['drupal/core']) ||
  !empty($json_project['require']['drupal/core']) ||
  !empty($json_project['require-dev']['drupal/core-recommended']) ||
  !empty($json_project['require']['drupal/core-recommended'])
) {
  // The module has set it and we want to ignore it.
  if ($ignore_project_core_version) {
    unset(
      $json_project['require-dev']['drupal/core'],
      $json_project['require']['drupal/core'],
      $json_project['require-dev']['drupal/core-recommended'],
      $json_project['require']['drupal/core-recommended']
    );
  }
  // The module has set it and we do not want to ignore it.
  else {
    // Unset core-recommended.
    unset($json_default['require-dev']['drupal/core-recommended']);

    // And set core-dev and core-composer-scaffold to the same value as core.
    $core_value = $json_project['require-dev']['drupal/core'] ?? $json_project['require']['drupal/core'] ?? $json_project['require-dev']['drupal/core-recommended'] ?? $json_project['require']['drupal/core-recommended'];
    print "Project composer.json specifies core {$core_value}\n";
    $json_project['require-dev']['drupal/core-composer-scaffold'] = $core_value;
    $json_project['require-dev']['drupal/core-dev'] = $core_value;
  }
}

// Conditionally add prophecy.
$core_version = str_replace(['^', '~'], ['', ''], getenv('DRUPAL_CORE'));
print "core_version=$core_version\n";
if (
  !isset($json_project['require-dev']['phpspec/prophecy-phpunit']) &&
  (version_compare($core_version, '9', '>=') && version_compare($core_version, '10', '<'))
) {
  $json_default['require-dev']['phpspec/prophecy-phpunit'] = '^2';
}

// Merge the default and the project composer.json arrays. At the deepest level,
// values from the later array(s) will overwrite the same keyed value in the
// earlier array(s), so the project array needs to be last in the sequence.
// However, when new keys are found they are pushed onto the end of the result,
// so we also repeat the project array at the start, to ensure that in the
// output file the projects own values remain in the same order as the input
// and are always placed ahead of the additional defaults. This does not affect
// the result, but makes comparison between input and output easier.
$json_rich = merge_deep($json_project, $json_default, $json_project);
!$verbose ?: print 'After merge, $json_rich = ' . print_r($json_rich, TRUE) . PHP_EOL;

// Add drupal.org packages repository if not already present.
// Detect repository style (list vs map) and add accordingly to preserve format.
$repos = $json_rich['repositories'] ?? [];
$has_drupal_repo = FALSE;
foreach ($repos as $repo) {
  if (is_array($repo) && ($repo['url'] ?? '') === 'https://packages.drupal.org/8') {
    $has_drupal_repo = TRUE;
    break;
  }
}
if (!$has_drupal_repo) {
  $keys = array_keys($repos);
  $is_list = ($repos === [] || $keys === range(0, count($repos) - 1));
  $drupal_repo = ['type' => 'composer', 'url' => 'https://packages.drupal.org/8'];
  if ($is_list) {
    $repos[] = $drupal_repo;
  }
  else {
    $repos['drupal'] = $drupal_repo;
  }
  $json_rich['repositories'] = $repos;
  !$verbose ?: print 'Updated repositories = ' . print_r($repos, TRUE) . PHP_EOL;
}

// Add allowed modules for the lenient plugin if defined. Use the old deprecated
// variable if there nothing in the new variable, to maintain BC.
$lenient_allow_list = getenv('_LENIENT_ALLOW_LIST') ?? getenv('LENIENT_ALLOW_LIST');
if ($lenient_allow_list) {
  print "Using lenient allow list: $lenient_allow_list\n";
  if (!isset($json_rich['extra']['drupal-lenient']['allowed-list'])) {
    $json_rich['extra']['drupal-lenient']['allowed-list'] = [];
  }
  foreach (explode(',', $lenient_allow_list) as $module_name) {
    $json_rich['extra']['drupal-lenient']['allowed-list'][] = 'drupal/' . trim($module_name);
  }
}

// Add a composer patch file if defined. Use the old deprecated variable if
// there nothing in the new variable, to maintain BC.
$composer_patches_file = getenv('_COMPOSER_PATCHES_FILE') ?? getenv('COMPOSER_PATCHES_FILE');
if ($composer_patches_file) {
  print "Using composer patches file: $composer_patches_file\n";
  if (is_file($composer_patches_file) && file_exists($composer_patches_file)) {
    $json_rich['extra']['patches-file'] = $composer_patches_file;
  }
  elseif (is_file('./.gitlab-ci/' . $composer_patches_file) && file_exists('./.gitlab-ci/' . $composer_patches_file)) {
    $json_rich['extra']['patches-file'] = './.gitlab-ci/' . $composer_patches_file;
  }
  elseif (parse_url($composer_patches_file, PHP_URL_SCHEME)) {
    $json_rich['extra']['patches-file'] = $composer_patches_file;
  }
  else {
    print "Patch file is not valid!" . PHP_EOL;
    exit(1);
  }
}

// Remove empty top-level items.
$json_rich = array_filter($json_rich);
!$verbose ?: print 'Final $json_rich for output = ' . print_r($json_rich, TRUE) . PHP_EOL;

$output_file = (getenv('COMPOSER') ?: $path) . $suffix;
print "Writing output to {$output_file}" . PHP_EOL;
file_put_contents($output_file, json_encode($json_rich, JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES | JSON_HEX_APOS | JSON_HEX_AMP | JSON_HEX_QUOT));

/**
 * Helper function to treat warnings as errors.
 *
 * If the composer.json file is mal-formed this might only produce a warning,
 * but we want to exit with a code that can be detected in the calling job.
 */
function halt_on_warning($errno, $message, $file, $line) {
  // phpcs:ignore Drupal.NamingConventions.ValidGlobal.GlobalUnderScore
  global $verbose;
  !$verbose ?: print ">>> halt_on_warning:\nerrno = {$errno}\nmessage={$message}\nfile={$file}\nline={$line}\n";
  if ($errno === E_WARNING) {
    print "message={$message}\nfile={$file}\nline={$line}\nexit(2)\n";
    exit(2);
  }
  // Return FALSE to execute the regular error handler.
  !$verbose ?: print "return FALSE\n";
  return FALSE;
}

/**
 * Get default composer.json contents.
 */
function default_json(string $project_name): array {
  $drupalConstraint = getenv('DRUPAL_CORE') ?: '^9';
  print "drupalConstraint=$drupalConstraint (from DRUPAL_CORE)\n";
  $webRoot = getenv('_WEB_ROOT') ?: 'web';
  return [
    'name' => 'drupal/' . $project_name,
    'type' => 'drupal-module',
    'description' => 'A description',
    'license' => 'GPL-2.0-or-later',
    'require' => [],
    'require-dev' => [
      'composer/installers' => '^1 || ^2',
      'drupal/core-composer-scaffold' => $drupalConstraint,
      'cweagans/composer-patches' => '~1.0',
      'drupal/core-recommended' => $drupalConstraint,
      'drupal/core-dev' => $drupalConstraint,
      'php-parallel-lint/php-parallel-lint' => '^1.2',
    ],
    'conflict' => [
      'phpunit/phpunit' => '>=11.5.29 <11.5.31',
    ],
    'minimum-stability' => 'dev',
    'prefer-stable' => TRUE,
    'config' => [
      'preferred-install' => [
        'drupal/core' => 'source',
      ],
      'process-timeout' => 36000,
      "allow-plugins" => [
        "dealerdirect/phpcodesniffer-composer-installer" => TRUE,
        "composer/installers" => TRUE,
        "cweagans/composer-patches" => TRUE,
        "drupal/core-composer-scaffold" => TRUE,
        "drupalspoons/composer-plugin" => TRUE,
        "phpstan/extension-installer" => TRUE,
        "symfony/runtime" => TRUE,
      ],
    ],
    'extra' => [
      'installer-paths' => [
        $webRoot . '/core' => [
          0 => 'type:drupal-core',
        ],
        $webRoot . '/libraries/{$name}' => [
          0 => 'type:drupal-library',
        ],
        $webRoot . '/modules/contrib/{$name}' => [
          0 => 'type:drupal-module',
        ],
        $webRoot . '/profiles/contrib/{$name}' => [
          0 => 'type:drupal-profile',
        ],
        $webRoot . '/themes/contrib/{$name}' => [
          0 => 'type:drupal-theme',
        ],
        'recipes/{$name}' => [
          0 => 'type:drupal-recipe',
        ],
        'drush/{$name}' => [
          0 => 'type:drupal-drush',
        ],
      ],
      'drupal-scaffold' => [
        'locations' => [
          'web-root' => $webRoot . '/',
        ],
      ],
      'drush' => [
        'services' => [
          'drush.services.yml' => '^9 || ^10 || ^11',
        ],
      ],
    ],
  ];
}

/**
 * Deeply merges arrays. Borrowed from Drupal core.
 */
function merge_deep(): array {
  // Use preserve_integer_keys = TRUE because the input list of arrays contains
  // the project's array twice.
  return merge_deep_array(func_get_args(), TRUE);
}

/**
 * Deeply merges arrays. Borrowed from drupal.org/project/core.
 *
 * @param array $arrays
 *   An array of array that will be merged.
 * @param bool $preserve_integer_keys
 *   Whether to preserve integer keys.
 */
function merge_deep_array(array $arrays, bool $preserve_integer_keys = FALSE): array {
  $result = [];
  foreach ($arrays as $array) {
    foreach ($array as $key => $value) {
      if (is_int($key) && !$preserve_integer_keys) {
        $result[] = $value;
      }
      elseif (isset($result[$key]) && is_array($result[$key]) && is_array($value)) {
        $result[$key] = merge_deep_array([$result[$key], $value], $preserve_integer_keys);
      }
      else {
        $result[$key] = $value;
      }
    }
  }
  return $result;
}
