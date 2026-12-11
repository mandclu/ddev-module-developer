<?php

/**
 * @file
 * Read the Drupal CMS stable releases to get the latest tag.
 *
 * The result is written to a temporary file get_dcms_tag_output.txt which is
 * used in the calling job to create the actual environment variable.
 *
 * Arguments:
 *   -v --verbose   Show verbose debug output. This can also be enabled by
 *                  setting environment variable SCRIPT_VERBOSE to 1
 *
 * phpcs:disable DrupalPractice.Constants.GlobalConstant.GlobalConstant
 * phpcs:disable Drupal.NamingConventions.ValidGlobal.GlobalUnderScore
 */

$options = getopt('v', ['verbose']);
$verbose = array_key_exists('v', $options) || array_key_exists('verbose', $options) || getenv('SCRIPT_VERBOSE') == '1';

const CMS_RELEASES_ENDPOINT = 'https://updates.drupal.org/release-history/cms/current';

/**
 * Gather Drupal CMS stable releases.
 */
function gather_cms_releases(&$stable_tags) {
  global $verbose;
  $verbose && print "Gathering releases from " . CMS_RELEASES_ENDPOINT . PHP_EOL;
  $divider = "\n" . str_repeat('=', 90);

  $xml = @simplexml_load_file(CMS_RELEASES_ENDPOINT);
  if (empty($xml)) {
    echo "{$divider}\n[ERROR] Could not read Drupal CMS releases\nCheck the endpoint " . CMS_RELEASES_ENDPOINT . " is reachable{$divider}\n";
    return 1;
  }

  $array = json_decode(json_encode($xml), TRUE);
  if (empty($array['releases']) || empty($array['supported_branches'])) {
    echo "{$divider}\n[ERROR] Could not parse versions\nCheck the endpoint " . CMS_RELEASES_ENDPOINT . " is returning correct data{$divider}\n";
    return 1;
  }

  $supported = str_replace(',', '|', $array['supported_branches']);
  $verbose && print "supported=$supported\n";
  foreach ($array['releases']['release'] as $release) {
    $tag = $release['tag'];
    // Discard dev, alpha, beta and rc tags. Also only keep supported tags.
    if (!str_contains($tag, '-') && !str_contains($tag, '.x') && preg_match('/^' . $supported . '*/', $tag)) {
      $stable_tags[] = $tag;
    }
  }
  usort($stable_tags, 'version_compare');
  print "Stable supported DCMS tags: " . implode(', ', $stable_tags) . PHP_EOL;
  return 0;
}

$cms_stable = getenv('CMS_STABLE');
$_drupal_cms_tag = getenv('_DRUPAL_CMS_TAG');
$verbose && print "CMS_STABLE=$cms_stable\n_DRUPAL_CMS_TAG=$_drupal_cms_tag\n";

// If a specific _DRUPAL_CMS_TAG has been requested then use it, otherwise fall
// back to the default CMS_STABLE.
$dcms_source = $_drupal_cms_tag ?: $cms_stable;
$verbose && print "initial dcms_source=$dcms_source\n";

// If the requested source starts with ~ then get the latest tag that matches
// the constraint. Otherwise leave $dcms_source unchanged.
if (strpos($dcms_source, '~') === 0) {
  $tag_to_match = substr($dcms_source, 1, strrpos($dcms_source, '.'));
  $verbose && print "tag_to_match=$tag_to_match\n";
  $cms_stable_tags = [];
  if (gather_cms_releases($cms_stable_tags) === 0) {
    $matching_tags = array_filter($cms_stable_tags, function ($value) use ($tag_to_match) {
      return strpos($value, "$tag_to_match") === 0;
    });
    // The sort is ascending so the latest release is last in the array.
    $matching_tags ? $dcms_source = array_pop($matching_tags) : NULL;
  }
}
$verbose && print "output dcms_source=$dcms_source\n";
file_put_contents('./get_dcms_tag_output.txt', $dcms_source . PHP_EOL);
