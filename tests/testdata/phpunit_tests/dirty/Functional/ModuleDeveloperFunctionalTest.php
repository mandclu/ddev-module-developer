<?php

declare(strict_types=1);

namespace Drupal\Tests\clean_module\Functional;

use Drupal\Tests\BrowserTestBase;
use PHPUnit\Framework\Attributes\Group;

/**
 * A Functional test: counted, but not run against a build.
 */
#[Group('clean_module')]
class ModuleDeveloperFunctionalTest extends BrowserTestBase {

  /**
   * {@inheritdoc}
   */
  protected $defaultTheme = 'stark';

  /**
   * Tests the front page.
   */
  public function testFrontPage(): void {
    $this->drupalGet('<front>');
    $this->assertSession()->statusCodeEquals(200);
  }

}
