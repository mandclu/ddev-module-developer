# Differences from CI

The add-on's goal is parity with the [Drupal GitLab Templates](https://www.drupal.org/project/gitlab_templates): code that passes locally should pass in the pipeline, and a failure in the pipeline should be reproducible locally. This page lists where the local commands still behave differently, so that a result that doesn't match CI can be explained. Some differences are kept on purpose; others are known gaps.

The biggest difference is the codebase. By default, the checks run on your site: its PHP, Drupal core, database and tool versions, which CI doesn't use. `ddev checks` warns when they differ (see [Environment warnings](checks.md#environment-warnings)), and [`--fresh-current`](checks.md#a-fresh-current-build---fresh-current) runs the version-sensitive checks against a build made the way CI's `composer` job makes it.


## Twig CS Fixer and CI

The [CI job](https://git.drupalcode.org/project/gitlab_templates/-/blob/default-ref/includes/include.drupalci.main.yml)
produces both a GitLab report and terminal output. Locally the fixer runs once with
`--no-cache` to avoid writing core's relative cache path inside your module. The global
fallback can differ from the version CI installs. Use the same Composer dependencies
as CI for matching results.

## Stylelint and CI

Two differences from CI's `stylelint` job are known, and kept:

- **Which files.** CI runs `stylelint ./**/*.css` from the module's folder, unquoted, in a shell without `globstar`. There `**` matches like `*`, so CI checks only CSS files exactly one directory down (`css/*.css`), and misses CSS at the module's top level and further down (a submodule's `modules/foo/css/*.css`, say). If nothing matches, stylelint gets the pattern itself and does search every directory. `ddev stylelint` and `ddev checks` pass the pattern quoted, so stylelint always searches every directory. They can therefore report problems in files CI never checks. Checking them is deliberate: they ship with the module.
- **Which rules.** Without core's JavaScript dependencies (`ddev core-js-install`), the bundled fallback config runs the latest `stylelint-config-standard`. CI runs the version core's `yarn.lock` pins, with core's `.stylelintrc.json`. Newer rules such as `selector-no-invalid` can fail locally where CI passes. Run `ddev core-js-install` to use core's.


## Other differences kept on purpose

- **PHP lint's file types.** `ddev parallel-lint` (and so `ddev composer-lint`) checks `.php`, `.module`, `.install`, `.theme`, `.inc` and `.profile` files. CI's `composer-lint` job uses `DRUPAL_PHP_FILE_TYPES`, which also includes `.engine`, `.info` and `.test`, and it passes `--exclude` for the web root and `--no-progress`.
- **PHPUnit after a failure.** `ddev checks` skips PHPUnit (the site's, the current build's and the variants') when an earlier check failed hard. In CI, the `phpunit` jobs need only the `composer` job, so they run whatever the lint jobs do. The local rule saves a slow test run when there is already something to fix. The Drupal CMS line follows the same rule; CI's `Drupal CMS` job needs nothing either.
- **Your project root's phpcs config.** CI never sees your site, so it uses the module's own phpcs config or the templates' default. `ddev phpcs` uses a config in your project root when the module has none, so a site-wide standard keeps working. See [PHP_CodeSniffer's standard](configuration.md#php_codesniffers-standard).
- **PHPStan extensions your site has.** With your site's own PHPStan, extensions that CI's project doesn't have are switched off, but only those listed in [PHPStan extensions your site has but CI doesn't](configuration.md#phpstan-extensions-your-site-has-but-ci-doesnt). Against a build there is nothing to switch off.
- **The database engine of a build.** CI gives each phpunit job a fresh database container, MySQL 8 by default. A build's tests use a database on your project's own server, whatever its engine (DDEV's default is MariaDB). The environment warnings name the difference, and [TROUBLESHOOTING.md](../TROUBLESHOOTING.md#the-database-differs-from-cis) says how to switch your project to CI's engine. Even then, CI's MySQL image has a `my.cnf` of its own (`READ-COMMITTED`, a stricter `sql_mode`, `utf8`) that DDEV's server doesn't. See [Build databases](variants.md#build-databases).

## Known gaps

**PHPUnit**

- CI's default `phpunit` job runs core's `run-tests.sh`. Against a build, so does the add-on (see [Running tools against a build](variants.md#running-tools-against-a-build)), except that it runs at most 4 test classes at a time by default where CI runs 8, which changes only how long a run takes. A build run with PHPUnit options or several paths, or with FunctionalJavascript tests and no WebDriver, runs the `phpunit` binary instead. On your site, `ddev phpunit` (and so `ddev checks`' site PHPUnit) always runs PHPUnit with the same configuration and deprecation flags (see [PHPUnit prerequisites](checks.md#phpunit-prerequisites)), but not `run-tests.sh` itself, which:
  - discovers the tests itself, and on Drupal 10 stops the whole run at a test class without an `@group` annotation;
  - takes `_RUNTESTS_EXTRA` options that have no PHPUnit equivalent here: `--module`, `--class`, `--file`, `--directory` and test names aren't applied, so tests they leave out in CI run locally (`--types` and `--suppress-deprecations` are; see [Which tests PHPUnit runs](checks.md#which-tests-phpunit-runs));
  - runs each test class in a process of its own, and reports per class;
  - exits 2 for errors.
- CI's `nightwatch` jobs run a module's Nightwatch tests (`tests/src/Nightwatch/**/*.js`), unless `SKIP_NIGHTWATCH` is `"1"`. The add-on doesn't run them, on your site or on a build.
- The `-  PHPUnit FunctionalJavascript (…)  (not run — …)` line counts the module's FunctionalJavascript classes whatever `_PHPUNIT_TESTGROUPS` says, so with a group it can name classes CI wouldn't run either. It does follow `--types`.
- `ddev phpunit --testsuite <name>` runs a suite of the configuration, which CI never does (it always passes the module). The module's path isn't added to it, because PHPUnit then ignores `--testsuite`.
- CI's PHP has APCu on for command-line processes (`apc.enable_cli=1`), and so does PHPUnit here (see [APCu in PHPUnit](checks.md#apcu-in-phpunit)), unless `MODULE_DEVELOPER_PHPUNIT_APCU` is `0` or the PHP it runs on has no APCu extension; the environment warnings name either case. Other commands (phpcs, phpstan, drush) keep the web container's setting, where CI's PHP has APCu on for them too; their results don't depend on it. A FunctionalJavascript test that reads configuration or state after a browser click, without `$this->refreshVariables()`, passes without APCu and fails with it.
- A build's tests are served by PHP's built-in server (see [The build's web server](variants.md#the-builds-web-server)); CI uses Apache. CI runs the tests as `www-data`, after making it the owner of the whole project; here they run as the web container's user. That is kept on purpose: a build's module files are links to your live checkout, which `www-data` can't write and which the add-on won't change the owner of. It shows only in tests that depend on file ownership or `HOME`.
- CI's browser for FunctionalJavascript tests is `selenium/standalone-chrome:127.0` (core 11.1 and later). The Selenium add-on runs a newer Chromium by default; `ddev checks` warns when the major versions differ (see [Environment warnings](checks.md#environment-warnings)), and [TROUBLESHOOTING.md](../TROUBLESHOOTING.md#the-browser-differs-from-cis) says how to run CI's version.

**CI variables**

- Variables set in the GitLab UI, or at instance level on drupal.org, aren't visible locally.
- `SKIP_*`, `_*_ALLOW_FAILURE` and the tool options are read as CI's jobs see them (see [Precedence](configuration.md#a-gitlab-ciyml-variables-value)), but a value that refers to a variable set only in the GitLab UI or by GitLab itself (`$CI_…`) expands to nothing.
- `ddev checks` reads `SKIP_*` and allow_failure from the `.gitlab-ci.yml` nearest the path it checks, while `--fresh-current` and the variant builds use the module root's, as CI does. They differ only when a directory inside your module has a `.gitlab-ci.yml` of its own and you check that directory.
- The templates ref is taken as a push or merge-request pipeline sees it. `_GITLAB_TEMPLATES_REF` and `_GITLAB_TEMPLATES_REPO` in `.gitlab-ci.yml` are ignored, as they are in those pipelines (manual, scheduled and triggered pipelines can honour them). `_CURL_TEMPLATES_REF` and `_CURL_TEMPLATES_REPO` are read from the top-level `variables:` only, with a single `$VAR` expanded.

**Builds and jobs**

- CI's `composer-lint` job validates the `composer.json` it generates for its build as well as your module's. `ddev composer-lint` (and the Composer lint line of `ddev checks`) can validate the generated one only against a build: with `--fresh-current`, or `ddev variants run current composer-lint`. CI also stops at the first step that fails; locally every step runs, so one run shows every problem. See [Composer lint](checks.md#composer-lint).
- A variant CI runs but the web container can't (`PHP 8.1 not in image`) is a `-` line in `ddev checks`, which doesn't change the exit code, while CI may fail on it. An [environment warning](checks.md#environment-warnings) names the jobs and which of them fail the pipeline. See [TROUBLESHOOTING.md](../TROUBLESHOOTING.md#a-variant-needs-a-php-version-the-web-container-doesnt-have).
- CI throws each phpunit job's database away. A build's database stays between runs, so the test sites that browser tests which errored or were killed leave behind (their `test<id>` tables, and `web/sites/simpletest/<id>` directories) pile up until `ddev variants clean <variant>`. They don't affect later runs: every test site has its own table prefix.
- Core's test files are added to a build from core's source; a patch to a core test file isn't applied, and a test file a patch deletes comes back. See [Building variants](variants.md#building-variants).
- The Drupal CMS job: CI downloads Drupal CMS's `ci/site-templates-ci-test.sh` and runs it; the add-on runs the same steps itself, as written in that script at Drupal CMS 2.3.0, and only checks the script CI would use against that copy (a note says when it differs). It works out the Drupal CMS release as CI does, but from a copy of drupal.org's release list that is refreshed only after `MODULE_DEVELOPER_UPSTREAM_CACHE_TTL` hours (default 24), so a release made in the meantime may reach CI first.
- The Drupal CMS job: the local run waits up to 30 seconds for `drush serve` to answer, where CI waits 2 seconds, so a slow server can fail in CI only. `PAGES` is split on whitespace as in CI, but its words aren't expanded as file patterns, as CI's shell would.
