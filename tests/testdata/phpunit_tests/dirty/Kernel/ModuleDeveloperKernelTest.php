<?php

declare(strict_types=1);

namespace Drupal\Tests\clean_module\Kernel;

use Drupal\KernelTests\KernelTestBase;
use PHPUnit\Framework\Attributes\Group;
use PHPUnit\Framework\Attributes\RunTestsInSeparateProcesses;

/**
 * A Kernel test, which needs the build's database.
 */
#[Group('clean_module')]
#[RunTestsInSeparateProcesses]
class ModuleDeveloperKernelTest extends KernelTestBase {

  /**
   * {@inheritdoc}
   */
  protected static $modules = ['system', 'clean_module'];

  /**
   * Tests that the module is enabled.
   */
  public function testModuleEnabled(): void {
    $this->assertFalse(\Drupal::moduleHandler()->moduleExists('clean_module'));
  }

}
