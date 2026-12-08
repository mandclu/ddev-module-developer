#!/usr/bin/env php
<?php

/**
 * @file
 * Symlink this project's files into Drupal's project-type parent directory.
 *
 * Arguments:
 *   -v --verbose         Show verbose debug output.
 *   -c --copy            Copy the project files instead of making symlinks.
 *
 * This script is also used for Drupal 7, which can go as low as PHP5.6, so do
 * not use new PHP features and make sure that any change here is tested
 * against PHP5.6. Therefore specific phpcs rules are disabled for this file.
 */

// phpcs:disable SlevomatCodingStandard.ControlStructures.RequireNullCoalesceOperator
// phpcs:disable Drupal.Arrays.Array.CommaLastItem

use Symfony\Component\Filesystem\Filesystem;

require __DIR__ . '/vendor/autoload.php';

// Get the options.
$options = getopt('vc', ['verbose', 'copy']);
if (!is_array($options)) {
  throw new RuntimeException('Cannot read options via "getopt".');
}
$quiet = !array_key_exists('v', $options) && !array_key_exists('verbose', $options);
$quiet ?: print "quiet=$quiet\noptions=" . print_r($options, TRUE) . "\n";

// Get the positional arguments.
$pos_args = array_slice($argv, count($options) + 1);
$quiet ?: print "pos_args=" . print_r($pos_args, TRUE) . "\n";
if (isset($pos_args[0])) {
  throw new RuntimeException('Positional parameters are no longer used. Ignoring ' . implode(' ', $pos_args));
}

// Directory where the root project is being created.
$projectBuildRoot = getcwd();
$webRoot = getenv('_WEB_ROOT') ?: 'web';

// Directory where the contrib project symlinks are to be created.
if (empty($projectPath = getenv('DRUPAL_PROJECT_FOLDER'))) {
  throw new RuntimeException('Unable to determine project folder. Set environment variable DRUPAL_PROJECT_FOLDER.');
}
$quiet ?: print "projectBuildRoot=$projectBuildRoot\nprojectPath=$projectPath\n";

// Prepare directory for the project being tested.
$fs = new Filesystem();
if ($fs->exists($projectPath)) {
  $fs->remove($projectPath);
}
$fs->mkdir($projectPath);

// Retrieve the saved list of original files and folders that need symlinks, to
// avoid linking to new files and folders that do not belong to the project.
// Do not need links to the .git and .idea folders and build.env file.
$projectFiles = array_diff(
  explode("\n", getenv('PROJECT_FILES')),
  ['.git', '.idea', 'build.env', 'get-file-via-curl.sh']
);
$quiet ?: print "projectFiles=" . print_r($projectFiles, TRUE) . "\n";

// For backwards-compatibility if the variable is undefined or blank then get
// the current list and remove known unwanted folders and files.
if (empty(array_diff($projectFiles, ['']))) {
  $projectFiles = array_diff(scandir($projectBuildRoot), [
    '.',
    '..',
    '.git',
    '.idea',
    'build.env',
    'drush',
    'recipes',
    'vendor',
    $webRoot,
    'symlink_project.php',
    'expand_composer_json.php',
    'composer.json.backup'
  ]);
  $divider = str_repeat('*', 120) . "\n";
  print "{$divider}WARNING: The list of project files and folders has been derived here, because the environment variable PROJECT_FILES "
    . "is empty.\n" . print_r($projectFiles, TRUE) . "\nThis may not be accurate and to avoid this warning, at the start of your "
    . "customized composer script execute the following command:\n\nexport PROJECT_FILES=$(ls -A)\n\n"
    . "See change record https://www.drupal.org/node/3500320 for more details\n{$divider}\n";
}

$copy = !empty(array_intersect(['c', 'copy'], array_keys($options)));
$copy
  ? print "Copying the following files and folders from $projectBuildRoot/ to $projectPath/\n"
  : print "Creating symlinks in $projectPath/ pointing back to $projectBuildRoot/ for the following files and folders:\n";

foreach (scandir($projectBuildRoot) as $item) {
  if (in_array($item, $projectFiles)) {
    print $item . PHP_EOL;
    $source = sprintf('%s/%s', $projectBuildRoot, $item);
    $target = sprintf('%s/%s', $projectPath, $item);
    if ($copy) {
      \is_file($source)
        ? $fs->copy($source, $target)
        : $fs->mirror($source, $target);
    }
    else {
      $fs->symlink($source, $target);
    }
  }
}
