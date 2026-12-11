Test classes for the nightly (`release`) phpunit runs against a real build in
tests/variants-build.bats. They are copied into clean_module's
`tests/src/` there, not kept in the fixture, because the fixture is also linted
in projects without Drupal core. `clean/` passes; `dirty/` has the same
classes, failing. The Functional class runs on the build's server (PHP's
built-in one, which phpunit starts for the run).
