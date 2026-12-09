<?php

/**
 * @file
 * Writes a copy of core's phpunit.xml.dist limited to given tests. #ddev-generated
 *
 * Usage: php phpunit-config.php <core phpunit.xml.dist> <output> [--exclude=<dir>…] <path>…
 *
 * Drupal GitLab CI's default phpunit job runs core's run-tests.sh, which runs
 * PHPUnit with core's phpunit.xml.dist as it is. The copy keeps everything in
 * it, including <source>, whose ignoreSuppressionOfDeprecations makes PHPUnit
 * report @trigger_error() deprecations. It only replaces the test suites with
 * one suite of the given directories and files, less the --exclude
 * directories (a module's FunctionalJavascript tests when there is no
 * WebDriver). Write <output> next to the original (in core/), so the relative
 * paths in it resolve as they do there.
 */

if ($argc < 4) {
  fwrite(STDERR, "Usage: php phpunit-config.php <core phpunit.xml.dist> <output> [--exclude=<dir>…] <path>…\n");
  exit(2);
}
[, $input, $output] = $argv;
$paths = $excludes = [];
foreach (array_slice($argv, 3) as $arg) {
  if (str_starts_with($arg, '--exclude=')) {
    $excludes[] = substr($arg, strlen('--exclude='));
  }
  else {
    $paths[] = $arg;
  }
}

$xml = new DOMDocument();
if (!@$xml->load($input)) {
  fwrite(STDERR, "Can't read {$input}.\n");
  exit(1);
}
$root = $xml->documentElement;

$root->removeAttribute('defaultTestSuite');
$suites = $root->getElementsByTagName('testsuites');
while ($suites->length) {
  $element = $suites->item(0);
  $element->parentNode->removeChild($element);
}
$suites = $xml->createElement('testsuites');
$suite = $xml->createElement('testsuite');
$suite->setAttribute('name', 'module-developer');
foreach ($paths as $path) {
  $entry = $xml->createElement(is_dir($path) ? 'directory' : 'file');
  $entry->appendChild($xml->createTextNode($path));
  $suite->appendChild($entry);
}
foreach ($excludes as $path) {
  $entry = $xml->createElement('exclude');
  $entry->appendChild($xml->createTextNode($path));
  $suite->appendChild($entry);
}
$suites->appendChild($suite);
$root->appendChild($suites);

if ($xml->save($output) === FALSE) {
  fwrite(STDERR, "Can't write {$output}.\n");
  exit(1);
}
