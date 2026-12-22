# `ddev checks`

`ddev checks` runs the Drupal GitLab CI jobs in CI's order and prints a summary; the [README](../README.md#running-all-checks) shows the basics. This page covers the rest: how failures are counted, the options, the environment warnings, CI-style builds and PHPUnit.

| Option | Default | See |
| --- | --- | --- |
| `[path]` | the current directory | [Which `.gitlab-ci.yml` is used](configuration.md#which-gitlab-ciyml-is-used) |
| `--bonus` | off | [Bonus checks](#bonus-checks) |
| `--strict`, `--no-strict` | off, or `MODULE_DEVELOPER_STRICT` | [Strict mode](#strict-mode) |
| `--env-warnings`, `--no-env-warnings` | on, or `MODULE_DEVELOPER_ENV_WARNINGS` | [Environment warnings](#environment-warnings) |
| `--fresh-current`, `--no-fresh-current` | off, or `MODULE_DEVELOPER_FRESH_CURRENT` | [A fresh current build](#a-fresh-current-build---fresh-current) |
| `--variants`, `--variants=a,b`, `--no-variants` | the opted-in variants, or `MODULE_DEVELOPER_VARIANTS` | [Variants in `ddev checks`](variants.md#variants-in-ddev-checks) |
| `--stale-builds=prompt\|rebuild\|use\|skip` | `prompt`, or `MODULE_DEVELOPER_STALE_BUILDS` | [Variants in `ddev checks`](variants.md#variants-in-ddev-checks) |

A flag always beats its variable; see [Configuration](configuration.md) for every setting and where to put it.

## CI variants and the environment

If CI variants are opted into, by your `.gitlab-ci.yml` (`OPT_IN_TEST_MAX_PHP` and so on) or by the templates' defaults (next minor is on by default while it has a beta or release candidate; see [CI variants](variants.md#ci-variants-and-builds)), the summary also has a line for each variant's PHPStan and PHPUnit jobs. A variant you have built with `ddev variants build` gets real PHPStan and PHPUnit runs against its build, with CI's `allow_failure` for each job (PHPUnit runs on a database and a web server of the build's own; FunctionalJavascript tests need the Selenium add-on). When a build is stale or missing, `ddev checks` first asks whether to rebuild it (see [Stale and never-built builds](variants.md#variants-in-ddev-checks)). The others are `-` lines, which never change the exit code. `OPT_IN_TEST_CURRENT: "0"` skips the site PHPStan and PHPUnit. See [Variants in `ddev checks`](variants.md#variants-in-ddev-checks).

Just before the summary, `ddev checks` warns when your site's PHP, Drupal core or database differ from what CI uses, since local results may then differ from CI's. See [Environment warnings](#environment-warnings).

> **Behaviour change: default exit codes.** Earlier versions of `ddev checks` treated every failure as `✗` unless an `_*_ALLOW_FAILURE` variable said otherwise, so a phpcs, phpstan, eslint, stylelint or cspell failure made `ddev checks` exit 1. These jobs are allowed to fail by default in Drupal GitLab CI, so they are now `⚠` and `ddev checks` exits 0 when they are the only failures. Composer lint (then called PHP Lint) and PHPUnit still fail hard. To keep the old behaviour, pass `--strict` or set `MODULE_DEVELOPER_STRICT=1` (see [Strict mode](#strict-mode)). Also changed: `_ALL_VALIDATE_ALLOW_FAILURE` no longer applies to PHPUnit (it doesn't in CI), and `_PHPUNIT_ALLOW_FAILURE` is deprecated in favour of a job-level `allow_failure:` on `phpunit:`.


## Composer lint

The first line of the summary is CI's `composer-lint` job, which `ddev composer-lint` also runs on its own. It has three steps, in CI's order:

1. `composer validate` on the `composer.json` CI generates for its build (your module's, merged with Drupal core and its dev tools). Only a build has that file, so this step runs only against one: with [`--fresh-current`](#a-fresh-current-build---fresh-current), or `ddev variants run current composer-lint`. Otherwise a note says it was left out.
2. `composer validate` on your module's own `composer.json`, when it has one. CI moves the module's `composer.lock` aside first, so an outdated lock doesn't count; here `--no-check-lock` does the same without touching your files.
3. `parallel-lint`, the PHP syntax check (`ddev parallel-lint`).

`composer validate` fails on errors, not warnings: a `composer.json` without a `description`, or with a `name` that has capital letters, fails; one without a `license` only warns. The job has no `allow_failure:` in CI, so a failure is `✗` and fails the pipeline. `SKIP_COMPOSER_LINT` and `_COMPOSER_LINT_ALLOW_FAILURE` apply to all three steps, as they do to CI's job.

CI stops at the first step that fails. Here every step runs, so one run shows every problem, and the output ends with the steps that failed (`composer-lint failed: composer validate (the module's composer.json (web/modules/custom/mymodule), exit 2); parallel-lint (exit 1)`). Arguments to `ddev composer-lint` go to `parallel-lint`.

> **Renamed.** This line was called PHP Lint, and ran only `parallel-lint`.


## Bonus checks

Pass `--bonus` to also run checks that are not part of the Drupal GitLab CI pipeline but are available in this add-on:

```sh
ddev checks --bonus
ddev checks --bonus web/modules/custom/mymodule
```

Bonus checks run after the CI checks and do not affect the phpunit gate. They are treated as hard failures (no `allow_failure` equivalent):

- **PHP Mess Detector** — code quality and complexity metrics.
- **PHP Compatibility** — detects PHP version compatibility issues.

`ddev phpcompat` (and so the PHP Compatibility check) tests compatibility with the lowest PHP version any of your module's CI jobs uses, and every later version: the current pipeline's PHP (`_TARGET_PHP`, which defaults to Drupal core's minimum PHP), or lower when your `.gitlab-ci.yml` opts into a variant that runs on an older PHP (such as previous major). It prints the value it used, for example `PHP compatibility: testVersion 8.3- (the lowest PHP the module's CI jobs use)`. The versions come from the Drupal GitLab Templates, as for [CI variants](variants.md#ci-variants-and-builds). If they can't be downloaded and nothing is cached, the PHP running in the web container is used instead, and the command says so. Pass your own `--runtime-set testVersion …` to override it.

> **Behaviour change.** Earlier versions always used `testVersion 8.2-`.


## Skipping checks

`ddev checks` also respects `SKIP_*` variables from `.gitlab-ci.yml`. A skipped check is shown as `-` in the summary and does not affect the exit status:

| Variable | Effect |
|---|---|
| `SKIP_COMPOSER_LINT: "1"` | Skips `parallel-lint` |
| `SKIP_PHPCS: "1"` | Skips `phpcs` |
| `SKIP_PHPSTAN: "1"` | Skips `phpstan` |
| `SKIP_ESLINT: "1"` | Skips `eslint` |
| `SKIP_TWIG_CS_FIXER: "1"` | Skips `twig-cs-fixer` |
| `SKIP_STYLELINT: "1"` | Skips `stylelint` |
| `SKIP_CSPELL: "1"` | Skips `cspell` |
| `SKIP_PHPUNIT: "1"` | Skips `phpunit` |

As in CI, a variable counts where the job sees it: under the job's own `variables:` (`phpcs:`, `phpunit:`) or at the top level, with `$VAR` references expanded. `SKIP_PHPSTAN` and `SKIP_PHPUNIT` also skip the opted-in variants' jobs, which extend `phpstan:` and `phpunit:`; set them under a variant's job (`phpunit (next minor):`) to skip only that one. `OPT_IN_TEST_CURRENT: "0"` skips the site PHPStan and PHPUnit (see [Variants in `ddev checks`](variants.md#variants-in-ddev-checks)).

**A module without tests.** CI runs its phpunit jobs only when a file in the module matches `**/tests/**/*Test.php` (`tests/FooTest.php` counts too). When none does, `ddev checks` leaves out the site's PHPUnit and every variant's, as CI does, and says why; `vendor/` and `node_modules/` aren't searched, as a CI clone has neither:

```
  -  PHPUnit  (not run in CI — no tests: nothing matches **/tests/**/*Test.php)
```

This comes after `OPT_IN_TEST_CURRENT` and `SKIP_PHPUNIT`, as in CI's rules. `ddev phpunit` itself still runs whatever you ask it to.


## Warnings and allow_failure

`ddev checks` decides whether a failing check is a warning (`⚠`) or a hard failure (`✗`) the same way the Drupal GitLab CI pipeline does. A warning doesn't change the exit code: if every failure was a warning, `ddev checks` exits 0 with `Result: passed with warnings`.

**Defaults.** In the Drupal GitLab Templates, the `phpcs`, `phpstan`, `eslint`, `stylelint`, `twig-cs-fixer` and `cspell` jobs have `allow_failure: true`, so their failures are warnings unless your project says otherwise. `composer-lint` (Composer lint) and `phpunit` don't, so their failures are hard failures.

**Variables.** Set these in the `variables:` block of your `.gitlab-ci.yml`. Only `"1"` and `"0"` have an effect, as in CI:

| Variable | Job |
|---|---|
| `_ALL_VALIDATE_ALLOW_FAILURE` | All validate jobs: Composer lint, phpcs, phpstan, eslint, stylelint, twig-cs-fixer, cspell (not phpunit) |
| `_COMPOSER_LINT_ALLOW_FAILURE` | Composer lint (`composer-lint`) |
| `_PHPCS_ALLOW_FAILURE` | `phpcs` |
| `_PHPSTAN_ALLOW_FAILURE` | `phpstan` |
| `_ESLINT_ALLOW_FAILURE` | `eslint` |
| `_TWIG_CS_FIXER_ALLOW_FAILURE` | `twig-cs-fixer` |
| `_STYLELINT_ALLOW_FAILURE` | `stylelint` |
| `_CSPELL_ALLOW_FAILURE` | `cspell` |

`"1"` makes that job's failures warnings; `"0"` makes them hard failures, overriding the default.

**Job-level `allow_failure:`.** You can also set `allow_failure:` on the job itself, in either direction, using the CI job names `composer-lint`, `phpcs`, `phpstan`, `eslint`, `stylelint`, `twig-cs-fixer`, `cspell` and `phpunit`:

```yaml
phpcs:
  allow_failure: false
phpunit:
  allow_failure: true
```

Only `true` and `false` are understood. GitLab's `allow_failure: {exit_codes: …}` form can't be matched against the local tools' exit codes, so it is treated as not set and the job's default applies (under `--strict`, that is a hard failure).

**Precedence**, first match wins, matching the rules in the Drupal GitLab Templates:

1. The per-tool variable (`_PHPCS_ALLOW_FAILURE` etc.)
2. `_ALL_VALIDATE_ALLOW_FAILURE` (not for phpunit)
3. The job-level `allow_failure:` in the active `.gitlab-ci.yml`
4. The template default (above)

**Variant PHPStan jobs** (`phpstan (max PHP version)`, `phpstan (previous major)`, `phpstan (next minor)`, `phpstan (next major)`; see [Variants in `ddev checks`](variants.md#variants-in-ddev-checks)) follow the same rules with `_PHPSTAN_ALLOW_FAILURE`. In step 3, the variant job's own `allow_failure:` comes first, then the one on `phpstan:`, because each variant job `extends: phpstan` in CI. So this makes current and max PHP fail hard and leaves next minor a warning:

```yaml
phpstan:
  allow_failure: false
phpstan (next minor):
  allow_failure: true
```

`--strict` doesn't apply to variant jobs.

**Variant PHPUnit jobs** follow CI's job definitions, since there is no variable for them. `phpunit (max PHP version)`, `phpunit (next minor)` and `phpunit (next major)` set `allow_failure: true` themselves, so they are warnings by default, and a key on `phpunit:` doesn't reach them. `phpunit (previous minor)` and `phpunit (previous major)` set none, so they fail hard by default, and `phpunit:`'s key does reach them (they `extend: phpunit`). The variant job's own key beats both:

```yaml
phpunit:
  allow_failure: true          # the site's PHPUnit, previous minor and previous major
phpunit (next minor):
  allow_failure: false         # next minor fails hard
```

`_PHPUNIT_ALLOW_FAILURE` doesn't apply to variant jobs.

**`_PHPUNIT_ALLOW_FAILURE` is deprecated.** It isn't a Drupal GitLab CI variable. It still works (and takes precedence over a job-level key on `phpunit:`), but `ddev checks` prints a notice. Use `allow_failure: true` on the `phpunit:` job instead, which CI also understands.

The summary line says why a failure was a warning, for example `(warning — allowed to fail by default, as in CI; --strict makes this ✗)` or `(warning — allow_failure is set: _PHPCS_ALLOW_FAILURE)`.


## Strict mode

`--strict` reports a failure as `✗` when the only reason it would be a warning is the template default. Anything your project set explicitly (a `"1"` variable, or a job-level `allow_failure: true`) is still a warning. This matches how earlier versions of `ddev checks` treated these jobs, and is useful when you want lint failures to fail a local pre-commit or pre-push hook.

```sh
ddev checks --strict
ddev checks --strict web/modules/custom/mymodule
```

To make it the default, set `MODULE_DEVELOPER_STRICT=1` under `web_environment`, then run `ddev restart`:

```yaml
web_environment:
  - MODULE_DEVELOPER_STRICT=1
```

Put this in `.ddev/config.yaml` for the whole team, in `.ddev/config.local.yaml` for just you on this project (DDEV gitignores that file), or in `~/.ddev/global_config.yaml` for you on every project (see [Where settings go](configuration.md#where-settings-go)). `--no-strict` turns it off for one run; a flag always beats the variable.


## Environment warnings

The standard checks run on your site's own PHP, Drupal core and database. CI builds a fresh codebase instead, so its versions can differ, and so can the results (a deprecation PHPStan reports only on a newer core, a test that passes on MariaDB but fails on MySQL). After the last check, just before the summary, `ddev checks` prints a warning for each difference:

```
── Environment vs CI ─────────────────────────────────────────────
  ⚠  PHP 8.4 here; CI uses 8.3 (_TARGET_PHP)
  ⚠  Drupal core 11.3.9 here; CI installs 11.4.14 (latest ~11.0 release in Composer's cache; CORE_STABLE)
  ⚠  Database MariaDB 11.8 here; CI uses MySQL 8 (_TARGET_DB_TYPE, _TARGET_DB_VERSION)
  Local results may differ from CI. --no-env-warnings hides this.
```

These warnings never change the exit code or the counts in the summary, and nothing is printed when everything matches (a `-` line, for something that couldn't be compared, is printed without the "may differ" line). CI's versions come from the Drupal GitLab Templates with your `.gitlab-ci.yml` applied, as for [CI variants](variants.md#ci-variants-and-builds), so a `_TARGET_PHP`, `CORE_STABLE` or `_TARGET_DB_TYPE` you set there is what your site is compared with.

- **PHP**: the major and minor version of the web container's `php`, against the current pipeline's PHP (`_TARGET_PHP` by default).
- **Drupal core**: your site's `\Drupal::VERSION`, against `CORE_STABLE` (a constraint such as `~11.0`). CI installs the latest release that matches it. That release is looked up in the list of `drupal/core` releases Composer keeps in your project's cache whenever it resolves `drupal/core` (`ddev composer update`, `require`), so no network call is made; it is as up to date as your last such Composer run. The major and minor versions are compared, so a patch release doesn't count. When Composer has no list cached, your version's major and minor are checked against the constraint itself, and the warning says so (`compared by X.Y only`). Not compared when the site has no Drupal installed.
- **Database**: the engine, then the major version, from `DDEV_DATABASE` (or the database server, when that isn't set), against `_TARGET_DB_TYPE` and `_TARGET_DB_VERSION`. CI's default is MySQL 8, so DDEV's default MariaDB is a mismatch; [TROUBLESHOOTING.md](../TROUBLESHOOTING.md#the-database-differs-from-cis) says how to switch. When `SIMPLETEST_DB` points at SQLite, that is what is compared. Not compared when CI doesn't run the site's phpunit job (`SKIP_PHPUNIT`, `OPT_IN_TEST_CURRENT: "0"`, or a module without tests).
- **PHP_CodeSniffer and Coder**: the versions `ddev phpcs` uses (your site's `vendor/`, else the image's own install), against those in your module's current build (`ddev variants build current`), which are what CI's phpcs job uses: `⚠  PHP_CodeSniffer 4.0.4 and Coder 9.0.1 here (the image's); CI's current build has PHP_CodeSniffer 3.13.6 and Coder 8.3.31 (--fresh-current uses them)`. A newer Coder adds sniffs, so its results differ. Without a current build there is nothing to compare with, and a `-` line names your versions and says how to make one. Not compared when `SKIP_PHPCS` is set, or when PHP CodeSniffer ran against the build (`--fresh-current`).
- **Build databases**: when PHPUnit ran against variant builds (or the current build), the database they used (see [Build databases](variants.md#build-databases)) is compared the same way, with one line naming the builds: `⚠  Database MariaDB 11.8 for the previous minor and next minor builds; CI uses MySQL 8 (…)`. A build that used SQLite because `_TARGET_DB_TYPE` is `sqlite` matches.
- **Browser**: when FunctionalJavascript tests ran (on your site or a build) through a WebDriver that answers, the browser it offers (read from its `/status`, as Chromium or Chrome and a version) is compared with the image CI's phpunit job sends them to: `selenium/standalone-chrome` at the tag main.yml pins, for core 11.1 and later. The major versions are compared, so Chromium and Chrome of one version match. One line names the runs: `⚠  Browser Chromium 155.0 for the site and the current build (the WebDriver at http://selenium-chrome:4444/wd/hub); CI uses Chrome 127.0 (selenium/standalone-chrome:127.0)`. [TROUBLESHOOTING.md](../TROUBLESHOOTING.md#the-browser-differs-from-cis) says how to run CI's version. A `-` line says when there is nothing to compare: for core 11.0 and earlier CI uses a chromedriver image that isn't pinned to a version, a `MINK_DRIVER_ARGS_WEBDRIVER` your `.gitlab-ci.yml` sets can send them to a WebDriver of its own, and a WebDriver may not report its version.
- **APCu in PHPUnit**: CI's PHP has APCu on for command-line processes, so PHPUnit runs with it (see [APCu in PHPUnit](#apcu-in-phpunit)). When a PHPUnit run (on your site or a build) had none, because its PHP doesn't load the APCu extension or because `MODULE_DEVELOPER_PHPUNIT_APCU` is `0`, a line says so: `⚠  APCu off for the site's PHPUnit here, as MODULE_DEVELOPER_PHPUNIT_APCU is "0"; CI's PHP has it on (apc.enable_cli=1)`, or `⚠  APCu isn't loaded in php8.3 for the next minor build's PHPUnit here; …`. Runs with the same difference share a line. Nothing is printed for a run that didn't happen.
- **Variants the web container can't run**: a variant your `.gitlab-ci.yml` opts into whose PHP version the web container doesn't have (previous major's PHP 8.1, for example). Its result lines are `-` and don't change the exit code, but CI runs its jobs, so this line names them and says which of them fail the pipeline when they fail, by CI's `allow_failure` for each job: `⚠  CI runs phpstan (previous major) and phpunit (previous major) on PHP 8.1, which the web container doesn't have, so they don't run here; a failure in phpunit (previous major) fails the pipeline (see …)`. [TROUBLESHOOTING.md](../TROUBLESHOOTING.md#a-variant-needs-a-php-version-the-web-container-doesnt-have) says how to add the PHP version. Jobs CI skips (`SKIP_PHPSTAN`, `SKIP_PHPUNIT`) aren't named, and a variant you only name in `--variants` isn't one CI runs, so it gets no line.

When the Drupal GitLab Templates can't be downloaded and nothing is cached, CI's versions are unknown. Whatever your `.gitlab-ci.yml` sets itself is still compared, and one line names the rest, for example `-  PHP, Drupal core and database not compared with CI  (CI versions unknown — upstream files unavailable)`.

To turn the warnings off for one run, pass `--no-env-warnings`. To turn them off by default, set `MODULE_DEVELOPER_ENV_WARNINGS=0` under `web_environment` (see [Where settings go](configuration.md#where-settings-go)), then run `ddev restart`; `--env-warnings` turns them back on for one run. A flag always beats the variable.

```yaml
web_environment:
  - MODULE_DEVELOPER_ENV_WARNINGS=0
```

With [`--fresh-current`](#a-fresh-current-build---fresh-current), the PHP, Drupal core and PHP_CodeSniffer lines are left out, and so is your site's database; the current build's is compared instead (`⚠  Database MariaDB 11.8 for the current build; CI uses MySQL 8 (…)`).


### In `checks-fixes` and the tools on their own

`ddev checks-fixes` ends with the lines that change what its fixers rewrite, before its summary: PHP, Drupal core (ESLint and Stylelint use core's configs and `node_modules`) and PHP_CodeSniffer and Coder (phpcbf follows Coder's sniffs). It takes `--env-warnings` and `--no-env-warnings`, and `MODULE_DEVELOPER_ENV_WARNINGS`, as `ddev checks` does.

A tool run on its own prints the lines that matter to it after its output, on stderr, under the same heading. It does this only when stderr is a terminal, so runs from an IDE, an agent, a pipe or a git hook print nothing new:

| Command | Lines |
| ------- | ----- |
| `ddev phpcs`, `ddev phpcbf` | PHP, PHP_CodeSniffer and Coder |
| `ddev phpstan analyse` | PHP, Drupal core |
| `ddev phpunit` | PHP, Drupal core, database, APCu |
| `ddev parallel-lint`, `ddev composer-lint` | PHP |
| `ddev twig-cs-fixer` | PHP and Drupal core |
| `ddev eslint`, `ddev stylelint` | Drupal core |
| `ddev rector process` | PHP, Drupal core (CI has no rector job, but what drupal-rector rewrites depends on both) |

Nothing is printed when everything matches, when the tool ran against a build (`ddev variants run`: CI's versions by construction), or with `MODULE_DEVELOPER_ENV_WARNINGS=0`. The tools take no flag for it, since their arguments go to the tool. Under `ddev checks` and `ddev checks-fixes` they print nothing, and the orchestrator prints the block once.


## A fresh current build (`--fresh-current`)

Composer lint, PHPStan and PHPUnit are the checks whose results depend on the PHP and Drupal core versions (and only a build has the `composer.json` CI generates, which Composer lint validates), and PHP CodeSniffer's depend on the Coder and PHP_CodeSniffer versions Composer installs. `--fresh-current` runs those four against a build of CI's `current` variant instead of your site (see [CI variants](variants.md#ci-variants-and-builds)). It's the codebase CI's `composer` job makes, with CI's PHP. The other checks stay on the site.

```sh
ddev checks --fresh-current
ddev checks --fresh-current web/modules/custom/mymodule
```

Before the first check, `ddev checks` builds `current` when it is missing or stale, without asking, just as `ddev variants build current` would. A fresh build is used as it is. The build's Composer output goes to its `build.log`, so only a summary is printed:

```
── Current build (--fresh-current) ─────────────────────────────────────────────
Building current for mymodule (stale: composer.json changed)…
  Log: /var/lib/module-developer/mymodule/current/.module-developer/build.log
Built current for mymodule: Drupal 11.4.14, PHP 8.3 (20s).
```

The four results say they came from the build, with its Drupal core and PHP:

```
  ✓  Composer lint (current build · 11.4.14 · PHP 8.3)
  ⚠  PHP CodeSniffer (current build · 11.4.14 · PHP 8.3)  (warning — allowed to fail by default, as in CI; --strict makes this ✗)
  ⚠  PHPStan (current build · 11.4.14 · PHP 8.3)  (warning — allowed to fail by default, as in CI; --strict makes this ✗)
  ✓  ESLint
  ✓  Stylelint
  ✓  CSpell
  ✓  PHPUnit (current build · 11.4.14 · PHP 8.3)
  -  PHPUnit FunctionalJavascript (current build)  (not run — 5 test classes need Selenium: 'ddev add-on get ddev/ddev-selenium-standalone-chrome && ddev restart'; see TROUBLESHOOTING.md)
```

They run as [`ddev variants run current <tool>`](variants.md#running-tools-against-a-build) does, with the usual allow_failure rules. PHPUnit uses the current build's own database (see [Build databases](variants.md#build-databases)), so the [environment warnings](#environment-warnings) compare that database with CI's.

- **A build that fails, or can't be made, makes all four `✗`**, whatever allow_failure says, and `ddev checks` exits 1. That includes a failed Composer step, the Drupal GitLab Templates being unavailable, a PHP version the web container doesn't have, and no module at the path. The reason is in the summary (`✗  PHPStan (current build)  (build failed — composer install failed)`), and the last lines of the build's output are printed. An earlier good build isn't removed when a new one can't start, but it isn't used either.
- `SKIP_COMPOSER_LINT`, `SKIP_PHPCS`, `SKIP_PHPSTAN`, `SKIP_PHPUNIT` and `OPT_IN_TEST_CURRENT: "0"` skip the same checks as without the flag. When all four are skipped, nothing is built. With `OPT_IN_TEST_CURRENT: "0"`, Composer lint and PHP CodeSniffer still run on the build, as CI's `composer-lint` and `phpcs` jobs still run on its current build.
- PHPUnit is still skipped after a hard failure in an earlier check.
- Every test type runs against the build, Functional tests on [a server of its own](variants.md#the-builds-web-server). FunctionalJavascript tests need a browser too, so without the [Selenium add-on](../TROUBLESHOOTING.md#functionaljavascript-tests-dont-run-against-a-build) they are left out, and one `-` line says how many; it counts as skipped.
- `--bonus` checks and the variant lines are unchanged.

Building needs the network the first time; later builds use Composer's cache. `--fresh-current` builds without asking; otherwise `ddev checks` builds only the variants you agree to at its [prompt](variants.md#variants-in-ddev-checks). To make it the default, set `MODULE_DEVELOPER_FRESH_CURRENT=1` under `web_environment` (see [Where settings go](configuration.md#where-settings-go)), then run `ddev restart`. `--no-fresh-current` turns it off for one run; a flag always beats the variable.

```yaml
web_environment:
  - MODULE_DEVELOPER_FRESH_CURRENT=1
```


## PHPUnit prerequisites

`ddev phpunit` requires `drupal/core-dev` to be installed in your project. If it is not already present, add it with:

```sh
ddev composer require --dev drupal/core-dev -W
```

The `-W` flag (`--with-all-dependencies`) is needed to allow Composer to adjust the versions of shared packages (such as `sebastian/diff`) to satisfy `phpunit`'s constraints alongside those of `drupal/core`.

If your project has a `phpunit.xml` or `phpunit.xml.dist` in the project root, `ddev phpunit` uses it as-is, with only CI's group and options added (see [Which tests PHPUnit runs](#which-tests-phpunit-runs)). Without one, the command runs PHPUnit as Drupal GitLab CI's default `phpunit` job does, through core's `run-tests.sh`:

- with core's `web/core/phpunit.xml.dist` (its strict settings, such as `failOnRisky` and `failOnWarning`, and its deprecation reporting);
- on Drupal 11.5 and later, with `--fail-on-deprecation`, so a test that triggers a deprecation fails. `--fail-on-phpunit-deprecation`, which also fails a test that uses PHPUnit features PHPUnit has deprecated (such as `@group` annotations on PHPUnit 11), is added only when `PHPUNIT_FAIL_ON_PHPUNIT_DEPRECATION` is true: the Drupal GitLab Templates set it to `0`;
- on Drupal 11.4 and earlier, with `SYMFONY_DEPRECATIONS_HELPER=disabled` unless you set it, as CI does, so deprecations are shown but don't fail. Any other value adds the same two flags.

`SYMFONY_DEPRECATIONS_HELPER`, `DRUPAL_DEPRECATION_FILTER_CONFIG` and `PHPUNIT_FAIL_ON_PHPUNIT_DEPRECATION` are read as CI's phpunit job sees them: from your `.gitlab-ci.yml` (`variables:` on the variant's `phpunit (…)` job for a build, then on `phpunit:`, then top-level), else from the environment (for example under `web_environment`, a local override), else the templates' defaults, downloaded and cached like the CI variant versions. When those can't be downloaded and nothing is cached, a note says the defaults weren't used. Passing `--configuration` (or `-c`, `--no-configuration`) yourself turns all of this off.

The command also bootstraps from `web/core/tests/bootstrap.php` and sets the following DDEV-standard defaults so all test types work out of the box:

| Environment variable             | Default value                               |
| -------------------------------- | ------------------------------------------- |
| `SIMPLETEST_BASE_URL`            | `$DDEV_PRIMARY_URL`                         |
| `SIMPLETEST_DB`                  | `mysql://db:db@db/db`                       |
| `BROWSERTEST_OUTPUT_DIRECTORY`   | `web/sites/simpletest/browser_output`       |

Override any of these by setting them in `.ddev/config.yaml` under `web_environment` before running the command.

**Core installed from dist.** From Drupal 12, Composer's dist packages of `drupal/core` leave out core's test files, so there is no `web/core/tests/bootstrap.php`. Drupal GitLab CI installs core from source for this reason. When `web/core/tests` is missing and Composer installed `drupal/core` from dist, `ddev phpunit` says so (instead of "bootstrap not found"), and `ddev checks` shows `-  PHPUnit  (skipped — core/tests missing: drupal/core was installed from dist; …)`. To install core from source:

```sh
ddev composer config preferred-install.drupal/core source
ddev composer reinstall drupal/core
```

### APCu in PHPUnit

CI's PHP images load APCu and turn it on for command-line processes (`apc.enable_cli=1`). The web container loads it too, but off for them, so locally core's caches in a test's own process skip their APCu layer, while in CI they use it. `ddev phpunit` (on your site, on a build, and in `ddev checks`) therefore runs PHPUnit, and the processes `run-tests.sh` starts for each test class, with `apc.enable_cli=1`, by adding the add-on's `.ddev/module-developer/php-apcu` folder to `PHP_INI_SCAN_DIR` (after any folders already in it; PHP's own `conf.d` is kept). It does this only when that PHP has the APCu extension, and changes no other command. The sites under test (DDEV's PHP-FPM, and a build's own web server) already have APCu on, as CI's Apache does.

This matters most for FunctionalJavascript tests. A request made by clicking in the browser doesn't refresh the test's own caches, as `drupalGet()` and `submitForm()` do, so with APCu a test that reads configuration or state in the test process after such a click can get the value it read before. Such a test passes without APCu and fails in CI. Call `$this->refreshVariables()` before reading.

To run PHPUnit without it, as before, set `MODULE_DEVELOPER_PHPUNIT_APCU=0` under `web_environment`, then run `ddev restart`. The [environment warnings](#environment-warnings) then name the difference, as they do for a PHP without the APCu extension.

By default, `ddev phpunit` passes `--display-all-issues` to PHPUnit so that deprecations, notices, and warnings are shown inline rather than summarised. To suppress this output, set `PHPUNIT_DISPLAY_ALL_ISSUES=0` in `.ddev/config.yaml`:

```yaml
web_environment:
  - PHPUNIT_DISPLAY_ALL_ISSUES=0
```

## Which tests PHPUnit runs

CI always passes the module's folder, so `ddev phpunit` tests the current directory when you pass no path, including when you pass only flags (`ddev phpunit --stop-on-failure`, `--group`, `--filter`, `--list-tests`). It doesn't add it with `--testsuite`, which a path would make PHPUnit ignore, with `--list-suites`, `--version` or `--help`, or outside a module. `ddev phpstan` does the same for `analyse`.

`ddev phpunit` (and so `ddev checks`, on the site and against builds) follows the variables CI's `phpunit` job uses to choose and run its tests. They are read from your `.gitlab-ci.yml` as the deprecation settings are, but without the environment step: the variant's `phpunit (…)` job for a build, then `phpunit:`, then the top level, then the templates' default. Each one that applies is named on stderr.

- **`_PHPUNIT_TESTGROUPS`** (default `--all`). Any other value, such as `my_module, other` (CI removes the spaces), adds `--group my_module,other`. It isn't added when you choose the tests yourself: with `--group`, `--filter`, `--testsuite` or a test file among the arguments.
- **`_PHPUNIT_CONCURRENT`** (default `1`). With `1`, CI runs core's `run-tests.sh`, which always runs PHPUnit with core's `phpunit.xml.dist`, so a module's own `phpunit.xml(.dist)` isn't used against a build either. Against a build, `run-tests.sh` itself runs, with `_RUNTESTS_EXTRA` as CI passes it (see [Running tools against a build](variants.md#running-tools-against-a-build)); on your site, the `phpunit` binary runs, as described here. With `0`, CI runs the `phpunit` binary, and so does `ddev phpunit`: with the module's own config against a build when it has one, otherwise with core's config less its `<source>` (as CI's copy of it is), and without `run-tests.sh`'s deprecation flags.
- **`_PHPUNIT_EXTRA`**, with `_PHPUNIT_CONCURRENT: 0`, is added to PHPUnit's arguments as it is.
- **`_RUNTESTS_EXTRA`**, with `_PHPUNIT_CONCURRENT: 1`. When it is blank and `_PHPUNIT_EXTRA` isn't, CI copies `_PHPUNIT_EXTRA` into it without the PHPUnit-only options, and so does `ddev phpunit`; `_RUNTESTS_EXTRA: '-'` stops that. On your site (and against a build when the `phpunit` binary runs there), it translates the options that change which tests run or what fails:
  - `--types PHPUnit-Unit,PHPUnit-Kernel,…` runs only the tests in those `tests/src/` directories (`Unit`, `Kernel`, `Functional`, `FunctionalJavascript`, `Build`). A directory you name inside one of them runs as given;
  - `--suppress-deprecations` drops the deprecation flags, as `run-tests.sh` does;
  - `--phpunit-configuration <file>` becomes `--configuration <file>`.

  Options that only change how `run-tests.sh` runs and reports (`--concurrency`, `--repeat`, `--xml`, `--verbose`, …) are left out. `--module`, `--class`, `--file`, `--directory` and test names have no PHPUnit equivalent here, and a note says they weren't applied: the tests they leave out in CI run locally.

As CI's job does, `ddev phpunit` exits 1 without running anything when `_PHPUNIT_EXTRA` has `run-tests.sh` options and `_PHPUNIT_CONCURRENT` is `0`, or `_RUNTESTS_EXTRA` has PHPUnit options and it is `1`. With a project-root `phpunit.xml`, the group and options apply but `--types` doesn't.
