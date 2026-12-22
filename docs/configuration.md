# Configuration

The commands take their settings from four places:

- **flags** on the command line, for one run (`ddev checks --strict`);
- **environment variables** under `web_environment` in DDEV's config, for every run;
- **your `.gitlab-ci.yml`**, the same variables CI reads (`SKIP_PHPCS`, `_PHPSTAN_LEVEL`, `OPT_IN_TEST_NEXT_MINOR`, …);
- **config files** for each tool (`phpcs.xml`, `phpstan.neon`, …).

This page lists every setting, then explains which one wins when more than one applies: see [Precedence](#precedence).

## Where settings go

Set an environment variable under `web_environment`, then run `ddev restart`:

```yaml
web_environment:
  - MODULE_DEVELOPER_STRICT=1
```

Which file you put it in decides who it applies to:

- `.ddev/config.yaml`: everyone working on the project (it's usually committed);
- `.ddev/config.local.yaml`: just you, on this project (DDEV gitignores it);
- `~/.ddev/global_config.yaml`: just you, on every project.

A flag always beats the variable for the run you pass it on. Settings in your `.gitlab-ci.yml` are read from the file on every run, so they need no restart.

## Settings reference

### Flags and environment variables

| Setting | Flag | Environment variable | Default | See |
| --- | --- | --- | --- | --- |
| Bonus checks (PHP Mess Detector, PHP Compatibility) | `--bonus` | none | off | [Bonus checks](checks.md#bonus-checks) |
| Strict mode: failures CI allows by default fail hard | `--strict`, `--no-strict` | `MODULE_DEVELOPER_STRICT` (`1` turns it on) | off | [Strict mode](checks.md#strict-mode) |
| Environment warnings (`checks`, `checks-fixes`, and the tools run on their own from a terminal) | `--env-warnings`, `--no-env-warnings` (`checks`, `checks-fixes`) | `MODULE_DEVELOPER_ENV_WARNINGS` (`0` turns them off) | on | [Environment warnings](checks.md#environment-warnings) |
| Run four checks against a CI-style current build | `--fresh-current`, `--no-fresh-current` | `MODULE_DEVELOPER_FRESH_CURRENT` (`1` turns it on) | off | [A fresh current build](checks.md#a-fresh-current-build---fresh-current) |
| Which CI variants `ddev checks` runs | `--variants`, `--variants=a,b`, `--no-variants` | `MODULE_DEVELOPER_VARIANTS` (`1`, `0`, or a list such as `next-minor,max-php`) | `1`: the opted-in variants | [Variants in `ddev checks`](variants.md#variants-in-ddev-checks) |
| What `ddev checks` does with stale builds | `--stale-builds=prompt\|rebuild\|use\|skip` | `MODULE_DEVELOPER_STALE_BUILDS` | `prompt` (`skip` without a terminal) | [Variants in `ddev checks`](variants.md#variants-in-ddev-checks) |
| Days before a `-dev` (or drupal-cms) build goes stale | none | `MODULE_DEVELOPER_DEV_BUILD_MAX_AGE` (`0` turns it off) | `7` | [Building variants](variants.md#building-variants) |
| Hours the downloaded Drupal GitLab Templates files are kept | none | `MODULE_DEVELOPER_UPSTREAM_CACHE_TTL` (`0` downloads every time) | `24` | [Upstream cache and offline use](variants.md#upstream-cache-and-offline-use) |
| Run `parallel-lint`, `phpcs`, `phpstan` or `phpunit` against a build | none (`ddev variants run` sets it) | `MODULE_DEVELOPER_DRUPAL_ROOT` | the project root | [Running tools against a build](variants.md#running-tools-against-a-build) |
| The PHP those tools run on | none (`ddev variants run` sets it) | `MODULE_DEVELOPER_PHP` (`8.3`, or a command or path) | the build's PHP; for the site, the tool's own | [Running tools against a build](variants.md#running-tools-against-a-build) |
| `ddev phpunit`'s `--display-all-issues` | none | `PHPUNIT_DISPLAY_ALL_ISSUES` (`0` turns it off) | on | [PHPUnit prerequisites](checks.md#phpunit-prerequisites) |
| Your site's test URL, database and browser output | none | `SIMPLETEST_BASE_URL`, `SIMPLETEST_DB`, `BROWSERTEST_OUTPUT_DIRECTORY` | DDEV's URL, `mysql://db:db@db/db`, `web/sites/simpletest/browser_output` | [PHPUnit prerequisites](checks.md#phpunit-prerequisites) |
| Requests a build's web server handles at once | none | `PHP_CLI_SERVER_WORKERS` | `4`, or the `run-tests.sh` concurrency when that is higher | [The build's web server](variants.md#the-builds-web-server) |
| APCu in PHPUnit's own process, as CI's PHP image has it (`apc.enable_cli=1`) | none | `MODULE_DEVELOPER_PHPUNIT_APCU` (`0` turns it off) | on, when the PHP has the APCu extension | [APCu in PHPUnit](checks.md#apcu-in-phpunit) |
| Test classes `run-tests.sh` runs at once against a build | none | `MODULE_DEVELOPER_RUNTESTS_CONCURRENCY` (a whole number above 0) | `4` (CI's `_CONCURRENCY_THREADS` when that is lower) | [Running tools against a build](variants.md#running-tools-against-a-build) |

`MODULE_DEVELOPER_STRICT` and `MODULE_DEVELOPER_FRESH_CURRENT` are on only when they are exactly `1`, and `MODULE_DEVELOPER_ENV_WARNINGS` and `MODULE_DEVELOPER_PHPUNIT_APCU` are off only when they are exactly `0`. An unknown `--stale-builds` value exits 2; an unknown `MODULE_DEVELOPER_STALE_BUILDS` value is reported, and `prompt` is used.

### `.gitlab-ci.yml` variables

These are the Drupal GitLab Templates' own variables, so setting one changes CI and the local commands alike. For which job's `variables:` count, and what happens when the file doesn't set one, see [Precedence](#a-gitlab-ciyml-variables-value).

**Which checks run, and how failures count** (`ddev checks`):

| Variables | Effect | See |
| --- | --- | --- |
| `SKIP_COMPOSER_LINT`, `SKIP_PHPCS`, `SKIP_PHPSTAN`, `SKIP_ESLINT`, `SKIP_STYLELINT`, `SKIP_TWIG_CS_FIXER`, `SKIP_CSPELL`, `SKIP_PHPUNIT` | `"1"` skips the check (and the variants' jobs, for phpstan and phpunit) | [Skipping checks](checks.md#skipping-checks) |
| `_ALL_VALIDATE_ALLOW_FAILURE`, `_COMPOSER_LINT_ALLOW_FAILURE`, `_PHPCS_ALLOW_FAILURE`, `_PHPSTAN_ALLOW_FAILURE`, `_ESLINT_ALLOW_FAILURE`, `_STYLELINT_ALLOW_FAILURE`, `_TWIG_CS_FIXER_ALLOW_FAILURE`, `_CSPELL_ALLOW_FAILURE` | `"1"` makes failures warnings, `"0"` hard failures | [Warnings and allow_failure](checks.md#warnings-and-allow_failure) |
| `allow_failure:` on a job (`phpcs:`, `phpunit (next minor):`, `Drupal CMS:`, …) | `true` or `false` for that job | [Warnings and allow_failure](checks.md#warnings-and-allow_failure) |
| `_PHPUNIT_ALLOW_FAILURE` | deprecated; not a CI variable | [Warnings and allow_failure](checks.md#warnings-and-allow_failure) |

**Tool options:**

| Variables | Command | See |
| --- | --- | --- |
| `_PHPCS_EXTRA` | `phpcs` | [PHP_CodeSniffer's standard](#php_codesniffers-standard) |
| `_PHPSTAN_LEVEL`, `_PHPSTAN_EXTRA` | `phpstan` | [PHPStan's level and options](#phpstans-level-and-options) |
| `_PHPSTAN_BASELINE_FILENAME` | `phpstan` | [PHPStan baselines](#phpstan-baselines) |
| `_PARALLEL_LINT_EXTRA` | `parallel-lint` | |
| `_ESLINT_EXTRA` (default `--quiet`) | `eslint` | |
| `_STYLELINT_EXTRA` | `stylelint` | |
| `_CSPELL_WORDS`, `_CSPELL_FLAGWORDS`, `_CSPELL_MINWORDLENGTH`, `_CSPELL_IGNORE_PATHS`, `_CSPELL_IGNORE_STANDARD_FILES`, `_CSPELL_DICTIONARY`, `_CSPELL_EXTRA`, `_CSPELL_SHOW_PROGRESS` | `cspell` | [Accepting cspell words](#accepting-cspell-words-into-the-project-dictionary) |
| `SYMFONY_DEPRECATIONS_HELPER`, `DRUPAL_DEPRECATION_FILTER_CONFIG`, `PHPUNIT_FAIL_ON_PHPUNIT_DEPRECATION` | `phpunit` | [PHPUnit prerequisites](checks.md#phpunit-prerequisites) |
| `_PHPUNIT_TESTGROUPS` (default `--all`), `_PHPUNIT_CONCURRENT` (default `1`), `_PHPUNIT_EXTRA`, `_RUNTESTS_EXTRA`, `_CONCURRENCY_THREADS` (default `8`; builds only, at most `MODULE_DEVELOPER_RUNTESTS_CONCURRENCY`) | `phpunit` | [Which tests PHPUnit runs](checks.md#which-tests-phpunit-runs) |

**CI variants and builds:**

| Variables | Effect | See |
| --- | --- | --- |
| `OPT_IN_TEST_CURRENT`, `OPT_IN_TEST_MAX_PHP`, `OPT_IN_TEST_PREVIOUS_MINOR`, `OPT_IN_TEST_PREVIOUS_MAJOR`, `OPT_IN_TEST_NEXT_MINOR`, `OPT_IN_TEST_NEXT_MAJOR`, `OPT_IN_TEST_DRUPAL_CMS` | which variants CI runs, and so `ddev checks`; the defaults are the templates' (current on; next minor on while it has a beta or release candidate; the rest off) | [CI variants](variants.md#ci-variants-and-builds) |
| `CORE_STABLE`, `CORE_PREVIOUS_MINOR`, `CORE_NEXT_MINOR`, …, `_TARGET_PHP`, `CORE_PHP_MAX`, …; `DRUPAL_CORE` and `PHP_VERSION` on a `composer (…)` job | the core and PHP versions each variant uses | [CI variants](variants.md#ci-variants-and-builds) |
| `_LENIENT_ALLOW_LIST`, `_COMPOSER_PATCHES_FILE`, `COMPOSER_EXTRA`, `_WEB_ROOT`, `PROJECT_NAME`, `PROJECT_TYPE`, `IGNORE_PROJECT_DRUPAL_CORE_VERSION`, `_COMPOSER_SYMLINK`, every `COMPOSER_*` variable | how a build is made, as in CI's `composer` job | [Building variants](variants.md#building-variants) |
| `_TARGET_DB_TYPE`, `_TARGET_DB_VERSION` | the database CI uses: compared in the environment warnings; `sqlite` makes a build use SQLite | [Build databases](variants.md#build-databases) |
| `_PHPUNIT_LENIENT_COMPATIBILITY` | next major's compatibility rewrite of `_LENIENT_ALLOW_LIST` projects | [Running tools against a build](variants.md#running-tools-against-a-build) |
| `MINK_DRIVER_ARGS_WEBDRIVER` | the browser options for FunctionalJavascript tests against a build | [The build's web server](variants.md#the-builds-web-server) |
| `_DCMS_SITE_TEMPLATE_NAME`, `_DCMS_SITE_TEMPLATE_VERSION`, `PAGES`, `_AUTORUN_DRUPAL_CMS` | the Drupal CMS job | [The Drupal CMS job](variants.md#the-drupal-cms-job) |
| `_DRUPAL_CMS_TAG`, `CMS_STABLE` | the Drupal CMS release whose test script the Drupal CMS job runs: `_DRUPAL_CMS_TAG` when set, else `CMS_STABLE` (templates' default `~2.0`: the latest stable, supported release matching it) | [The Drupal CMS job](variants.md#the-drupal-cms-job) |
| `_CURL_TEMPLATES_REF`, `_CURL_TEMPLATES_REPO` (top level) | where the templates' scripts and default configs come from (default `project/gitlab_templates` at `default-ref`); set the ref to your include's `ref:` when you pin it | [CI variants](variants.md#ci-variants-and-builds) |


## Precedence

When a setting can come from more than one place, these rules decide which one wins.

### Flags, variables and defaults

1. A flag on the command line (`--strict`, `--no-strict`).
2. The environment variable (`MODULE_DEVELOPER_STRICT`), set under `web_environment`.
3. The default.

`--variants` alone means "the opted-in variants": as a flag it beats a list in `MODULE_DEVELOPER_VARIANTS`. `--no-variants` (or `MODULE_DEVELOPER_VARIANTS=0`) beats `--stale-builds`, since nothing is then built or asked about.


### Which `.gitlab-ci.yml` is used

The commands read CI settings (`SKIP_*`, `_*_ALLOW_FAILURE`, `_*_EXTRA`, `_CSPELL_*`, the `OPT_IN_TEST_*` variants, …) from one `.gitlab-ci.yml`: the first one found walking up from the path you check, stopping at the project root. With no path, the walk starts from the directory you ran the command in.

So `ddev checks web/modules/custom/mymodule`, run from the project root, uses `web/modules/custom/mymodule/.gitlab-ci.yml` when the module has one, and the project root's `.gitlab-ci.yml` only when it doesn't. The two files are never combined. `ddev checks` prints the file it used (`CI settings from: …`) before the first check.

The file is read as YAML, so quoted values, trailing comments, the `NAME: {value: …, description: …}` form and GitLab's `!reference [...]` tags all work. Which `variables:` blocks count depends on the variable; see the next section. Variables set in the GitLab UI aren't visible locally. A file that isn't valid YAML is reported and ignored.

CI variants, builds and the tools run against a build (`ddev variants`, `--fresh-current`) read the `.gitlab-ci.yml` of the module's root instead: CI builds the module's repository, so a file further down doesn't apply to its builds. The two are the same unless a subdirectory of your module has a `.gitlab-ci.yml` of its own.

> **Behaviour change.** Earlier versions of `ddev checks` read only the project root's `.gitlab-ci.yml`. `cspell`, `eslint`, `parallel-lint` and `stylelint` read only the one in the current directory. Both now use the lookup above. If you relied on the root file while checking a module that has its own `.gitlab-ci.yml`, move those settings into the module's file.


### A `.gitlab-ci.yml` variable's value

Within that file, a variable's value depends on the command, because the Drupal GitLab Templates give some jobs variables of their own:

**`phpcs`, `phpstan` and `phpunit`'s settings** (`_PHPCS_EXTRA`, `_PHPSTAN_LEVEL`, `_PHPSTAN_EXTRA`, `_PHPSTAN_BASELINE_FILENAME`, `SYMFONY_DEPRECATIONS_HELPER`, `DRUPAL_DEPRECATION_FILTER_CONFIG`, `PHPUNIT_FAIL_ON_PHPUNIT_DEPRECATION`, `_PHPUNIT_TESTGROUPS`, `_PHPUNIT_CONCURRENT`, `_PHPUNIT_EXTRA`, `_RUNTESTS_EXTRA`), first match wins:

1. `variables:` on the variant's own job, when running against a build (`phpstan (next minor):`, `phpunit (max PHP version):`);
2. `variables:` on the tool's job (`phpcs:`, `phpstan:`, `phpunit:`);
3. the top-level `variables:`;
4. for the three phpunit deprecation settings only, the environment (`web_environment`), as a local override;
5. the Drupal GitLab Templates' default (downloaded and cached; for example `PHPUNIT_FAIL_ON_PHPUNIT_DEPRECATION: '0'`).

`$VAR` references in these values are expanded, as GitLab does. For all of these commands, a variable set to `''` in the file counts as set, as it does in CI: `_ESLINT_EXTRA: ''` turns off the default `--quiet`, so ESLint shows warnings. (The three phpunit settings are the exception: an empty value there falls through to the environment.)

**`eslint`, `stylelint`, `cspell` and `parallel-lint`** (`_ESLINT_EXTRA`, `_STYLELINT_EXTRA`, `_CSPELL_*`, `_PARALLEL_LINT_EXTRA`), first match wins:

1. `variables:` on the tool's job (`eslint:`, `stylelint:`, `cspell:`, and `composer-lint:` for `_PARALLEL_LINT_EXTRA`);
2. the top-level `variables:`;
3. the environment (`web_environment`), as a local override;
4. the Drupal GitLab Templates' default (for example `--quiet` for `_ESLINT_EXTRA`, `.cspell-project-words.txt` for `_CSPELL_DICTIONARY`).

`$VAR` references in these values are expanded, as GitLab does.

**The variant versions and build settings** (`CORE_*`, `_TARGET_PHP`, `DRUPAL_CORE`, `PHP_VERSION`, `_LENIENT_ALLOW_LIST`, …) are resolved as GitLab resolves them for each `composer (…)` job, lowest first:

1. the Drupal GitLab Templates' variables files;
2. the templates' own global variables (`PHP_VERSION: $_TARGET_PHP`, `DRUPAL_CORE: $CORE_STABLE`);
3. your top-level `variables:`;
4. the templates' `variables:` for that job (each `composer (…)` job sets its own `DRUPAL_CORE` and `PHP_VERSION`);
5. your `variables:` on that job (`composer (next minor):`).

So a top-level `DRUPAL_CORE` changes no variant: set it on the job. `$VAR` references are expanded and `$$` is a literal `$`. Variables set in the GitLab UI, or at instance level on drupal.org, aren't visible locally.

**`SKIP_*` and `_*_ALLOW_FAILURE`** (and `_ALL_VALIDATE_ALLOW_FAILURE`), first match wins: `variables:` on the variant's own job (`phpstan (next minor):`), then on the plain job it extends (`phpstan:`, `phpunit:`; `composer-lint:`, `phpcs:` and so on for the site's checks), then the top level, with `$VAR` references expanded and `''` counting as set. No environment step and no upstream default apply. `ddev checks` describes them in [Warnings and allow_failure](checks.md#warnings-and-allow_failure), which also gives the order in which a variable, `_ALL_VALIDATE_ALLOW_FAILURE`, a job's `allow_failure:` and the template default decide whether a failure is a warning.

### Which config file a tool uses

Each command follows a three-level priority for its configuration:

1. **Project config** — if a config file exists in your project root (e.g. `phpcs.xml`, `phpstan.neon`, `.stylelintrc.json`), it is used as-is.
2. **Drupal core config** — for `eslint` and `stylelint`, if `core/node_modules` is installed, the command uses `core/.eslintrc.passing.json` and `core/.stylelintrc.json` respectively — the same files used in the GitLab CI pipeline.
3. **Bundled defaults** — if neither of the above is found, the add-on's own default configs in `.ddev/module-developer/config/` are used. These match the [Drupal GitLab Templates](https://www.drupal.org/project/gitlab_templates) defaults.

Four cases differ:

- **twig-cs-fixer** uses Drupal core's `.twig-cs-fixer.php` unless you explicitly supply
  `-c file` or `--config=file` for standalone lint or fix. A local file never overrides
  core automatically. Both aggregate commands use core's configuration.

- **phpcs and phpcbf** use your module's own config first, then the project root's, then the templates' default. See [PHP_CodeSniffer's standard](#php_codesniffers-standard).
- **phpstan** uses a `phpstan.neon`, `phpstan.neon.dist` or `phpstan.dist.neon` in your project root as it is. Without one, it uses your module's own `phpstan.neon`, `phpstan.neon.dist` or `phpstan.dist.neon` when you run it from the module's directory, else the bundled config, with your module's [baseline](#phpstan-baselines). See also [PHPStan extensions your site has but CI doesn't](#phpstan-extensions-your-site-has-but-ci-doesnt).
- **Against a build** (`ddev variants run`, `--fresh-current`), only your module's own config counts, as in CI, then the bundled default; your project root's config never applies. See [Running tools against a build](variants.md#running-tools-against-a-build).


## Overriding a tool's configuration

Place a config file in your project root to override the bundled default for any tool:

| Tool           | Config file(s)                                                                              |
| -------------- | ------------------------------------------------------------------------------------------- |
| phpcs / phpcbf | `phpcs.xml` or `phpcs.xml.dist` (your module's own comes first; see [PHP_CodeSniffer's standard](#php_codesniffers-standard)) |
| phpstan        | `phpstan.neon` or `phpstan.neon.dist`                                                       |
| rector         | `rector.php` or `rector.php.dist`                                                           |
| stylelint      | `.stylelintrc.json` (or any [supported format](https://stylelint.io/user-guide/configure/)) |
| eslint         | `.eslintrc.json` (or any [supported format](https://eslint.org/docs/latest/use/configure/)) |
| cspell         | `.cspell.json`                                                                              |


## PHP_CodeSniffer's standard

CI's phpcs job uses your module's own `.phpcs.xml`, `phpcs.xml`, `.phpcs.xml.dist` or `phpcs.xml.dist`, else the [GitLab Templates default](https://git.drupalcode.org/project/gitlab_templates/-/blob/main/assets/phpcs.xml.dist), which enforces the `Drupal` standard only. `ddev phpcs` and `ddev phpcbf` pick the standard in this order and pass it with `--standard`:

1. your module's own config, at the module's root (its git repository's top level, or its outermost directory with a `*.info.yml`), as in CI;
2. a config in your project root, which CI doesn't see, so a site-wide standard keeps working;
3. the templates' `assets/phpcs.xml.dist` (from `_CURL_TEMPLATES_REF`, as CI fetches it; see [Templates ref](variants.md#ci-variants-and-builds)), downloaded and cached like the CI variant versions;
4. offline with nothing cached, the add-on's copy of it, with a note.

Nothing is written into your project. Earlier versions downloaded the default into your project root as `phpcs.xml.dist`; if that file is still there and you didn't add it yourself, delete it, or it is used as your project's config (step 2). A `--standard` you pass yourself is used as it is.

`_PHPCS_EXTRA` in your `.gitlab-ci.yml` (top-level or on the `phpcs:` job) is appended to phpcs's options, as in CI, followed by your own arguments. Like CI, phpcs gets `--report-width=120` unless `_PHPCS_EXTRA` sets a width.


## PHPStan's level and options

The bundled `phpstan.neon` runs at level 0, matching the GitLab Templates default. As in CI, `_PHPSTAN_LEVEL` in your `.gitlab-ci.yml` (top-level, on `phpstan:`, or on a variant's `phpstan (…)` job for its build) sets the level with `--level`, and `_PHPSTAN_EXTRA` adds options to `phpstan analyse`. Your own arguments come after them, so `ddev phpstan analyse --level=5` still wins. You can also raise the level in a `phpstan.neon`:

```neon
parameters:
  level: 2
```


## PHPStan and the Drupal extension

The Drupal GitLab CI Docker image pre-installs `mglaman/phpstan-drupal`, so the template's `phpstan.neon` does not reference it. In DDEV there is no such pre-built image, so when no project-level config is found the `phpstan` command automatically injects the extension. If you supply your own `phpstan.neon` and want the Drupal extension, add the includes explicitly:

```neon
includes:
  - /usr/local/composer/vendor/mglaman/phpstan-drupal/extension.neon
  - /usr/local/composer/vendor/mglaman/phpstan-drupal/rules.neon
```


## PHPStan baselines

When your module has no `phpstan.neon`, `phpstan.neon.dist` or `phpstan.dist.neon`, CI's phpstan job uses the templates' default config, which includes your module's baseline file, `phpstan-baseline.neon` (or the name set by `_PHPSTAN_BASELINE_FILENAME` in your `.gitlab-ci.yml`). `ddev phpstan` and the variant runs do the same: with the add-on's copy of that config, a baseline at the top of your module is included, so the errors it lists are ignored, as in CI.

If your module has its own `phpstan.neon`, it has to include its baseline itself, in CI and here alike:

```neon
includes:
  - phpstan-baseline.neon
```


## PHPStan extensions your site has but CI doesn't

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


## Ignoring files

Most tools support an ignore file in the project root:

- phpcs: `<exclude-pattern>` entries in your `phpcs.xml`
- stylelint: `.stylelintignore`
- eslint: `.eslintignore`
- cspell: `ignorePaths` in `.cspell.json`


## Accepting cspell words into the project dictionary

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
