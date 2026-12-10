[![add-on registry](https://img.shields.io/badge/DDEV-Add--on_Registry-blue)](https://addons.ddev.com)
[![tests](https://github.com/mandclu/ddev-module-developer/actions/workflows/tests.yml/badge.svg?branch=main)](https://github.com/mandclu/ddev-module-developer/actions/workflows/tests.yml?query=branch%3Amain)
[![last commit](https://img.shields.io/github/last-commit/mandclu/ddev-module-developer)](https://github.com/mandclu/ddev-module-developer/commits)
[![release](https://img.shields.io/github/v/release/mandclu/ddev-module-developer)](https://github.com/mandclu/ddev-module-developer/releases/latest)

# DDEV Module Developer

DDEV add-on providing code quality validation commands for Drupal module development. The commands and their default configurations [match the Drupal GitLab CI template](https://www.drupal.org/project/gitlab_templates) from the Drupal Association, so code that passes locally will pass in CI.

All tools are installed at container build time — they are available immediately after `ddev restart` with no per-start installation overhead.


## Related add-ons and overlap

There is overlap with other Drupal-focused DDEV add-ons. The key difference is
the project type each one is designed for.

| Add-on                                                       | Best for                                                     | Typical project layout                                       |
| ------------------------------------------------------------ | ------------------------------------------------------------ | ------------------------------------------------------------ |
| [`UltraBob/ddev-drupal-code-quality`](https://github.com/UltraBob/ddev-drupal-code-quality) | Full Drupal website projects where your site repo already contains Drupal code and custom code. | Existing site/project repo; installs code-quality configs and IDE shims in-place. |
| [`mandclu/ddev-module-developer`](https://github.com/mandclu/ddev-module-developer) | Drupal contrib module/theme development  but compatible with working on multiple projects in a single DDEV environment. | Standard Drupal or Drupal CMS install, with contrib projects cloned in manually or using other strategies like the --prefer-source composer flag. |
| [`ddev/ddev-drupal-contrib`](https://github.com/ddev/ddev-drupal-contrib) | Drupal contrib module/theme development where the contrib project is the center of the repo. | Contrib project repo with Drupal scaffolded around it (symlink workflow). |
| [`justafish/ddev-drupal-core-dev`](https://github.com/justafish/ddev-drupal-core-dev) / [`joachim-n/ddev-drupal-core-dev`](https://github.com/joachim-n/ddev-drupal-core-dev) | Drupal core development.                                     | Drupal core checkout or core-dev project template.           |


## Install

1. If you haven't already, [install Docker and DDEV](https://ddev.readthedocs.io/en/stable/users/install/).
2. Set up a Drupal project with DDEV, either by following the [Drupal CMS quickstart](https://docs.ddev.com/en/stable/users/quickstart/#drupal-drupal-cms) or the [Drupal core quickstart](https://docs.ddev.com/en/stable/users/quickstart/#drupal).
3. Add this add-on and restart:

```sh
ddev add-on get mandclu/ddev-module-developer
ddev restart
```

4. Optional — for `eslint` and `stylelint` to use Drupal core's own configuration files (the same ones used in CI), install core's JavaScript dependencies:

```sh
ddev core-js-install
```

Without this step both commands still work using the bundled fallback configurations. Those run the latest Stylelint and ESLint plugins installed in the image, not the versions core pins, so they can report problems CI doesn't (see [Stylelint](#stylelint-and-ci)). `ddev core-js-install` runs Yarn through Corepack, as CI does, because core's `package.json` names the Yarn version it needs.


## Commands

This add-on provides the following DDEV commands, all running inside the web container.

- `ddev checks` — Run all Drupal GitLab CI checks in sequence and print a summary. See [Running all checks](#running-all-checks) below.
- `ddev checks-fixes` — Auto-fix code style violations by running `phpcbf`, `eslint --fix`, and `stylelint --fix` in sequence. See [Automatically fix coding standard violations](#automatically-fix-coding-standard-violations) below.
- `ddev parallel-lint` — Run [php-parallel-lint](https://github.com/php-parallel-lint/php-parallel-lint) to check PHP files for syntax errors.
- `ddev phpcs` — Run [PHP_CodeSniffer](https://github.com/PHPCSStandards/PHP_CodeSniffer) against Drupal coding standards.
- `ddev phpcbf` — Auto-fix phpcs violations using PHP Code Beautifier and Fixer.
- `ddev phpstan` — Run [PHPStan](https://phpstan.org) static analysis with the Drupal extension.
- `ddev phpmd` — Run [PHP Mess Detector](https://phpmd.org).
- `ddev rector` — Run [Drupal Rector](https://github.com/palantirnet/drupal-rector) to find and fix deprecated API usage.
- `ddev phpunit` — Run [PHPUnit](https://phpunit.de) tests.
- `ddev stylelint` — Run [Stylelint](https://stylelint.io) on CSS/SCSS files.
- `ddev eslint` — Run [ESLint](https://eslint.org) on JavaScript and YAML files, with Prettier formatting checks.
- `ddev cspell` — Run [CSpell](https://cspell.org) spell-checking across project files. When the module is its own git repository, files ignored by the module's own `.gitignore` are skipped (they never exist in a fresh CI clone). This does not apply to a module without a `.git` of its own, such as one installed by Composer: there, every file is checked and the site's `.gitignore` is never used.
- `ddev core-js-install` — Run `yarn install` in `web/core` so `eslint` and `stylelint` use Drupal core's own configuration files instead of the bundled fallback. See step 4 of [Install](#install) above.
- `ddev variants list` — Show the Drupal GitLab CI variants (current, max PHP, previous and next minor, previous and next major), whether your `.gitlab-ci.yml` opts into each, the Drupal core and PHP versions CI would use, and the state of each local build. See [CI variants](#ci-variants) below.
- `ddev variants build | clean | shell | copy` — Build a variant's codebase the way CI's composer job does, then remove it, open a shell in it, or copy parts of it into the project. See [Building variants](#building-variants) below.
- `ddev variants run <variant> parallel-lint | phpstan | phpunit [args]` (and `ddev variants run current phpcs`) — Run one of those tools against a variant's build, the way CI's job for it does. See [Running tools against a build](#running-tools-against-a-build) below.
- `ddev variants build drupal-cms` / `ddev variants run drupal-cms` — Build and run CI's Drupal CMS job: install your module into Drupal CMS's starter site template and check that the site still serves its pages. See [The Drupal CMS job](#the-drupal-cms-job) below.

Pass a path as the first argument to any command to target a specific file or directory:

```sh
ddev checks web/modules/custom/mymodule
ddev parallel-lint web/modules/custom/mymodule
ddev phpcs web/modules/custom/mymodule
ddev phpstan analyse web/modules/custom/mymodule
ddev phpunit web/modules/custom/mymodule
ddev stylelint 'web/modules/custom/mymodule/**/*.css'
ddev eslint web/modules/custom/mymodule/js
ddev phpmd web/modules/custom/mymodule text
```

Run without a path argument from inside a module directory to target that module:

```sh
cd web/modules/custom/mymodule
ddev checks
ddev phpcs
ddev phpunit
```

### Absolute host paths

In addition to relative paths, every command accepts an **absolute path on the
host** as an argument and rewrites it to the equivalent path inside the container.
This is convenient for IDE "external tools", file watchers, and AI agents that
naturally work with full host paths:

```sh
ddev phpcs /Users/me/Sites/myproject/web/modules/custom/mymodule
ddev phpstan analyse /Users/me/Sites/myproject/web/modules/custom/mymodule
```

This behavior comes from `module-developer/lib/init.sh`, which every command
sources as its first step (`init.sh` is also the home for any future shared
utilities). The match is host-root agnostic — because the host project path is not
known inside the container, it strips leading path components until the remainder
resolves under the project root, choosing the longest (most specific) match. It is
a no-op for relative paths, for flags, and for absolute paths that do not resolve
under the project root.

> [!NOTE]
> Two limitations follow from matching by suffix:
> - **Glob wildcards** (e.g. `/abs/path/**/*.css` for `stylelint`) are left
>   untouched, since the path cannot be matched as it stands. Pass those patterns
>   relative to the project root instead.
> - **Coincidental suffixes**: an absolute path that does not exist in the container
>   but whose trailing component happens to equal a top-level project entry (e.g.
>   `/unrelated/web` matching the docroot) is rewritten to that entry rather than
>   passed through. For paths that are not inside the project, pass them relative or
>   `cd` to them rather than passing an unrelated absolute path.


## Running all checks

`ddev checks` runs the same sequence of code quality jobs that the [Drupal GitLab Templates](https://www.drupal.org/project/gitlab_templates) pipeline runs, in the same order:

1. **PHP Lint** (`parallel-lint`) — fast syntax check; catches parse errors before heavier tools run.
2. **PHP CodeSniffer** — Drupal coding standards.
3. **PHPStan** — static analysis.
4. **ESLint** — JavaScript and YAML formatting.
5. **Stylelint** — CSS/SCSS validation.
6. **CSpell** — spell checking.
7. **PHPUnit** — unit and functional tests, but only when no preceding check failed hard (warnings don't count) and the Drupal test bootstrap is installed. Automatically skipped otherwise.

Each tool prints its normal output inline. At the end, a summary shows the result for every check:

```
══════════════════════════════════════════════════════
  ✓  PHP Lint
  ✓  PHP CodeSniffer
  ✓  PHPStan
  ✓  ESLint
  ✓  Stylelint
  ✓  CSpell
  -  PHPUnit  (skipped — Drupal test bootstrap not installed)

Result: passed  (1 skipped, 6 passed)
```

`ddev checks` exits 0 when every check passes or every failure is a warning (`⚠`), and 1 when any check fails hard (`✗`). As in CI, most lint failures are warnings by default; see [Warnings and allow_failure](#warnings-and-allow_failure) and `--strict`.

If your `.gitlab-ci.yml` opts into CI variants (`OPT_IN_TEST_NEXT_MINOR` and so on), the summary also has a line for each variant's PHPStan and PHPUnit jobs. A variant you have built with `ddev variants build` gets real PHPStan and PHPUnit runs against its build, with CI's `allow_failure` for each job (PHPUnit runs on a database and a web server of the build's own; FunctionalJavascript tests need the Selenium add-on). When a build is stale or missing, `ddev checks` first asks whether to rebuild it (see [Stale and never-built builds](#stale-and-never-built-builds)). The others are `-` lines, which never change the exit code. `OPT_IN_TEST_CURRENT: "0"` skips the site PHPStan and PHPUnit. See [Variants in `ddev checks`](#variants-in-ddev-checks).

Just before the summary, `ddev checks` warns when your site's PHP, Drupal core or database differ from what CI uses, since local results may then differ from CI's. See [Environment warnings](#environment-warnings).

> **Behaviour change: default exit codes.** Earlier versions of `ddev checks` treated every failure as `✗` unless an `_*_ALLOW_FAILURE` variable said otherwise, so a phpcs, phpstan, eslint, stylelint or cspell failure made `ddev checks` exit 1. These jobs are allowed to fail by default in Drupal GitLab CI, so they are now `⚠` and `ddev checks` exits 0 when they are the only failures. PHP Lint and PHPUnit still fail hard. To keep the old behaviour, pass `--strict` or set `MODULE_DEVELOPER_STRICT=1` (see [Strict mode](#strict-mode)). Also changed: `_ALL_VALIDATE_ALLOW_FAILURE` no longer applies to PHPUnit (it doesn't in CI), and `_PHPUNIT_ALLOW_FAILURE` is deprecated in favour of a job-level `allow_failure:` on `phpunit:`.


### Which `.gitlab-ci.yml` is used

The commands read CI settings (`SKIP_*`, `_*_ALLOW_FAILURE`, `_*_EXTRA`, `_CSPELL_*`) from one `.gitlab-ci.yml`: the first one found walking up from the path you check, stopping at the project root. With no path, the walk starts from the directory you ran the command in.

So `ddev checks web/modules/custom/mymodule`, run from the project root, uses `web/modules/custom/mymodule/.gitlab-ci.yml` when the module has one, and the project root's `.gitlab-ci.yml` only when it doesn't. The two files are never combined. `ddev checks` prints the file it used (`CI settings from: …`) before the first check.

The file is read as YAML, so quoted values, trailing comments, the `NAME: {value: …, description: …}` form and GitLab's `!reference [...]` tags all work. Only the top-level `variables:` block counts; a variable set under a job doesn't. (`ddev checks` also reads each job's own `allow_failure:`; see [Warnings and allow_failure](#warnings-and-allow_failure).) `$VAR` references aren't expanded, and variables set in the GitLab UI aren't visible locally. A file that isn't valid YAML is reported and ignored.

> **Behaviour change.** Earlier versions of `ddev checks` read only the project root's `.gitlab-ci.yml`. `cspell`, `eslint`, `parallel-lint` and `stylelint` read only the one in the current directory. Both now use the lookup above. If you relied on the root file while checking a module that has its own `.gitlab-ci.yml`, move those settings into the module's file.


### Bonus checks

Pass `--bonus` to also run checks that are not part of the Drupal GitLab CI pipeline but are available in this add-on:

```sh
ddev checks --bonus
ddev checks --bonus web/modules/custom/mymodule
```

Bonus checks run after the CI checks and do not affect the phpunit gate. They are treated as hard failures (no `allow_failure` equivalent):

- **PHP Mess Detector** — code quality and complexity metrics.
- **PHP Compatibility** — detects PHP version compatibility issues.

`ddev phpcompat` (and so the PHP Compatibility check) tests compatibility with the lowest PHP version any of your module's CI jobs uses, and every later version: the current pipeline's PHP (`_TARGET_PHP`, which defaults to Drupal core's minimum PHP), or lower when your `.gitlab-ci.yml` opts into a variant that runs on an older PHP (such as previous major). It prints the value it used, for example `PHP compatibility: testVersion 8.3- (the lowest PHP the module's CI jobs use)`. The versions come from the Drupal GitLab Templates, as for [CI variants](#ci-variants). If they can't be downloaded and nothing is cached, the PHP running in the web container is used instead, and the command says so. Pass your own `--runtime-set testVersion …` to override it.

> **Behaviour change.** Earlier versions always used `testVersion 8.2-`.


### Warnings and allow_failure

`ddev checks` decides whether a failing check is a warning (`⚠`) or a hard failure (`✗`) the same way the Drupal GitLab CI pipeline does. A warning doesn't change the exit code: if every failure was a warning, `ddev checks` exits 0 with `Result: passed with warnings`.

**Defaults.** In the Drupal GitLab Templates, the `phpcs`, `phpstan`, `eslint`, `stylelint` and `cspell` jobs have `allow_failure: true`, so their failures are warnings unless your project says otherwise. `composer-lint` (PHP Lint) and `phpunit` don't, so their failures are hard failures.

**Variables.** Set these in the `variables:` block of your `.gitlab-ci.yml`. Only `"1"` and `"0"` have an effect, as in CI:

| Variable | Job |
|---|---|
| `_ALL_VALIDATE_ALLOW_FAILURE` | All validate jobs: PHP Lint, phpcs, phpstan, eslint, stylelint, cspell (not phpunit) |
| `_COMPOSER_LINT_ALLOW_FAILURE` | PHP Lint (`composer-lint`) |
| `_PHPCS_ALLOW_FAILURE` | `phpcs` |
| `_PHPSTAN_ALLOW_FAILURE` | `phpstan` |
| `_ESLINT_ALLOW_FAILURE` | `eslint` |
| `_STYLELINT_ALLOW_FAILURE` | `stylelint` |
| `_CSPELL_ALLOW_FAILURE` | `cspell` |

`"1"` makes that job's failures warnings; `"0"` makes them hard failures, overriding the default.

**Job-level `allow_failure:`.** You can also set `allow_failure:` on the job itself, in either direction, using the CI job names `composer-lint`, `phpcs`, `phpstan`, `eslint`, `stylelint`, `cspell` and `phpunit`:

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

**Variant PHPStan jobs** (`phpstan (max PHP version)`, `phpstan (previous major)`, `phpstan (next minor)`, `phpstan (next major)`; see [Variants in `ddev checks`](#variants-in-ddev-checks)) follow the same rules with `_PHPSTAN_ALLOW_FAILURE`. In step 3, the variant job's own `allow_failure:` comes first, then the one on `phpstan:`, because each variant job `extends: phpstan` in CI. So this makes current and max PHP fail hard and leaves next minor a warning:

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


### Strict mode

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

Put this in `.ddev/config.yaml` for the whole team, in `.ddev/config.local.yaml` for just you on this project (DDEV gitignores that file), or in `~/.ddev/global_config.yaml` for you on every project. `--no-strict` turns it off for one run; a flag always beats the variable.


### Environment warnings

The standard checks run on your site's own PHP, Drupal core and database. CI builds a fresh codebase instead, so its versions can differ, and so can the results (a deprecation PHPStan reports only on a newer core, a test that passes on MariaDB but fails on MySQL). After the last check, just before the summary, `ddev checks` prints a warning for each difference:

```
── Environment vs CI ─────────────────────────────────────────────
  ⚠  PHP 8.4 here; CI uses 8.3 (_TARGET_PHP)
  ⚠  Drupal core 11.3.9 here; CI installs 11.4.14 (latest ~11.0 release in Composer's cache; CORE_STABLE)
  ⚠  Database MariaDB 11.8 here; CI uses MySQL 8 (_TARGET_DB_TYPE, _TARGET_DB_VERSION)
  Local results may differ from CI. --no-env-warnings hides this.
```

These warnings never change the exit code or the counts in the summary, and nothing is printed when everything matches (a `-` line, for something that couldn't be compared, is printed without the "may differ" line). CI's versions come from the Drupal GitLab Templates with your `.gitlab-ci.yml` applied, as for [CI variants](#ci-variants), so a `_TARGET_PHP`, `CORE_STABLE` or `_TARGET_DB_TYPE` you set there is what your site is compared with.

- **PHP**: the major and minor version of the web container's `php`, against the current pipeline's PHP (`_TARGET_PHP` by default).
- **Drupal core**: your site's `\Drupal::VERSION`, against `CORE_STABLE` (a constraint such as `~11.0`). CI installs the latest release that matches it. That release is looked up in the list of `drupal/core` releases Composer keeps in your project's cache whenever it resolves `drupal/core` (`ddev composer update`, `require`), so no network call is made; it is as up to date as your last such Composer run. The major and minor versions are compared, so a patch release doesn't count. When Composer has no list cached, your version's major and minor are checked against the constraint itself, and the warning says so (`compared by X.Y only`). Not compared when the site has no Drupal installed.
- **Database**: the engine, then the major version, from `DDEV_DATABASE` (or the database server, when that isn't set), against `_TARGET_DB_TYPE` and `_TARGET_DB_VERSION`. CI's default is MySQL 8, so DDEV's default MariaDB is a mismatch. When `SIMPLETEST_DB` points at SQLite, that is what is compared. Not compared when CI doesn't run the site's phpunit job (`SKIP_PHPUNIT`, `OPT_IN_TEST_CURRENT: "0"`).
- **PHP_CodeSniffer and Coder**: the versions `ddev phpcs` uses (your site's `vendor/`, else the image's own install), against those in your module's current build (`ddev variants build current`), which are what CI's phpcs job uses: `⚠  PHP_CodeSniffer 4.0.4 and Coder 9.0.1 here (the image's); CI's current build has PHP_CodeSniffer 3.13.6 and Coder 8.3.31 (--fresh-current uses them)`. A newer Coder adds sniffs, so its results differ. Without a current build there is nothing to compare with, and a `-` line names your versions and says how to make one. Not compared when `SKIP_PHPCS` is set, or when PHP CodeSniffer ran against the build (`--fresh-current`).
- **Build databases**: when PHPUnit ran against variant builds (or the current build), the database they used (see [Build databases](#build-databases)) is compared the same way, with one line naming the builds: `⚠  Database MariaDB 11.8 for the previous minor and next minor builds; CI uses MySQL 8 (…)`. A build that used SQLite because `_TARGET_DB_TYPE` is `sqlite` matches.

When the Drupal GitLab Templates can't be downloaded and nothing is cached, CI's versions are unknown. Whatever your `.gitlab-ci.yml` sets itself is still compared, and one line names the rest, for example `-  PHP, Drupal core and database not compared with CI  (CI versions unknown — upstream files unavailable)`.

To turn the warnings off for one run, pass `--no-env-warnings`. To turn them off by default, set `MODULE_DEVELOPER_ENV_WARNINGS=0` under `web_environment` (in any of the files listed under [Strict mode](#strict-mode)), then run `ddev restart`; `--env-warnings` turns them back on for one run. A flag always beats the variable.

```yaml
web_environment:
  - MODULE_DEVELOPER_ENV_WARNINGS=0
```

With [`--fresh-current`](#a-fresh-current-build---fresh-current), the PHP, Drupal core and PHP_CodeSniffer lines are left out, and so is your site's database; the current build's is compared instead (`⚠  Database MariaDB 11.8 for the current build; CI uses MySQL 8 (…)`).

### A fresh current build (`--fresh-current`)

PHP Lint, PHPStan and PHPUnit are the checks whose results depend on the PHP and Drupal core versions, and PHP CodeSniffer's depend on the Coder and PHP_CodeSniffer versions Composer installs. `--fresh-current` runs those four against a build of CI's `current` variant instead of your site (see [CI variants](#ci-variants)). It's the codebase CI's `composer` job makes, with CI's PHP. The other checks stay on the site.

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
  ✓  PHP Lint (current build · 11.4.14 · PHP 8.3)
  ⚠  PHP CodeSniffer (current build · 11.4.14 · PHP 8.3)  (warning — allowed to fail by default, as in CI; --strict makes this ✗)
  ⚠  PHPStan (current build · 11.4.14 · PHP 8.3)  (warning — allowed to fail by default, as in CI; --strict makes this ✗)
  ✓  ESLint
  ✓  Stylelint
  ✓  CSpell
  ✓  PHPUnit (current build · 11.4.14 · PHP 8.3)
  -  PHPUnit FunctionalJavascript (current build)  (not run — 5 test classes need Selenium: 'ddev add-on get ddev/ddev-selenium-standalone-chrome && ddev restart'; see TROUBLESHOOTING.md)
```

They run as [`ddev variants run current <tool>`](#running-tools-against-a-build) does, with the usual allow_failure rules. PHPUnit uses the current build's own database (see [Build databases](#build-databases)), so the [environment warnings](#environment-warnings) compare that database with CI's.

- **A build that fails, or can't be made, makes all four `✗`**, whatever allow_failure says, and `ddev checks` exits 1. That includes a failed Composer step, the Drupal GitLab Templates being unavailable, a PHP version the web container doesn't have, and no module at the path. The reason is in the summary (`✗  PHPStan (current build)  (build failed — composer install failed)`), and the last lines of the build's output are printed. An earlier good build isn't removed when a new one can't start, but it isn't used either.
- `SKIP_COMPOSER_LINT`, `SKIP_PHPCS`, `SKIP_PHPSTAN`, `SKIP_PHPUNIT` and `OPT_IN_TEST_CURRENT: "0"` skip the same checks as without the flag. When all four are skipped, nothing is built. With `OPT_IN_TEST_CURRENT: "0"`, PHP Lint and PHP CodeSniffer still run on the build, as CI's `composer-lint` and `phpcs` jobs still run on its current build.
- PHPUnit is still skipped after a hard failure in an earlier check.
- Every test type runs against the build, Functional tests on [a server of its own](#the-builds-web-server). FunctionalJavascript tests need a browser too, so without the [Selenium add-on](TROUBLESHOOTING.md#functionaljavascript-tests-dont-run-against-a-build) they are left out, and one `-` line says how many; it counts as skipped.
- `--bonus` checks and the variant lines are unchanged.

Building needs the network the first time; later builds use Composer's cache. `--fresh-current` builds without asking; otherwise `ddev checks` builds only the variants you agree to at its [prompt](#stale-and-never-built-builds). To make it the default, set `MODULE_DEVELOPER_FRESH_CURRENT=1` under `web_environment` (in any of the files listed under [Strict mode](#strict-mode)), then run `ddev restart`. `--no-fresh-current` turns it off for one run; a flag always beats the variable.

```yaml
web_environment:
  - MODULE_DEVELOPER_FRESH_CURRENT=1
```


### Skipping checks

`ddev checks` also respects `SKIP_*` variables from `.gitlab-ci.yml`. A skipped check is shown as `-` in the summary and does not affect the exit status:

| Variable | Effect |
|---|---|
| `SKIP_COMPOSER_LINT: "1"` | Skips `parallel-lint` |
| `SKIP_PHPCS: "1"` | Skips `phpcs` |
| `SKIP_PHPSTAN: "1"` | Skips `phpstan` |
| `SKIP_ESLINT: "1"` | Skips `eslint` |
| `SKIP_STYLELINT: "1"` | Skips `stylelint` |
| `SKIP_CSPELL: "1"` | Skips `cspell` |
| `SKIP_PHPUNIT: "1"` | Skips `phpunit` |

`SKIP_PHPSTAN` and `SKIP_PHPUNIT` also skip the opted-in variants' jobs, and `OPT_IN_TEST_CURRENT: "0"` skips the site PHPStan and PHPUnit (see [Variants in `ddev checks`](#variants-in-ddev-checks)).


### PHPUnit prerequisites

`ddev phpunit` requires `drupal/core-dev` to be installed in your project. If it is not already present, add it with:

```sh
ddev composer require --dev drupal/core-dev -W
```

The `-W` flag (`--with-all-dependencies`) is needed to allow Composer to adjust the versions of shared packages (such as `sebastian/diff`) to satisfy `phpunit`'s constraints alongside those of `drupal/core`.

If your project has a `phpunit.xml` or `phpunit.xml.dist` in the project root, `ddev phpunit` uses it as-is. Without one, the command runs PHPUnit as Drupal GitLab CI's default `phpunit` job does, through core's `run-tests.sh`:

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

By default, `ddev phpunit` passes `--display-all-issues` to PHPUnit so that deprecations, notices, and warnings are shown inline rather than summarised. To suppress this output, set `PHPUNIT_DISPLAY_ALL_ISSUES=0` in `.ddev/config.yaml`:

```yaml
web_environment:
  - PHPUNIT_DISPLAY_ALL_ISSUES=0
```


## CI variants

Besides the "current" run, the Drupal GitLab Templates can test a module against other Drupal core and PHP versions, called variants. Each is switched on with an `OPT_IN_TEST_*` variable in `.gitlab-ci.yml`:

| Variant | Opt-in variable | Core | PHP |
| --- | --- | --- | --- |
| `current` | `OPT_IN_TEST_CURRENT` (on by default) | `CORE_STABLE` | `_TARGET_PHP` (`CORE_PHP_MIN`) |
| `max-php` | `OPT_IN_TEST_MAX_PHP` | `CORE_STABLE` | `CORE_PHP_MAX` |
| `previous-minor` | `OPT_IN_TEST_PREVIOUS_MINOR` | `CORE_PREVIOUS_MINOR` | `_TARGET_PHP` |
| `previous-major` | `OPT_IN_TEST_PREVIOUS_MAJOR` | `CORE_PREVIOUS_STABLE` | `CORE_PREVIOUS_PHP_MIN` |
| `next-minor` | `OPT_IN_TEST_NEXT_MINOR` | `CORE_NEXT_MINOR` (dev stability) | `_TARGET_PHP` |
| `next-major` | `OPT_IN_TEST_NEXT_MAJOR` | `CORE_MAJOR_DEVELOPMENT` (dev stability) | `CORE_NEXT_PHP_MIN` |

The templates also have a **Drupal CMS** job (`OPT_IN_TEST_DRUPAL_CMS`), which installs your module into a Drupal CMS site. It is listed and built like a variant, as `drupal-cms`, but runs no PHPStan or PHPUnit; see [The Drupal CMS job](#the-drupal-cms-job).

`ddev variants list` shows what CI would do with them for your module:

```sh
ddev variants list                              # the module in the current directory
ddev variants list web/modules/custom/mymodule  # or a given path
```

```
CI settings from: web/modules/custom/mymodule/.gitlab-ci.yml
Templates:        project/gitlab_templates @ default-ref (default)
Upstream files:   cached, downloaded 2026-12-08 14:02 UTC (3h ago)

VARIANT          OPTED IN  CORE           PHP   STABILITY  STATUS     INSTALLED      SIZE   AGE   NOTE
current          yes       ~11.0          8.3   -          not built  -              -      -
max-php          no        ~11.0          8.5   -          not built  -              -      -
previous-minor   no        ~11.3.0        8.3   -          not built  -              -      -
previous-major   no        ~10.0          8.1   -          not built  -              -      -     PHP 8.1 not in image
next-minor       yes       11.5.x-dev     8.3   dev        not built  -              -      -
next-major       no        main-dev       8.5   dev        not built  -              -      -
```

- **Versions are never built into the add-on.** The `CORE_*` and PHP values are edited by hand upstream, in the templates' `include.drupalci.hidden-variables.yml`, and move with every Drupal release. `ddev variants list` downloads that file and `include.drupalci.variables.yml` from [git.drupalcode.org](https://git.drupalcode.org/project/gitlab_templates) for the templates ref your project uses, then applies your `.gitlab-ci.yml` on top.
- **Templates ref.** As in a push or merge-request pipeline: the ref pinned on the templates `include:` (`ref: '1.17.1'`, or the ref in a `remote:` URL), else `default-ref`. An issue-fork `project:` on the include is used too. `_GITLAB_TEMPLATES_REF` and `_GITLAB_TEMPLATES_REPO` set in `.gitlab-ci.yml` are ignored, as they are in CI except in manual, scheduled and triggered pipelines; the output notes it when your file sets them.
- **Your overrides.** Top-level variables (for example `CORE_NEXT_MINOR`, `_TARGET_PHP`, `OPT_IN_TEST_*`) and `variables:` on a `composer (…)` job (for example `DRUPAL_CORE` or `PHP_VERSION` under `composer (next minor):`) are applied the way GitLab does: `$VAR` references are expanded, and a job's own variables beat top-level ones. That means a top-level `DRUPAL_CORE` doesn't change any variant, because every `composer` job sets its own; set it on the job instead.
- **NOTE column.** Why CI wouldn't run the variant even when you opt in (`CORE_PREVIOUS_MINOR is blank`, `CORE_PHP_MAX equals CORE_PHP_MIN`), or why it can't run here (`PHP 8.1 not in image`: the web container has no `php8.1`. Which PHP versions it has depends on your DDEV version).
- **STATUS, INSTALLED, SIZE, AGE** describe the variant's local build: `not built`, `fresh`, `stale` (NOTE says why), `failed` (NOTE says where) or `building`. See [Building variants](#building-variants).

### Building variants

`ddev variants build <variant>` builds a variant's codebase the way CI's `composer` job does, so you can inspect it and run parallel-lint, phpstan and phpunit against it, and phpcs against `current` (see [Running tools against a build](#running-tools-against-a-build)). Building is always explicit. `ddev checks` runs PHPStan and PHPUnit against the builds of the variants you opt into (see [Variants in `ddev checks`](#variants-in-ddev-checks)). It builds a variant only when you answer its prompt that way or pass `--stale-builds=rebuild`, and builds `current` with `--fresh-current`. No other command builds anything.

```sh
cd web/modules/custom/mymodule
ddev variants build next-minor          # or current, max-php, previous-minor, previous-major, next-major
ddev variants build next-minor --force  # rebuild even if the build is fresh
ddev variants list                      # status, installed core, size and age of each build
ddev variants shell next-minor          # a shell in the build
ddev variants copy next-minor web/core  # copy part of the build into the project
ddev variants clean next-minor          # remove one build (and its database)
ddev variants clean --all               # remove every variant's build for this module
ddev variants clean --everywhere        # remove every build of every module in the volume (keeps the upstream cache)
ddev variants clean --everywhere --everything  # empty the volume, upstream cache included
```

Every subcommand takes the module's path as its last argument (default: the current directory). The module is your module's git repository root when it has one, and otherwise the outermost directory with a `*.info.yml` or `recipe.yml`.

**Building needs the network.** It downloads the templates' `expand_composer_json.php` and `symlink_project.php` (cached like the other upstream files), runs `composer install`, and fetches Drupal core's source from GitHub. Composer uses the project's Composer cache (`/mnt/ddev-project-cache/composer`, shared with your site's own `composer` runs), so later builds are faster. A build of `current` takes about a minute on a warm cache.

**What a build does**, in the same order as CI's composer job, with the variant's core constraint, PHP (`php8.3 /usr/local/bin/composer …`), stability and your `.gitlab-ci.yml` settings (`_LENIENT_ALLOW_LIST`, `_COMPOSER_PATCHES_FILE`, `COMPOSER_EXTRA`, `_WEB_ROOT`, `PROJECT_NAME`, every `COMPOSER_*` variable):

1. Brings your module's top-level files into the build root as relative symlinks to the live source, so paths in your `composer.json` (autoload, patches, path repositories) resolve as in CI. `composer.json`, `composer.lock`, `.editorconfig`, `.gitattributes`, `recipes/` and `drush/` are copied instead, because Composer writes to them there. `vendor/` is never brought over. When the module is its own git repository, gitignored files are left out, as they are in a CI clone. A top-level `web/` directory fails the build, as it does in CI.
2. Runs `expand_composer_json.php`, installs the Lenient plugin when `_LENIENT_ALLOW_LIST` is set (into the build's own Composer home, not the container's), runs `composer install --prefer-dist`, and requires drush if it's missing (only a warning when that fails, as in CI).
3. Adds Drupal core's test files. CI installs core from source; since Drupal 12, dist packages leave the tests out. The build shallow-fetches the exact `drupal/core` commit in `composer.lock` and copies in only the files that are missing, so a patched core file keeps its patch. Known limits: a patch to a core test file isn't applied, and a file a patch deletes comes back.
4. Runs `symlink_project.php`, which links your module into `web/modules/custom/<name>` (`themes/custom` for a theme, `recipes/` for a recipe). The links are relative and point at the live source, so edits show up in the build straight away.

**Status.** `ddev variants list` shows each build's status:

```
VARIANT          OPTED IN  CORE           PHP   STABILITY  STATUS     INSTALLED      SIZE   AGE   NOTE
current          yes       ~11.0          8.3   -          fresh      11.4.14        343M   2h
max-php          yes       ~11.0          8.5   -          failed     -              44K    5m    composer install failed
previous-minor   no        ~11.3.0        8.3   -          not built  -              -      -
previous-major   no        ~10.0          8.1   -          failed     -              12K    5m    PHP 8.1 not in image: the web container has no php8.1
next-minor       yes       11.5.x-dev     8.3   dev        stale      11.5.0-dev     351M   3d    composer.json changed
next-major       no        main-dev       8.5   dev        not built  -              -      -
```

- **fresh**: built from the same inputs as now.
- **stale**: something that goes into the build changed since it was built. NOTE says what: your `composer.json`, `composer.lock` or patches file, the core constraint, PHP version, stability, `_LENIENT_ALLOW_LIST`, `COMPOSER_EXTRA`, `IGNORE_PROJECT_DRUPAL_CORE_VERSION`, `_COMPOSER_SYMLINK`, a `COMPOSER_*` variable, or the upstream `expand_composer_json.php` / `symlink_project.php`. The templates ref's name doesn't count, only what it changes: a branch that pins the templates by commit and one that uses `default-ref` share their builds when both name the same templates. A build of a `-dev` core (next minor's `11.5.x-dev`, next major's `main-dev`) also goes stale after `MODULE_DEVELOPER_DEV_BUILD_MAX_AGE` days (default 7), since its branch keeps moving: NOTE then says `-dev build is 9 days old (limit 7, MODULE_DEVELOPER_DEV_BUILD_MAX_AGE)`. Set it to `0` to turn this off, under `web_environment` (see [Strict mode](#strict-mode) for where), then `ddev restart`. A build of a released core goes stale only when its inputs change. `ddev variants build` rebuilds a stale build without `--force`. Your module's other files don't make a build stale, because the build links to them.
- **failed**: the last build failed. NOTE says where; the full output is in the build's `.module-developer/build.log`, and `ddev variants shell` opens the partial build. A variant that can't be built here (its PHP isn't in the image, or CI has no core version for it) is also `failed`, unless a good build already exists, which is then left alone.

`ddev variants build` exits 0 when the build succeeds or is already fresh, and 1 when it fails.

**Shell.** `ddev variants shell <variant>` opens a shell in the build root, with the variant's PHP as `php`, `vendor/bin` on `PATH` and the build's own `COMPOSER_HOME`. The module is in `web/modules/custom/<name>`. `exit` returns.

**Copy.** The build lives in the volume, which your IDE on the host can't see. `ddev variants copy <variant> <path>` copies `<path>` (relative to the build root, for example `web/core/lib` or `vendor/drupal`, or `.` for everything) into `.ddev/module-developer/variant-copies/<module>/<variant>/<path>`. The command creates that folder with a `.gitignore` that ignores everything in it. Links back to your module are rewritten so they resolve from the copy, on the host too. Copies are synced to the host like the rest of the project (by Mutagen, if you use it), so copying a whole build (several hundred MB) takes a while. Delete the folder when you're done.

**Where builds live.** `/var/lib/module-developer/<module>/<variant>/` in the module-developer volume (see below). There is one build per module and variant; switching branches makes it stale, and rebuilding replaces it.

### Running tools against a build

`ddev variants run <variant> <tool> [args]` runs `parallel-lint`, `phpstan` or `phpunit` against a variant's build, or `phpcs` against the current build: the build's own copy of the tool (the version CI's `composer.lock` would resolve), on the variant's PHP. `[args]` are what you would pass to `ddev <tool>`. The module is the first path in them, else the current directory.

```sh
cd web/modules/custom/mymodule
ddev variants run next-minor phpstan                   # analyse the module, as CI's "phpstan (next minor)" job does
ddev variants run next-minor phpstan analyse src       # a path in your module
ddev variants run max-php phpunit tests/src/Unit       # tests on CI's max PHP
ddev variants run current parallel-lint                # PHP syntax on CI's PHP
ddev variants run current phpcs                        # coding standards with CI's Coder and PHP_CodeSniffer
```

The exit code is the tool's. `run` never builds anything:

- A build that is **missing**, **failed** or **being built** is refused (exit 1), with the `ddev variants build` command to run.
- A **stale** build is used, after a warning that says why it's stale.

Paths you pass are translated into the build. A file or directory in your module, given relative, absolute, or as an absolute host path, becomes the same path in the build's `web/modules/custom/<name>`, whose entries link back to your files. With no path, the tool gets the module (or, from a subdirectory of it, that subdirectory). An entry you added at the top of your module since the build isn't linked into it until you rebuild.

How each tool runs:

- **phpstan** runs as CI's phpstan jobs do: from the module's folder in the build, as `php8.x vendor/bin/phpstan analyse <path> --autoload-file=<build>/vendor/autoload.php`. PHPStan finds your module's own `phpstan.neon`, `phpstan.neon.dist` or `phpstan.dist.neon` there. Without one, the add-on's copy of CI's default config is used, with your module's [baseline](#phpstan-baselines) when it has one. The site's root `phpstan.neon` doesn't apply, and nothing is added or switched off (see [PHPStan extensions your site has but CI doesn't](#phpstan-extensions-your-site-has-but-ci-doesnt)), because the build has only the extensions CI has.

  For **next major**, CI's `phpstan (next major)` and `phpunit (next major)` jobs first claim compatibility: in every `*.info.yml` of the module (submodules included), a `core_version_requirement` that doesn't already contain `^<next major>` becomes `core_version_requirement: ^<next major>` (`^12` today). The same happens here, on copies in the build. The links to those files (and to the directories on their way) are replaced with patched copies for the run and put back afterwards, also when phpstan fails or is interrupted, and a run that was killed is undone by the next one. Your files are never changed. The files it changed are listed before the tool's output.
- **phpunit** runs from the build root, with the build's `web/core/tests/bootstrap.php`. If your module has its own `phpunit.xml` or `phpunit.xml.dist`, a copy of it at the build root is used, so its relative paths resolve from there, as in CI. The copy is removed afterwards. Otherwise phpunit runs as CI's default job does, through `run-tests.sh`: with the build's core `phpunit.xml.dist` and its core version's deprecation flags (see [PHPUnit prerequisites](#phpunit-prerequisites)), and with your module's `.deprecation-ignore.txt`, if it has one, merged with core's at the build root, as CI merges them. Your site's `phpunit.xml`, `SIMPLETEST_DB` and `SIMPLETEST_BASE_URL` don't apply: tests use the build's own database (see [Build databases](#build-databases)) and its own [web server](#the-builds-web-server), and the first lines of output say which.

  For **next major**, phpunit also makes CI's second change: when `_LENIENT_ALLOW_LIST` is set and `_PHPUNIT_LENIENT_COMPATIBILITY` is `"1"` (its default), the projects on that list claim compatibility too, so they can be installed: every `*.info.yml` under the build's `web/` whose name starts with a listed project's name (`<project>[a-z_]*.info.yml`, so their submodules too), except under a `tests/` directory. Those files are the build's own (Composer installed them), so each is backed up, changed for the run and restored afterwards, in the same way.

  **Every test type** runs against a build: Unit, Kernel, Functional (on [the build's web server](#the-builds-web-server)) and, when a WebDriver answers, FunctionalJavascript. Without one, given a directory (the module, by default), phpunit leaves out its `tests/src/FunctionalJavascript` directories, including submodules', and prints how many test classes it left out. A test file, or a directory inside `tests/src/FunctionalJavascript`, runs as given. See [TROUBLESHOOTING.md](TROUBLESHOOTING.md#functionaljavascript-tests-dont-run-against-a-build).
- **phpcs** runs as CI's phpcs job does, for `current` only (CI has no phpcs job for the other variants): from the build root, as `php8.x vendor/bin/phpcs -s --basepath=<module folder> <path>`, with the build's own PHP_CodeSniffer and Coder, which can differ from your site's (the [environment warnings](#environment-warnings) say so). phpcs finds your module's own config at the build root; without one, CI's default standard is passed (see [PHP_CodeSniffer's standard](#php_codesniffers-standard)). Your project root's config doesn't apply. `_PHPCS_EXTRA` and `--report-width=120` are added as for `ddev phpcs`. `ddev phpcbf` always fixes your live files with your site's tools.
- **parallel-lint** runs the build's parallel-lint on the variant's PHP, with the same arguments as `ddev parallel-lint`. It checks your live files, not the build: parallel-lint doesn't follow symlinks, and the build's module folder is made of them. CI likewise runs it in a real clone of the module.

**Doing it by hand.** `run` sets two variables that `ddev parallel-lint`, `ddev phpcs`, `ddev phpstan` and `ddev phpunit` read. You can also set them yourself, for example under `web_environment` or with `ddev exec`:

| Variable | Default | Meaning |
|---|---|---|
| `MODULE_DEVELOPER_DRUPAL_ROOT` | the project root | The codebase to run against: a build directory, `/var/lib/module-developer/<module>/<variant>` (shown by `ddev variants list`). Unset, empty or the project root means the site, as before. Anything else must be a build; the same build states are refused, and the same warning given, as with `run`. |
| `MODULE_DEVELOPER_PHP` | the build's PHP; for the site, the tool's own | The PHP to run the tool with: a version (`8.3` runs `php8.3`), or a command or path. It isn't in the image: exit 1. `run` always uses the build's PHP. |

```sh
ddev exec 'cd web/modules/custom/mymodule && MODULE_DEVELOPER_DRUPAL_ROOT=/var/lib/module-developer/mymodule/next-minor bash /var/www/html/.ddev/commands/web/phpstan'
```

### The build's web server

CI's phpunit jobs serve the project with Apache at `http://localhost/web` (`SIMPLETEST_BASE_URL`), so Drupal's base path there is `/web/`. For each phpunit run against a build, the add-on starts PHP's built-in server instead, on the build's PHP (`php8.5` for max PHP, say, never your site's), from the build root, with the web root under `/web/` as in CI (`/<_WEB_ROOT>/`, for another web root). The first lines of output say where:

```
Serving the build at http://web:24817/web with PHP's built-in server (php8.3, 4 workers).
```

- **The port** is random, between 20000 and 29999. A port that is already taken (by another run: `ddev checks` and `ddev variants run` at once, or two modules) fails to bind, and another one is tried, so two runs never share a server.
- **The host** is `web`, the web container's name on your project's DDEV network, and the server listens on all interfaces, so the Selenium container reaches it at the same URL.
- **Workers.** `PHP_CLI_SERVER_WORKERS` (default 4) is how many requests it handles at once; a browser loads a page's files in parallel. Set it under `web_environment` to change it.
- **It stops when the run ends**, also when phpunit fails or the run is interrupted (Ctrl-C); when the run is killed outright, the kernel stops it. Its log (CI keeps Apache's) is left in the build, at `.module-developer/php-server.log`.
- **Output.** `BROWSERTEST_OUTPUT_DIRECTORY` is CI's, `web/sites/simpletest/browser_output` in the build, emptied at the start of each run. `ddev variants copy <variant> web/sites/simpletest/browser_output` copies it out to look at. The Selenium add-on's `BROWSERTEST_OUTPUT_BASE_URL` (your site's URL) doesn't apply.
- **FunctionalJavascript** tests run when the WebDriver in the web container's `MINK_DRIVER_ARGS_WEBDRIVER` (the [Selenium add-on](TROUBLESHOOTING.md#functionaljavascript-tests-dont-run-against-a-build) sets it) answers. The browser gets CI's options: your module's `MINK_DRIVER_ARGS_WEBDRIVER`, when its `.gitlab-ci.yml` sets one (on the variant's `phpunit (…)` job, `phpunit:`, or top-level), else CI's default (its legacy one for core 11.0 and earlier), sent to the local WebDriver's URL instead of CI's.

### Build databases

In CI, each phpunit job gets a fresh database container. Here, each build gets a database of its own on your project's DDEV database server, named `variant_<module>__<variant>` (`variant_mymodule__next_minor`; `current` too), so two modules' builds never share one. It is created the first time phpunit runs against the build, as the server's root user, and granted to the `db` user Drupal's tests connect as (`SIMPLETEST_DB=mysql://db:db@db/variant_mymodule__next_minor`). On PostgreSQL, `db` creates it itself (`pgsql://db:db@db/…`). Very long module names are shortened, with a hash to keep them apart.

- **The engine is your project's**, whatever CI uses: DDEV's default MariaDB where CI's default is MySQL 8. `ddev checks` names the difference under [`── Environment vs CI ──`](#environment-warnings).
- **`_TARGET_DB_TYPE: sqlite`** (top-level, or under `variables:` on the `phpunit` job or the variant's `phpunit (…)` job) uses SQLite inside the build instead, at CI's location, `web/sites/default/files/db.sqlite`.
- **Your `SIMPLETEST_DB`** is for your site only; it never reaches a build.
- **Functional tests** install a site into it with a table prefix of their own (with SQLite, a file of their own) and remove it afterwards, as in CI, so one run doesn't see another's. A test that is killed can leave its tables behind; `ddev variants clean <variant>` removes them with the database.
- **Removal.** A database stays between runs. `ddev variants clean <variant>` drops the module's database for that variant (also when there's no build left), `--all` the module's, and `--everywhere` (with or without `--everything`) every `variant_…__<variant>` database on the server, revoking their grants too. `ddev delete` removes them with the project's database.
- If the database can't be created (no `DDEV_DATABASE`, or the server can't be reached), the run uses SQLite in the build and warns. See [TROUBLESHOOTING.md](TROUBLESHOOTING.md#a-builds-tests-use-sqlite-instead-of-the-database-server).

### The Drupal CMS job

The templates include a `Drupal CMS` job from the Drupal CMS project's own `site-templates.ci.yml`. With `OPT_IN_TEST_DRUPAL_CMS: "1"`, it creates a `drupal/recommended-project`, requires your module (from its own directory, as a Composer path repository) together with a site template (`_DCMS_SITE_TEMPLATE_NAME`, default `drupal/drupal_cms_starter`, at `_DCMS_SITE_TEMPLATE_VERSION`, default `@stable`) and drush, installs the site template on SQLite, enables your module, serves the site and visits a few pages (`PAGES`, default `/` and `/user/login`). It fails when any step does, or when a page doesn't answer with a success status.

The add-on reproduces it as `drupal-cms`:

```sh
cd web/modules/custom/mymodule
ddev variants build drupal-cms   # the job's Composer steps, into the volume
ddev variants run drupal-cms     # install, enable, serve and visit the pages
ddev variants list               # its row: template, PHP, status
```

- **Your module needs a `composer.json` with a `name` and a `type`** (`drupal-module`, `drupal-theme` or `drupal-recipe`), because CI requires the package by its name and enables it by its type. Without them the build is refused before anything runs.
- **The build** runs the job's Composer steps with CI's PHP (`PHP_VERSION`, as for the current variant) and your `COMPOSER_*` settings: `create-project`, `repository add` for your module, `require`, then `install`. Your module's files are linked in, so edits show up without rebuilding. A build takes about 15 seconds on a warm Composer cache, and needs the network.
- **The run** starts from a clean `web/sites/default` each time, then runs `drush site:install` with the site template's recipe on SQLite, enables your module (`pm:enable`; `theme:install` for a theme; `drush recipe` for a recipe), starts `drush serve` on the build's PHP on a random port between 20000 and 29999, and visits each page:

  ```
  Visited / (HTTP 200)
  Visited /user/login (HTTP 200)
  ```

  It exits 0 when every step and page succeeds, and 1 otherwise. The server stops when the run ends, also when it fails or is interrupted. Its log is in the build, at `.module-developer/drush-serve.log`.
- **Settings.** `_DCMS_SITE_TEMPLATE_NAME`, `_DCMS_SITE_TEMPLATE_VERSION`, `PAGES` and `PHP_VERSION` are read from your `.gitlab-ci.yml` (top-level, or under `variables:` on the `Drupal CMS:` job), as CI reads them.
- **Stale.** The build goes stale when your `composer.json`, the files at the top of your module, the template, its version, PHP, or a `COMPOSER_*` setting changes. Because CI always installs the latest releases, a drupal-cms build also goes stale after `MODULE_DEVELOPER_DEV_BUILD_MAX_AGE` days (default 7), whatever it installed.
- **Which steps.** The add-on follows the job as written in Drupal CMS's `site-templates.ci.yml` 2.2.10, the version the templates include today. When the templates include a different version, `ddev variants list` and `ddev variants build` say so, because the job may then do something the add-on doesn't.
- `ddev variants shell drupal-cms` opens a shell in the Drupal project (`drupal/`), and `copy` and `clean` work as for any variant. The drupal-cms build has no database on the server (it uses SQLite), so `clean` drops none.

### Variants in `ddev checks`

`ddev checks` reads the same opt-ins and has a line for each CI job of each opted-in variant, after the site's own job of that tool. Previous minor has no phpstan job in CI, so it gets a PHPUnit line only. It builds a variant only when you ask it to at its prompt (see [Stale and never-built builds](#stale-and-never-built-builds)), or `current` with [`--fresh-current`](#a-fresh-current-build---fresh-current). You can also build them yourself with `ddev variants build`.

**PHPStan and PHPUnit run against built variants.** For a variant whose build is fresh, PHPStan and PHPUnit run against the build, exactly as [`ddev variants run <variant> phpstan`](#running-tools-against-a-build) and `… phpunit` do (next major's rewrites included; PHPUnit runs on the build's [own database](#build-databases) and [server](#the-builds-web-server)). The variant PHPStan runs come after the site's lint checks (CSpell, and the `--bonus` checks) and any builds you asked for, so the lint results come first; their lines in the summary still follow the site's PHPStan. The variant PHPUnit runs follow the site's PHPUnit. The label names the core version installed in the build:

```
  ⚠  PHPStan  (warning — allowed to fail by default, as in CI; --strict makes this ✗)
  ✗  PHPStan (max PHP · 11.4.14 · PHP 8.5)
  -  PHPStan (previous major · ~10.0 · PHP 8.1)  (PHP 8.1 not in image)
  ⚠  PHPStan (next minor · 11.5.0-dev · PHP 8.3)  (warning — allow_failure: true on the 'phpstan (next minor)' job)
  -  PHPStan (next major · main-dev · PHP 8.5)  (not built)
  ✓  ESLint
  …
  ✓  PHPUnit
  ⚠  PHPUnit (max PHP · 11.4.14 · PHP 8.5)  (warning — allowed to fail by default, as in CI)
  -  PHPUnit FunctionalJavascript (max PHP)  (not run — 5 test classes need Selenium: 'ddev add-on get ddev/ddev-selenium-standalone-chrome && ddev restart'; see TROUBLESHOOTING.md)
  ✓  PHPUnit (previous minor · 11.3.9 · PHP 8.3)
  -  PHPUnit FunctionalJavascript (previous minor)  (not run — 5 test classes need Selenium: 'ddev add-on get ddev/ddev-selenium-standalone-chrome && ddev restart'; see TROUBLESHOOTING.md)
  -  PHPUnit (previous major · ~10.0 · PHP 8.1)  (PHP 8.1 not in image)
  …
```

- A variant result counts like any other check, with CI's `allow_failure` for that job (see [Warnings and allow_failure](#warnings-and-allow_failure)). By default the variant PHPStan jobs are warnings, as in CI, and so are max PHP's, next minor's and next major's PHPUnit; previous minor's and previous major's PHPUnit fail hard. A `✗` makes `ddev checks` exit 1. A variant PHPStan `✗`, like any hard failure, skips the site's PHPUnit.
- Like the site's PHPUnit, the variant PHPUnit jobs are skipped after a hard failure in an earlier check, the site's PHPUnit included (`-  PHPUnit (next minor · …)  (skipped — preceding checks failed)`). CI has no such rule: there, each runs once its composer job has. One variant's PHPUnit failing doesn't skip another's.
- Every test type runs against a build, Functional tests on [its own server](#the-builds-web-server). Without a WebDriver, FunctionalJavascript tests don't, and after each variant's PHPUnit one `-` line says how many test classes weren't run, as for [`--fresh-current`](#a-fresh-current-build---fresh-current).
- A stale or missing build is used only as you answer at the prompt (below). A failed build, or one being built, isn't used. Its line is a `-` that says so, for example `(build failed — composer install failed; see 'ddev variants list')`.
- A variant CI wouldn't run says why: `(not run in CI — CORE_PREVIOUS_MINOR is blank)`, `(not run in CI — CORE_PHP_MAX equals CORE_PHP_MIN (8.3))`. `SKIP_PHPSTAN` and `SKIP_PHPUNIT` skip the variant jobs too, as they do in CI. A variant that can't run here (`(PHP 8.1 not in image)`) says so.
- **`-` lines never change the exit code**, and they aren't counted in the `Result:` line. That includes when the versions can't be downloaded.
- With nothing opted in, `ddev checks` prints nothing extra.
- Offline, the cached versions are used, and one `CI variant versions: OFFLINE, using the cache from …` line under the header says so. With nothing cached either, the opted-in variants are listed without versions (`versions unknown`), followed by one `-  CI variants  (unknown — …)` line. Downloads from `ddev checks` give up after 2 seconds without a connection, so an offline run isn't held up.

**The Drupal CMS job** gets the last line of the summary when your `.gitlab-ci.yml` opts into it (or with `--variants=drupal-cms`), and runs as `ddev variants run drupal-cms` does:

```
  ✓  Drupal CMS (drupal_cms_starter 2.2.10 · Drupal 11.4.14 · PHP 8.3)
```

- **allow_failure.** On drupal.org, the job runs on its own in a merge request only when `_AUTORUN_DRUPAL_CMS` is `all` or ends in `mr`; otherwise it is a manual job, which GitLab allows to fail. `ddev checks` does the same: with the default (`none`), a failure is a warning, `(warning — allowed to fail: CI's job is manual, _AUTORUN_DRUPAL_CMS is "none")`. With `all` or `mr`, it fails hard unless `allow_failure: true` is set on the `Drupal CMS:` job. `--strict` doesn't change it.
- **A failed build counts.** When the build failed in one of the job's Composer steps (a module that can't be required alongside the site template, say), that is the job failing, so the line is a `⚠` or `✗` by the rule above, with the reason: `(build failed — composer require failed: …; 'ddev variants build drupal-cms' retries it)`. Once you change your `composer.json` (or the build ages), the failed build reads as stale, and the prompt offers to rebuild it. A build that was refused before Composer ran (no `name` or `type`, PHP not in the image) is a `-` line.
- Like the variant PHPUnit runs, it is skipped after a hard failure in an earlier check, and the stale and never-built prompt covers it.

**Choosing variants.**

```sh
ddev checks --no-variants                   # list the variant jobs, but run none
ddev checks --variants=next-minor,max-php   # also run these, if built, even if not opted in
ddev checks --variants=drupal-cms           # also run the Drupal CMS job
```

- `--no-variants` lists every variant job as `(not run — --no-variants)`.
- `--variants=a,b` also runs the named variants that the `.gitlab-ci.yml` doesn't opt into, when they're built. A line under the header names them, since CI doesn't run them. A named variant runs even when CI would skip it because `CORE_PHP_MAX` equals `CORE_PHP_MIN`. The names are those of `ddev variants list`. An unknown name, or `current` (use `--fresh-current`), exits 2.
- `MODULE_DEVELOPER_VARIANTS` sets the default under `web_environment` (in any of the files listed under [Strict mode](#strict-mode)), then `ddev restart`: `1` (the default) runs the opted-in variants, `0` is `--no-variants`, and a list such as `next-minor,max-php` is `--variants=next-minor,max-php`. A flag always beats the variable, so `--variants` alone runs only the opted-in variants.

**Stale and never-built builds.** Before the first check, `ddev checks` lists the variants it would run whose build is stale (with the reason) or has never been built, and asks:

```
── CI variant builds ─────────────────────────────────────────────
Stale builds:
  next minor  (-dev build is 9 days old (limit 7, MODULE_DEVELOPER_DEV_BUILD_MAX_AGE))
  next major  (composer.json changed)
[R]ebuild and run (default) / [u]se stale / [s]kip: 
Never built:
  max PHP · ~11.0 · PHP 8.5
Build and run them? [y/N]: 
Variant builds after the lint checks: next minor, next major
```

- One answer covers all the stale builds. **Rebuild** (Enter, `r`) rebuilds them, then runs them. **Use stale** (`u`) runs the stale builds as they are; their results are labelled `(stale build)`, as in `⚠  PHPStan (next minor · 11.5.0-dev · PHP 8.3) (stale build)  (warning — …)`, and count like any other result, with CI's `allow_failure` for the job. **Skip** (`s`) lists them as `-` lines: `(stale build — composer.json changed; skipped — as answered)`.
- Never-built variants get their own question, which defaults to **No**. `y` builds them, then runs them. Otherwise they stay `(not built)`.
- Builds happen after the site's lint checks, so you see those results first. A build prints one summary line, and its Composer output goes to its `build.log`, as with [`--fresh-current`](#a-fresh-current-build---fresh-current). A build that fails is a `-` line with the reason (`(build failed — …)`), which doesn't change the exit code.
- Only variants with a PHPStan or PHPUnit job `ddev checks` would run are listed. So the list leaves out variants that `SKIP_PHPSTAN` and `SKIP_PHPUNIT` together, or a reason in their line, stop; failed builds; and everything under `--no-variants`. Previous minor, which has only a PHPUnit job, is listed. `--variants=a,b` adds the named variants.
- **Without a terminal** (in a script, a git hook, or with the output piped, as in `ddev checks | tee checks.log`), nothing is asked and stale builds are skipped: `(stale build — …; skipped — no terminal to ask on; --stale-builds=rebuild or --stale-builds=use runs it)`.

`--stale-builds=prompt|rebuild|use|skip` answers the stale-build question for one run without asking: `rebuild`, `use` or `skip`, or `prompt` (the default) to ask. It never builds a never-built variant; only `y` at the prompt, or `ddev variants build`, does that. To change the default, set `MODULE_DEVELOPER_STALE_BUILDS` under `web_environment` (see [Strict mode](#strict-mode) for where), then `ddev restart`. A flag always beats the variable. An unknown value exits 2 for the flag; for the variable it is reported and `prompt` is used. `--no-variants` beats both: nothing is asked or built.

```sh
ddev checks --stale-builds=rebuild   # rebuild stale builds without asking
ddev checks --stale-builds=use       # run stale builds as they are
```

**Opting out of current.** `OPT_IN_TEST_CURRENT: "0"` (CI's rule treats any value other than `"1"` the same) turns off CI's current `phpstan` and `phpunit` jobs. `ddev checks` then skips the site PHPStan and PHPUnit too:

```
  -  PHPStan  (skipped — opted out of current, OPT_IN_TEST_CURRENT is "0")
  -  PHPUnit  (skipped — opted out of current, OPT_IN_TEST_CURRENT is "0")
```

The lint jobs (PHP Lint, PHP CodeSniffer, ESLint, Stylelint, CSpell) keep running, as they do in CI. These two are ordinary skipped checks: they count as skipped and don't change the exit code.

### Upstream cache and offline use

The downloaded files are cached for 24 hours. Set `MODULE_DEVELOPER_UPSTREAM_CACHE_TTL` (in hours) under `web_environment` to change that, then `ddev restart`. `0` downloads on every run.

```yaml
web_environment:
  - MODULE_DEVELOPER_UPSTREAM_CACHE_TTL=6
```

When the download fails (no network, or git.drupalcode.org is down), the cache is used whatever its age, and the `Upstream files:` line says `OFFLINE, using the cache from …`. With nothing cached, the versions show as `?` and every status as `unknown`. A ref that doesn't exist is reported as `DOWNLOAD FAILED` rather than offline.

### The module-developer volume

The cache and the variant builds live in a Docker volume named `<project>-module-developer`, mounted in the web container at `/var/lib/module-developer`. It isn't in your project directory, so nothing in it is synced to the host (no Mutagen traffic) or seen by git, and it survives `ddev restart`.

- `ddev delete` removes it along with the project.
- `ddev add-on remove module-developer` removes it when the project is stopped. While the project is running, its web container still holds the volume, and Docker won't remove it. In a terminal, removal then asks whether to **stop** the project now and remove the volume, **retry** (after you've stopped it yourself), or **leave** it (the default). Without a terminal (CI, scripts) it is left. A volume that's left is not removed by `ddev restart`; remove it afterwards with:
  ```sh
  docker volume rm <project>-module-developer
  ```


## Configuration

Each command follows a three-level priority for its configuration:

1. **Project config** — if a config file exists in your project root (e.g. `phpcs.xml`, `phpstan.neon`, `.stylelintrc.json`), it is used as-is.
2. **Drupal core config** — for `eslint` and `stylelint`, if `core/node_modules` is installed, the command uses `core/.eslintrc.passing.json` and `core/.stylelintrc.json` respectively — the same files used in the GitLab CI pipeline.
3. **Bundled defaults** — if neither of the above is found, the add-on's own default configs in `.ddev/module-developer/config/` are used. These match the [Drupal GitLab Templates](https://www.drupal.org/project/gitlab_templates) defaults.

### Overriding a tool's configuration

Place a config file in your project root to override the bundled default for any tool:

| Tool           | Config file(s)                                                                              |
| -------------- | ------------------------------------------------------------------------------------------- |
| phpcs / phpcbf | `phpcs.xml` or `phpcs.xml.dist` (your module's own comes first; see [PHP_CodeSniffer's standard](#php_codesniffers-standard)) |
| phpstan        | `phpstan.neon` or `phpstan.neon.dist`                                                       |
| rector         | `rector.php` or `rector.php.dist`                                                           |
| stylelint      | `.stylelintrc.json` (or any [supported format](https://stylelint.io/user-guide/configure/)) |
| eslint         | `.eslintrc.json` (or any [supported format](https://eslint.org/docs/latest/use/configure/)) |
| cspell         | `.cspell.json`                                                                              |

### PHP_CodeSniffer's standard

CI's phpcs job uses your module's own `.phpcs.xml`, `phpcs.xml`, `.phpcs.xml.dist` or `phpcs.xml.dist`, else the [GitLab Templates default](https://git.drupalcode.org/project/gitlab_templates/-/blob/main/assets/phpcs.xml.dist), which enforces the `Drupal` standard only. `ddev phpcs` and `ddev phpcbf` pick the standard in this order and pass it with `--standard`:

1. your module's own config, at the module's root (its git repository's top level, or its outermost directory with a `*.info.yml`), as in CI;
2. a config in your project root, which CI doesn't see, so a site-wide standard keeps working;
3. the templates' `assets/phpcs.xml.dist` for your templates ref, downloaded and cached like the CI variant versions;
4. offline with nothing cached, the add-on's copy of it, with a note.

Nothing is written into your project. Earlier versions downloaded the default into your project root as `phpcs.xml.dist`; if that file is still there and you didn't add it yourself, delete it, or it is used as your project's config (step 2). A `--standard` you pass yourself is used as it is.

`_PHPCS_EXTRA` in your `.gitlab-ci.yml` (top-level or on the `phpcs:` job) is appended to phpcs's options, as in CI, followed by your own arguments. Like CI, phpcs gets `--report-width=120` unless `_PHPCS_EXTRA` sets a width.

### PHPStan's level and options

The bundled `phpstan.neon` runs at level 0, matching the GitLab Templates default. As in CI, `_PHPSTAN_LEVEL` in your `.gitlab-ci.yml` (top-level, on `phpstan:`, or on a variant's `phpstan (…)` job for its build) sets the level with `--level`, and `_PHPSTAN_EXTRA` adds options to `phpstan analyse`. Your own arguments come after them, so `ddev phpstan analyse --level=5` still wins. You can also raise the level in a `phpstan.neon`:

```neon
parameters:
  level: 2
```

### PHPStan and the Drupal extension

The Drupal GitLab CI Docker image pre-installs `mglaman/phpstan-drupal`, so the template's `phpstan.neon` does not reference it. In DDEV there is no such pre-built image, so when no project-level config is found the `phpstan` command automatically injects the extension. If you supply your own `phpstan.neon` and want the Drupal extension, add the includes explicitly:

```neon
includes:
  - /usr/local/composer/vendor/mglaman/phpstan-drupal/extension.neon
  - /usr/local/composer/vendor/mglaman/phpstan-drupal/rules.neon
```

### PHPStan baselines

When your module has no `phpstan.neon`, `phpstan.neon.dist` or `phpstan.dist.neon`, CI's phpstan job uses the templates' default config, which includes your module's baseline file, `phpstan-baseline.neon` (or the name set by `_PHPSTAN_BASELINE_FILENAME` in your `.gitlab-ci.yml`). `ddev phpstan` and the variant runs do the same: with the add-on's copy of that config, a baseline at the top of your module is included, so the errors it lists are ignored, as in CI.

If your module has its own `phpstan.neon`, it has to include its baseline itself, in CI and here alike:

```neon
includes:
  - phpstan-baseline.neon
```

### PHPStan extensions your site has but CI doesn't

If your site uses `phpstan/extension-installer`, every PHPStan extension in its `vendor/` directory loads automatically, whichever config file is used. The project that drupal.org CI builds for a module has only `drupal/core-dev`'s extensions, plus whatever the module's own `composer.json` requires. An extension your site installs for other work can therefore report errors that CI never reports. It can also fail `ddev checks`, which then skips PHPUnit.

Unless your project root has its own `phpstan.neon`, `ddev phpstan` switches off the rules of these extensions if your site has them installed. That applies with the bundled config and with your module's own `phpstan.neon` (`.neon.dist`, `.dist.neon`), since CI runs the module's config without them:

| Extension | What is switched off |
| --- | --- |
| `phpstan/phpstan-strict-rules` | Every rule (`strictRules.allRules` and each individual toggle). Also the core PHPStan settings it changes, such as `checkFunctionNameCase`, which go back to PHPStan's defaults. |
| `shipmonk/dead-code-detector` | Every detector under `shipmonkDeadCode.detect` that the installed version has. Before 0.13 there is no `detect` setting, so its `shipmonk.deadMethod` and `shipmonk.deadConstant` errors are ignored instead. |

Nothing changes when:

- the extension isn't installed;
- your site excludes it through `extra.phpstan/extension-installer.ignore`;
- the module itself requires it in `composer.json` (`require` or `require-dev`), because CI installs it too in that case.

Other extensions are left alone:

- `phpstan-deprecation-rules` and `phpstan-phpunit` also run in CI.
- `jangregor/phpstan-prophecy` only adds type information.
- `phpat/phpat` does nothing until you configure architecture tests.

A `phpstan.neon` in your project root is used as it is, and these extensions are not switched off: that config decides what runs. With a module's own config, the switch-off goes in a temporary config that includes the module's config first. Relative paths in it (`excludePaths`, a baseline include) still resolve from the module, and with nothing to switch off it is passed to PHPStan unchanged.

### Stylelint and CI

Two differences from CI's `stylelint` job are known, and kept:

- **Which files.** CI runs `stylelint ./**/*.css` from the module's folder, unquoted, in a shell without `globstar`. There `**` matches like `*`, so CI checks only CSS files exactly one directory down (`css/*.css`), and misses CSS at the module's top level and further down (a submodule's `modules/foo/css/*.css`, say). If nothing matches, stylelint gets the pattern itself and does search every directory. `ddev stylelint` and `ddev checks` pass the pattern quoted, so stylelint always searches every directory. They can therefore report problems in files CI never checks. Checking them is deliberate: they ship with the module.
- **Which rules.** Without core's JavaScript dependencies (`ddev core-js-install`), the bundled fallback config runs the latest `stylelint-config-standard`. CI runs the version core's `yarn.lock` pins, with core's `.stylelintrc.json`. Newer rules such as `selector-no-invalid` can fail locally where CI passes. Run `ddev core-js-install` to use core's.

### Ignoring files

Most tools support an ignore file in the project root:

- phpcs: `<exclude-pattern>` entries in your `phpcs.xml`
- stylelint: `.stylelintignore`
- eslint: `.eslintignore`
- cspell: `ignorePaths` in `.cspell.json`

### Accepting cspell words into the project dictionary

`cspell` has no native autofix — there's nothing in your source files to
rewrite for a spelling issue. `ddev cspell --accept-words` does **not** fix
anything; it collects every word CSpell doesn't currently recognize and
appends any not already present to the project dictionary
(`.cspell-project-words.txt` by default, or whatever `_CSPELL_DICTIONARY` is
set to in `.gitlab-ci.yml`), in the directory you ran the command from. The
file is deduplicated and sorted alphabetically after each run, and is created
if it doesn't already exist.

```sh
ddev cspell --accept-words
ddev cspell --accept-words web/modules/custom/mymodule
```

Because it accepts every flagged word indiscriminately — including genuine
typos — always review the resulting diff to `.cspell-project-words.txt`
before committing. It is intended for triaging a large initial backlog of
false positives, not as a substitute for fixing real misspellings. For this
reason it is **not** included in `ddev checks-fixes`.


## Automatically fix coding standard violations

`ddev checks-fixes` runs all three auto-fixers in sequence and prints a summary — the quickest way to clean up a module before running `ddev checks`:

```sh
ddev checks-fixes
ddev checks-fixes web/modules/custom/mymodule
```

The individual fixers can also be run directly:

```sh
ddev phpcbf web/modules/custom/mymodule
ddev stylelint --fix
ddev stylelint --fix 'web/modules/custom/mymodule/**/*.css'
ddev eslint --fix
ddev eslint --fix web/modules/custom/mymodule/js
```

Set up a pre-commit hook that runs `phpcbf` before every commit:

1. Create `.git/hooks/pre-commit` if it does not already exist.
2. Add the following:

```bash
#!/usr/bin/env bash
ddev phpcbf -q
```

3. Make it executable: `chmod +x .git/hooks/pre-commit`.


## Troubleshooting

**"Error: unknown command"**

Commands are only available when the DDEV project type is `drupal`. Confirm the type in `.ddev/config.yaml`:

```yaml
type: drupal
```

> [!TIP]
> Run `ddev restart` after editing `.ddev/config.yaml`.

**ESLint or Stylelint reports missing plugin errors**

The bundled fallback configs use globally installed plugins. If you are pointing ESLint or Stylelint at a custom config that references plugins not installed globally, either install those plugins inside the container or add them to your project's `package.json` and run `yarn install` / `npm install`.

**Updating the add-on doesn't seem to take effect**

`ddev add-on get` will not overwrite a project file that lacks the `#ddev-generated` marker, since that's how it tells apart its own generated files from ones you've customized. If a file was ever installed by a version of this add-on before that marker was added to it (this happened historically for `.eslintrc.json` and `.prettierrc.json`), later updates to that file will silently be skipped forever, even though every other file updates normally. `ddev add-on get` reports this case explicitly:

```
NOT overwriting .ddev/module-developer/config/.eslintrc.json. The #ddev-generated signature was not found in the file, so it will not be overwritten.
```

If you see this message, remove the affected file and reinstall so it gets rebuilt with the marker in place, then rebuild the container:

```sh
rm .ddev/module-developer/config/.eslintrc.json
ddev add-on get mandclu/ddev-module-developer
ddev restart
```

Once reinstalled, the file carries the marker and future updates apply automatically.

The add-on's image steps are now in `.ddev/web-build/Dockerfile.module-developer`. Older versions installed them as `.ddev/web-build/Dockerfile`, which `ddev add-on get` now moves out of the way (see [TROUBLESHOOTING.md](TROUBLESHOOTING.md#the-add-ons-old-web-builddockerfile)).

More problems specific to CI variants, such as a PHP version missing from the web container, FunctionalJavascript tests and the module-developer volume, are covered in [TROUBLESHOOTING.md](TROUBLESHOOTING.md).

**PHPStan cannot find Drupal classes**

Make sure `drupal_root` is set correctly. When using the bundled config the `phpstan` command sets this automatically from `$DDEV_DOCROOT`. If you supply your own `phpstan.neon`, add:

```neon
parameters:
  drupal:
    drupal_root: /var/www/html/web
```

Adjust the path to match your project's docroot.


## Contributing

Tests are written in [Bats](https://bats-core.readthedocs.io/en/stable/). Install the test helper submodules first:

```bash
git submodule update --init
```

Then run the tests from the project root:

```bash
./tests/bats/bin/bats ./tests
```

Tests are triggered automatically on every push and run nightly. Contributions and bug reports are welcome.


## Credits

Contributed and maintained by Martin Anderson-Clutz ([@mandclu](https://github.com/mandclu)).
