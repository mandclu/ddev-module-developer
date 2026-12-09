<?php

declare(strict_types=1);

namespace Drupal\Tests\clean_module\Unit;

use Drupal\Tests\UnitTestCase;
use PHPUnit\Framework\Attributes\Group;

/**
 * A Unit test, run against a variant build.
 */
#[Group('clean_module')]
class ModuleDeveloperUnitTest extends UnitTestCase {

  /**
   * Tests arithmetic.
   */
  public function testArithmetic(): void {
    $this->assertSame(3, 1 + 1);
  }

}
