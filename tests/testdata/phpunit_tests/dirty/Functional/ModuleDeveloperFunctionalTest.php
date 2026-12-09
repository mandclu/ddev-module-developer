<?php

declare(strict_types=1);

namespace Drupal\Tests\clean_module\Functional;

use Drupal\Tests\BrowserTestBase;
use PHPUnit\Framework\Attributes\Group;

/**
 * A Functional test: runs against a build, on PHP's built-in server.
 */
#[Group('clean_module')]
class ModuleDeveloperFunctionalTest extends BrowserTestBase {

  /**
   * {@inheritdoc}
   */
  protected $defaultTheme = 'stark';

  /**
   * Tests the front page, expecting the wrong status code.
   */
  public function testFrontPage(): void {
    $this->drupalGet('<front>');
    $this->assertSession()->statusCodeEquals(404);
  }

}
