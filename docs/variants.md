# CI variants and builds

Besides the "current" run, the Drupal GitLab Templates can test a module against other Drupal core and PHP versions, called variants. Each is switched on with an `OPT_IN_TEST_*` variable in `.gitlab-ci.yml`:

| Variant | Opt-in variable | Core | PHP |
| --- | --- | --- | --- |
| `current` | `OPT_IN_TEST_CURRENT` (on by default) | `CORE_STABLE` | `_TARGET_PHP` (`CORE_PHP_MIN`) |
| `max-php` | `OPT_IN_TEST_MAX_PHP` | `CORE_STABLE` | `CORE_PHP_MAX` |
| `previous-minor` | `OPT_IN_TEST_PREVIOUS_MINOR` | `CORE_PREVIOUS_MINOR` | `_TARGET_PHP` |
| `previous-major` | `OPT_IN_TEST_PREVIOUS_MAJOR` | `CORE_PREVIOUS_STABLE` | `CORE_PREVIOUS_PHP_MIN` |
| `next-minor` | `OPT_IN_TEST_NEXT_MINOR` (on by default while the next minor has a beta or release candidate) | `CORE_NEXT_MINOR` (dev stability) | `_TARGET_PHP` |
| `next-major` | `OPT_IN_TEST_NEXT_MAJOR` | `CORE_MAJOR_DEVELOPMENT` (dev stability) | `CORE_NEXT_PHP_MIN` |

The defaults come from the templates, not from the add-on. `current` is always on unless you turn it off. Next minor is on by default only while the next Drupal minor has a beta or release candidate, so that modules are tested against it before it is released; the templates turn it off again once that minor is current. Set `OPT_IN_TEST_NEXT_MINOR: "0"` (or `"1"`) to decide yourself. The others are off unless you opt in.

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
- **Scripts and assets.** CI's jobs fetch the templates' scripts (`expand_composer_json.php`, `symlink_project.php`, `prepare-cspell.php`) and default configs (`phpcs.xml.dist`, `.cspell.json`) from `_CURL_TEMPLATES_REF` in your `.gitlab-ci.yml` (and the repo from `_CURL_TEMPLATES_REPO`), else from `project/gitlab_templates` at `default-ref`, not from the include's ref. The add-on does the same. If you pin the include's `ref:`, set `_CURL_TEMPLATES_REF` to the same value, [as the Drupal GitLab Templates documentation says](https://project.pages.drupalcode.org/gitlab_templates/info/templates-version/); `ddev variants list` notes it when you haven't, and shows a `Scripts, assets:` line whenever they come from somewhere other than the include.
- **Your overrides.** Top-level variables (for example `CORE_NEXT_MINOR`, `_TARGET_PHP`, `OPT_IN_TEST_*`) and `variables:` on a `composer (…)` job (for example `DRUPAL_CORE` or `PHP_VERSION` under `composer (next minor):`) are applied the way GitLab does: `$VAR` references are expanded, and a job's own variables beat top-level ones (see [Precedence](configuration.md#a-gitlab-ciyml-variables-value)). That means a top-level `DRUPAL_CORE` doesn't change any variant, because every `composer` job sets its own; set it on the job instead.
- **NOTE column.** Why CI wouldn't run the variant even when you opt in (`CORE_PREVIOUS_MINOR is blank`, `CORE_PHP_MAX equals CORE_PHP_MIN`), or why it can't run here (`PHP 8.1 not in image`: the web container has no `php8.1`. Which PHP versions it has depends on your DDEV version).
- **STATUS, INSTALLED, SIZE, AGE** describe the variant's local build: `not built`, `fresh`, `stale` (NOTE says why), `failed` (NOTE says where) or `building`. See [Building variants](#building-variants).


## Building variants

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
- **stale**: something that goes into the build changed since it was built. NOTE says what: your `composer.json`, `composer.lock` or patches file, the core constraint, PHP version, stability, `_LENIENT_ALLOW_LIST`, `COMPOSER_EXTRA`, `IGNORE_PROJECT_DRUPAL_CORE_VERSION`, `_COMPOSER_SYMLINK`, a `COMPOSER_*` variable, or the upstream `expand_composer_json.php` / `symlink_project.php`. The templates ref's name doesn't count, only what it changes: a branch that pins the templates by commit and one that uses `default-ref` share their builds when both name the same templates. A build of a `-dev` core (next minor's `11.5.x-dev`, next major's `main-dev`) also goes stale after `MODULE_DEVELOPER_DEV_BUILD_MAX_AGE` days (default 7), since its branch keeps moving: NOTE then says `-dev build is 9 days old (limit 7, MODULE_DEVELOPER_DEV_BUILD_MAX_AGE)`. Set it to `0` to turn this off, under `web_environment` (see [Where settings go](configuration.md#where-settings-go)), then `ddev restart`. A build of a released core goes stale only when its inputs change. `ddev variants build` rebuilds a stale build without `--force`. Your module's other files don't make a build stale, because the build links to them.
- **failed**: the last build failed. NOTE says where; the full output is in the build's `.module-developer/build.log`, and `ddev variants shell` opens the partial build. A variant that can't be built here (its PHP isn't in the image, or CI has no core version for it) is also `failed`, unless a good build already exists, which is then left alone.

`ddev variants build` exits 0 when the build succeeds or is already fresh, and 1 when it fails.

**Shell.** `ddev variants shell <variant>` opens a shell in the build root, with the variant's PHP as `php`, `vendor/bin` on `PATH` and the build's own `COMPOSER_HOME`. The module is in `web/modules/custom/<name>`. `exit` returns.

**Copy.** The build lives in the volume, which your IDE on the host can't see. `ddev variants copy <variant> <path>` copies `<path>` (relative to the build root, for example `web/core/lib` or `vendor/drupal`, or `.` for everything) into `.ddev/module-developer/variant-copies/<module>/<variant>/<path>`. The command creates that folder with a `.gitignore` that ignores everything in it. Links back to your module are rewritten so they resolve from the copy, on the host too. Copies are synced to the host like the rest of the project (by Mutagen, if you use it), so copying a whole build (several hundred MB) takes a while. Delete the folder when you're done.

**Where builds live.** `/var/lib/module-developer/<module>/<variant>/` in the module-developer volume (see below). There is one build per module and variant; switching branches makes it stale, and rebuilding replaces it.


## Running tools against a build

`ddev variants run <variant> <tool> [args]` runs `parallel-lint`, `phpstan` or `phpunit` against a variant's build, or `phpcs` or `composer-lint` against the current build: the build's own copy of the tool (the version CI's `composer.lock` would resolve), on the variant's PHP. `[args]` are what you would pass to `ddev <tool>`. The module is the first path in them, else the current directory.

```sh
cd web/modules/custom/mymodule
ddev variants run next-minor phpstan                   # analyse the module, as CI's "phpstan (next minor)" job does
ddev variants run next-minor phpstan analyse src       # a path in your module
ddev variants run max-php phpunit tests/src/Unit       # tests on CI's max PHP
ddev variants run current parallel-lint                # PHP syntax on CI's PHP
ddev variants run current phpcs                        # coding standards with CI's Coder and PHP_CodeSniffer
ddev variants run current composer-lint                # composer validate (the generated composer.json too) and PHP syntax, as CI's job
```

The exit code is the tool's. `run` never builds anything:

- A build that is **missing**, **failed** or **being built** is refused (exit 1), with the `ddev variants build` command to run.
- A **stale** build is used, after a warning that says why it's stale.

Paths you pass are translated into the build. A file or directory in your module, given relative, absolute, or as an absolute host path, becomes the same path in the build's `web/modules/custom/<name>`, whose entries link back to your files. With no path (no arguments, or only flags), the tool gets the module (or, from a subdirectory of it, that subdirectory), as CI always passes one; not when the flags choose the tests or run none (`--testsuite`, `--list-suites`, `--version`, `--help`, phpstan's subcommands other than `analyse`). The value of an option (`-c phpstan.neon`, `--log-junit junit.xml`) isn't a path, even when the file exists. An entry you added at the top of your module since the build isn't linked into it until you rebuild.

How each tool runs:

- **phpstan** runs as CI's phpstan jobs do: from the module's folder in the build, as `php8.x vendor/bin/phpstan analyse <path> --autoload-file=<build>/vendor/autoload.php`. PHPStan finds your module's own `phpstan.neon`, `phpstan.neon.dist` or `phpstan.dist.neon` there. Without one, the add-on's copy of CI's default config is used, with your module's [baseline](configuration.md#phpstan-baselines) when it has one. The site's root `phpstan.neon` doesn't apply, and nothing is added or switched off (see [PHPStan extensions your site has but CI doesn't](configuration.md#phpstan-extensions-your-site-has-but-ci-doesnt)), because the build has only the extensions CI has.

  For **next major**, CI's `phpstan (next major)` and `phpunit (next major)` jobs first claim compatibility: in every `*.info.yml` of the module (submodules included), a `core_version_requirement` that doesn't already contain `^<next major>` becomes `core_version_requirement: ^<next major>` (`^12` today). The same happens here, on copies in the build. The links to those files (and to the directories on their way) are replaced with patched copies for the run and put back afterwards, also when phpstan fails or is interrupted, and a run that was killed is undone by the next one. Your files are never changed. The files it changed are listed before the tool's output.
- **phpunit** runs from the build root, with the build's `web/core/tests/bootstrap.php`. If your module has its own `phpunit.xml` or `phpunit.xml.dist` and sets `_PHPUNIT_CONCURRENT: 0`, a copy of it at the build root is used, so its relative paths resolve from there, as in CI. The copy is removed afterwards.

  Otherwise (`_PHPUNIT_CONCURRENT: 1`, CI's default) it runs **core's `run-tests.sh`**, as CI's default job does: with CI's options (`--repeat 1`, `--keep-results`, `--verbose`, `--non-html`, `--xml` into `web/sites/default/files/simpletest`, `--php` up to core 11.3), the build's database and server, `_RUNTESTS_EXTRA`, and the module's folder (`--directory`, from core 11.4 or with `_PHPUNIT_TESTGROUPS: --all`) and groups. So tests are discovered, run one process per class on the build's PHP and reported per class, and the run exits with `run-tests.sh`'s exit code, as in CI. `--concurrency` is CI's `_CONCURRENCY_THREADS` (8 by default), but at most `MODULE_DEVELOPER_RUNTESTS_CONCURRENCY` (default `4`): each FunctionalJavascript class opens a browser session in the Selenium container, and a small Docker VM runs out of memory. Concurrency changes only how long a run takes. One file or directory as the argument (`ddev variants run current phpunit tests/src/Kernel`) runs `run-tests.sh` with `--file` or `--directory`, without CI's groups. PHPUnit options (`--filter`, `--group`, …), more than one path, or FunctionalJavascript tests without a WebDriver run the `phpunit` binary instead, with core's `phpunit.xml.dist` and the deprecation flags `run-tests.sh` would add (see [PHPUnit prerequisites](checks.md#phpunit-prerequisites)); a note says why. Either way, your module's `.deprecation-ignore.txt`, if it has one, is merged with core's at the build root, as CI merges them. CI's `_PHPUNIT_TESTGROUPS`, `_PHPUNIT_EXTRA` and `_RUNTESTS_EXTRA` apply as on the site (see [Which tests PHPUnit runs](checks.md#which-tests-phpunit-runs)), with the variant's `phpunit (…)` job's values first. Your site's `phpunit.xml`, `SIMPLETEST_DB` and `SIMPLETEST_BASE_URL` don't apply: tests use the build's own database (see [Build databases](#build-databases)) and its own [web server](#the-builds-web-server), and the first lines of output say which.

  For **next major**, phpunit also makes CI's second change: when `_LENIENT_ALLOW_LIST` is set and `_PHPUNIT_LENIENT_COMPATIBILITY` is `"1"` (its default), the projects on that list claim compatibility too, so they can be installed: every `*.info.yml` under the build's `web/` whose name starts with a listed project's name (`<project>[a-z_]*.info.yml`, so their submodules too), except under a `tests/` directory. Those files are the build's own (Composer installed them), so each is backed up, changed for the run and restored afterwards, in the same way.

  **Every test type** runs against a build: Unit, Kernel, Functional (on [the build's web server](#the-builds-web-server)) and, when a WebDriver answers, FunctionalJavascript. Without one, given a directory (the module, by default), phpunit runs the `phpunit` binary and leaves out its `tests/src/FunctionalJavascript` directories, including submodules', and prints how many test classes it left out. A test file, or a directory inside `tests/src/FunctionalJavascript`, runs as given. See [TROUBLESHOOTING.md](../TROUBLESHOOTING.md#functionaljavascript-tests-dont-run-against-a-build).
- **phpcs** runs as CI's phpcs job does, for `current` only (CI has no phpcs job for the other variants): from the build root, as `php8.x vendor/bin/phpcs -s --basepath=<module folder> <path>`, with the build's own PHP_CodeSniffer and Coder, which can differ from your site's (the [environment warnings](checks.md#environment-warnings) say so). phpcs finds your module's own config at the build root; without one, CI's default standard is passed (see [PHP_CodeSniffer's standard](configuration.md#php_codesniffers-standard)). Your project root's config doesn't apply. `_PHPCS_EXTRA` and `--report-width=120` are added as for `ddev phpcs`. `ddev phpcbf` always fixes your live files with your site's tools.
- **parallel-lint** runs the build's parallel-lint on the variant's PHP, with the same arguments as `ddev parallel-lint`. It checks your live files, not the build: parallel-lint doesn't follow symlinks, and the build's module folder is made of them. CI likewise runs it in a real clone of the module.

**Doing it by hand.** `run` sets two variables that `ddev parallel-lint`, `ddev phpcs`, `ddev phpstan` and `ddev phpunit` read. You can also set them yourself, for example under `web_environment` or with `ddev exec`:

| Variable | Default | Meaning |
|---|---|---|
| `MODULE_DEVELOPER_DRUPAL_ROOT` | the project root | The codebase to run against: a build directory, `/var/lib/module-developer/<module>/<variant>` (shown by `ddev variants list`). Unset, empty or the project root means the site, as before. Anything else must be a build; the same build states are refused, and the same warning given, as with `run`. |
| `MODULE_DEVELOPER_PHP` | the build's PHP; for the site, the tool's own | The PHP to run the tool with: a version (`8.3` runs `php8.3`), or a command or path. It isn't in the image: exit 1. `run` always uses the build's PHP. |

```sh
ddev exec 'cd web/modules/custom/mymodule && MODULE_DEVELOPER_DRUPAL_ROOT=/var/lib/module-developer/mymodule/next-minor bash /var/www/html/.ddev/commands/web/phpstan'
```


## The build's web server

CI's phpunit jobs serve the project with Apache at `http://localhost/web` (`SIMPLETEST_BASE_URL`), so Drupal's base path there is `/web/`. For each phpunit run against a build, the add-on starts PHP's built-in server instead, on the build's PHP (`php8.5` for max PHP, say, never your site's), from the build root, with the web root under `/web/` as in CI (`/<_WEB_ROOT>/`, for another web root). The first lines of output say where:

```
Serving the build at http://web:24817/web with PHP's built-in server (php8.3, 4 workers).
```

- **The port** is random, between 20000 and 29999. A port that is already taken (by another run: `ddev checks` and `ddev variants run` at once, or two modules) fails to bind, and another one is tried, so two runs never share a server.
- **The host** is `web`, the web container's name on your project's DDEV network, and the server listens on all interfaces, so the Selenium container reaches it at the same URL.
- **Workers.** `PHP_CLI_SERVER_WORKERS` (default 4) is how many requests it handles at once; a browser loads a page's files in parallel. Set it under `web_environment` to change it.
- **It stops when the run ends**, also when phpunit fails or the run is interrupted (Ctrl-C); when the run is killed outright, the kernel stops it. Its log (CI keeps Apache's) is left in the build, at `.module-developer/php-server.log`.
- **Output.** `BROWSERTEST_OUTPUT_DIRECTORY` is CI's, `web/sites/simpletest/browser_output` in the build, emptied at the start of each run. Two runs against the same build at once (`ddev checks` and `ddev variants run`, say) share it, so one can empty the other's output. The same goes for `run-tests.sh`'s results (`web/sites/default/files/.sqlite` and the XML reports in `web/sites/default/files/simpletest`), which start empty in each run, as in a CI job. `ddev variants copy <variant> web/sites/simpletest/browser_output` copies it out to look at. The Selenium add-on's `BROWSERTEST_OUTPUT_BASE_URL` (your site's URL) doesn't apply.
- **FunctionalJavascript** tests run when the WebDriver in the web container's `MINK_DRIVER_ARGS_WEBDRIVER` (the [Selenium add-on](../TROUBLESHOOTING.md#functionaljavascript-tests-dont-run-against-a-build) sets it) answers. The browser gets CI's options: your module's `MINK_DRIVER_ARGS_WEBDRIVER`, when its `.gitlab-ci.yml` sets one (on the variant's `phpunit (…)` job, `phpunit:`, or top-level), else CI's default (its legacy one for core 11.0 and earlier), sent to the local WebDriver's URL instead of CI's. When a run fails after the WebDriver stopped answering (the Selenium container ran out of memory, say), phpunit says so, and `ddev checks` adds a `-` line after that PHPUnit line; see [FunctionalJavascript tests crash or crawl](../TROUBLESHOOTING.md#functionaljavascript-tests-crash-or-crawl).


## Build databases

In CI, each phpunit job gets a fresh database container. Here, each build gets a database of its own on your project's DDEV database server, named `variant_<module>__<variant>` (`variant_mymodule__next_minor`; `current` too), so two modules' builds never share one. It is created the first time phpunit runs against the build, as the server's root user, and granted to the `db` user Drupal's tests connect as (`SIMPLETEST_DB=mysql://db:db@db/variant_mymodule__next_minor`). On PostgreSQL, `db` creates it itself (`pgsql://db:db@db/…`). Very long module names are shortened, with a hash to keep them apart.

- **The engine is your project's**, whatever CI uses: DDEV's default MariaDB where CI's default is MySQL 8. `ddev checks` names the difference under [`── Environment vs CI ──`](checks.md#environment-warnings).
- **`_TARGET_DB_TYPE: sqlite`** (top-level, or under `variables:` on the `phpunit` job or the variant's `phpunit (…)` job) uses SQLite inside the build instead, at CI's location, `web/sites/default/files/db.sqlite`.
- **Your `SIMPLETEST_DB`** is for your site only; it never reaches a build.
- **Functional tests** install a site into it with a table prefix of their own (with SQLite, a file of their own) and remove it afterwards, as in CI, so one run doesn't see another's. A test that is killed can leave its tables behind; `ddev variants clean <variant>` removes them with the database.
- **Removal.** A database stays between runs. `ddev variants clean <variant>` drops the module's database for that variant (also when there's no build left), `--all` the module's, and `--everywhere` (with or without `--everything`) every `variant_…__<variant>` database on the server, revoking their grants too. `ddev add-on remove module-developer` drops them all when the project is running; when it is stopped, it can't reach the db server, and says so. `ddev delete` removes them with the project's database.
- If the database can't be created (no `DDEV_DATABASE`, or the server can't be reached), the run uses SQLite in the build and warns. See [TROUBLESHOOTING.md](../TROUBLESHOOTING.md#a-builds-tests-use-sqlite-instead-of-the-database-server).


## The Drupal CMS job

The templates have a `Drupal CMS` job, which runs a test script from the Drupal CMS project itself (`ci/site-templates-ci-test.sh`). With `OPT_IN_TEST_DRUPAL_CMS: "1"`, it creates a `drupal/recommended-project`, requires your module (from its own directory, as a Composer path repository) together with a site template (`_DCMS_SITE_TEMPLATE_NAME`, default `drupal/drupal_cms_starter`, at `_DCMS_SITE_TEMPLATE_VERSION`, default `@stable`) and drush, installs the site template on SQLite, enables your module, serves the site and visits a few pages (`PAGES`, default `/` and `/user/login`). It fails when any step does, or when a page doesn't answer with a success status.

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
- **Settings.** `_DCMS_SITE_TEMPLATE_NAME`, `_DCMS_SITE_TEMPLATE_VERSION`, `PAGES`, `PHP_VERSION`, `_DRUPAL_CMS_TAG` and `CMS_STABLE` are read from your `.gitlab-ci.yml` (top-level, or under `variables:` on the `Drupal CMS:` job), as CI reads them.
- **Stale.** The build goes stale when your `composer.json`, the files at the top of your module, the template, its version, PHP, or a `COMPOSER_*` setting changes. Because CI always installs the latest releases, a drupal-cms build also goes stale after `MODULE_DEVELOPER_DEV_BUILD_MAX_AGE` days (default 7), whatever it installed.
- **Which Drupal CMS release.** CI takes the test script from a Drupal CMS release: `_DRUPAL_CMS_TAG` when you set it, otherwise `CMS_STABLE` (the templates' default is `~2.0`). A value starting with `~` means the latest stable, supported Drupal CMS release that matches it, from drupal.org's release list. The add-on works the release out the same way, by running the templates' own `get-dcms-tag.php` against a cached copy of that list (refreshed like the other upstream files, and used as it is when you are offline). `ddev variants list` and the `ddev checks` line name it, for example `drupal_cms 2.3.0`. Changing the release doesn't make a build stale, because the steps don't depend on it.
- **Which steps.** The add-on doesn't run the script; it runs the same steps itself, as written in `ci/site-templates-ci-test.sh` at Drupal CMS 2.3.0. When the script at the release CI would use differs from that copy, `ddev variants list`, `ddev variants build` and `ddev checks` say so, because the job may then do something the add-on doesn't. Templates older than 1.17.7 run the same steps from Drupal CMS's `site-templates.ci.yml`, which they include at a fixed version (2.2.10 in 1.17.6). If your `.gitlab-ci.yml` pins such a version, the add-on checks that file against its 2.2.10 copy instead.
- **A release without the script.** Drupal CMS releases before 2.3.0 have no `ci/site-templates-ci-test.sh`. With `_DRUPAL_CMS_TAG: 2.2.8`, say, CI's job fails, and so does `ddev variants build drupal-cms`. See [TROUBLESHOOTING.md](../TROUBLESHOOTING.md#the-drupal-cms-build-fails-drupal_cms-has-no-cisite-templates-ci-testsh).
- `ddev variants shell drupal-cms` opens a shell in the Drupal project (`drupal/`), and `copy` and `clean` work as for any variant. Composer links your module into the project by its absolute path in the volume, as CI's does, so a copied `drupal/` doesn't work elsewhere. The drupal-cms build has no database on the server (it uses SQLite), so `clean` drops none.


## Variants in `ddev checks`

`ddev checks` reads the same opt-ins and has a line for each CI job of each opted-in variant, after the site's own job of that tool. A module without a `.gitlab-ci.yml` has no pipeline, so `ddev checks` runs no variants for it, whatever upstream's defaults are (`ddev variants list` still shows them); name one with `--variants=<name>` to run it anyway. Previous minor has no phpstan job in CI, so it gets a PHPUnit line only. It builds a variant only when you ask it to at its prompt (see [Stale and never-built builds](#variants-in-ddev-checks)), or `current` with [`--fresh-current`](checks.md#a-fresh-current-build---fresh-current). You can also build them yourself with `ddev variants build`.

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

- A variant result counts like any other check, with CI's `allow_failure` for that job (see [Warnings and allow_failure](checks.md#warnings-and-allow_failure)). By default the variant PHPStan jobs are warnings, as in CI, and so are max PHP's, next minor's and next major's PHPUnit; previous minor's and previous major's PHPUnit fail hard. A `✗` makes `ddev checks` exit 1. A variant PHPStan `✗`, like any hard failure, skips the site's PHPUnit.
- Like the site's PHPUnit, the variant PHPUnit jobs are skipped after a hard failure in an earlier check, the site's PHPUnit included (`-  PHPUnit (next minor · …)  (skipped — preceding checks failed)`). CI has no such rule: there, each runs once its composer job has. One variant's PHPUnit failing doesn't skip another's.
- Every test type runs against a build, Functional tests on [its own server](#the-builds-web-server). Without a WebDriver, FunctionalJavascript tests don't, and after each variant's PHPUnit one `-` line says how many test classes weren't run, as for [`--fresh-current`](checks.md#a-fresh-current-build---fresh-current).
- A stale or missing build is used only as you answer at the prompt (below). A failed build, or one being built, isn't used. Its line is a `-` that says so, for example `(build failed — composer install failed; see 'ddev variants list')`.
- A variant CI wouldn't run says why: `(not run in CI — CORE_PREVIOUS_MINOR is blank)`, `(not run in CI — CORE_PHP_MAX equals CORE_PHP_MIN (8.3))`. `SKIP_PHPSTAN` and `SKIP_PHPUNIT` skip the variant jobs too, as they do in CI. A variant that can't run here (`(PHP 8.1 not in image)`) says so; when your `.gitlab-ci.yml` opts into it, CI still runs it, so a line under [Environment warnings](checks.md#environment-warnings) also names its jobs and whether a failure in them fails the pipeline.
- **`-` lines never change the exit code**, and they aren't counted in the `Result:` line. That includes when the versions can't be downloaded.
- With nothing opted in, `ddev checks` prints nothing extra.
- Offline, the cached versions are used, and one `CI variant versions: OFFLINE, using the cache from …` line under the header says so. With nothing cached either, the opted-in variants are listed without versions (`versions unknown`), followed by one `-  CI variants  (unknown — …)` line. Downloads from `ddev checks` give up after 2 seconds without a connection, so an offline run isn't held up.

**The Drupal CMS job** gets the last line of the summary when your `.gitlab-ci.yml` opts into it (or with `--variants=drupal-cms`), and runs as `ddev variants run drupal-cms` does:

```
  ✓  Drupal CMS (drupal_cms 2.3.0 · drupal_cms_starter 2.3.0 · Drupal 11.4.14 · PHP 8.3)
```

- **allow_failure.** On drupal.org, the job runs on its own in a merge request only when `_AUTORUN_DRUPAL_CMS` is `all` or ends in `mr`; otherwise it is a manual job, which GitLab allows to fail. `ddev checks` does the same: with the default (`none`), a failure is a warning, `(warning — allowed to fail: CI's job is manual, _AUTORUN_DRUPAL_CMS is "none")`. With `all` or `mr`, it fails hard unless `allow_failure: true` is set on the `Drupal CMS:` job. `--strict` doesn't change it.
- **A failed build counts.** When the build failed in one of the job's Composer steps (a module that can't be required alongside the site template, say), that is the job failing, so the line is a `⚠` or `✗` by the rule above, with the reason: `(build failed — composer require failed: …; 'ddev variants build drupal-cms' retries it)`. Once you change your `composer.json` (or the build ages), the failed build reads as stale, and the prompt offers to rebuild it. A Drupal CMS release with no test script fails the job too, and counts the same way; once `_DRUPAL_CMS_TAG` (or `CMS_STABLE`) names another release, the failed build reads as stale. A build that was refused before Composer ran (no `name` or `type`, PHP not in the image) is a `-` line.
- Like the variant PHPUnit runs, it is skipped after a hard failure in an earlier check, and the stale and never-built prompt covers it.

**Choosing variants.**

```sh
ddev checks --no-variants                   # list the variant jobs, but run none
ddev checks --variants=next-minor,max-php   # also run these, if built, even if not opted in
ddev checks --variants=drupal-cms           # also run the Drupal CMS job
```

- `--no-variants` lists every variant job as `(not run — --no-variants)`.
- `--variants=a,b` also runs the named variants that the `.gitlab-ci.yml` doesn't opt into, when they're built. A line under the header names them, since CI doesn't run them. A named variant runs even when CI would skip it because `CORE_PHP_MAX` equals `CORE_PHP_MIN`. The names are those of `ddev variants list`. An unknown name, or `current` (use `--fresh-current`), exits 2.
- `MODULE_DEVELOPER_VARIANTS` sets the default under `web_environment` (see [Where settings go](configuration.md#where-settings-go)), then `ddev restart`: `1` (the default) runs the opted-in variants, `0` is `--no-variants`, and a list such as `next-minor,max-php` is `--variants=next-minor,max-php`. A flag always beats the variable, so `--variants` alone runs only the opted-in variants.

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
- Never-built variants get their own question, which defaults to **No**. `y` builds them, then runs them.
- A **No** (Enter, or anything but `y`) is remembered for a week, for each variant in the question, so a module that is opted in by the templates' default, as next minor is ahead of a minor release, isn't asked on every run. Until then those variants aren't asked about. Each run notes them before the first check, with the command that builds them:

  ```
  Not built, as answered; not asked about until the date given: next minor · 11.5.x-dev · PHP 8.3 (2026-12-17)
    To run them now: 'ddev variants build next-minor', then 'ddev checks' again (or 'ddev checks --variants=next-minor' to be asked).
  ```

  and their summary lines say `(not built, as answered; 'ddev variants build next-minor' builds it; asked again from 2026-12-17)`. Naming a variant in `--variants` asks about it anyway. The answer is kept in the module-developer volume, so `ddev variants clean --everywhere --everything` forgets it.
- Builds happen after the site's lint checks, so you see those results first. A build prints one summary line, and its Composer output goes to its `build.log`, as with [`--fresh-current`](checks.md#a-fresh-current-build---fresh-current). A build that fails is a `-` line with the reason (`(build failed — …)`), which doesn't change the exit code.
- Only variants with a PHPStan or PHPUnit job `ddev checks` would run are listed. So the list leaves out variants that `SKIP_PHPSTAN` and `SKIP_PHPUNIT` together, or a reason in their line, stop; failed builds; and everything under `--no-variants`. Previous minor, which has only a PHPUnit job, is listed. `--variants=a,b` adds the named variants.
- **Without a terminal** (in a script, a git hook, or with the output piped, as in `ddev checks | tee checks.log`), nothing is asked and stale builds are skipped: `(stale build — …; skipped — no terminal to ask on; --stale-builds=rebuild or --stale-builds=use runs it)`.

`--stale-builds=prompt|rebuild|use|skip` answers the stale-build question for one run without asking: `rebuild`, `use` or `skip`, or `prompt` (the default) to ask. It never builds a never-built variant; only `y` at the prompt, or `ddev variants build`, does that. To change the default, set `MODULE_DEVELOPER_STALE_BUILDS` under `web_environment` (see [Where settings go](configuration.md#where-settings-go)), then `ddev restart`. A flag always beats the variable. An unknown value exits 2 for the flag; for the variable it is reported and `prompt` is used. `--no-variants` beats both: nothing is asked or built.

```sh
ddev checks --stale-builds=rebuild   # rebuild stale builds without asking
ddev checks --stale-builds=use       # run stale builds as they are
```

**Opting out of current.** `OPT_IN_TEST_CURRENT: "0"` (CI's rule treats any value other than `"1"` the same) turns off CI's current `phpstan` and `phpunit` jobs. `ddev checks` then skips the site PHPStan and PHPUnit too:

```
  -  PHPStan  (skipped — opted out of current, OPT_IN_TEST_CURRENT is "0")
  -  PHPUnit  (skipped — opted out of current, OPT_IN_TEST_CURRENT is "0")
```

The lint jobs (Composer lint, PHP CodeSniffer, ESLint, Stylelint, CSpell) keep running, as they do in CI. These two are ordinary skipped checks: they count as skipped and don't change the exit code.

**A module without tests.** When nothing in the module matches `**/tests/**/*Test.php`, CI runs none of its phpunit jobs, and the variants' PHPUnit lines say so: `-  PHPUnit (next minor · …)  (not run in CI — no tests: nothing matches **/tests/**/*Test.php)`. Their PHPStan lines are unaffected, and a variant with only a PHPUnit job (previous minor) isn't asked about. See [Skipping checks](checks.md#skipping-checks).


## Upstream cache and offline use

The downloaded files are cached for 24 hours. Set `MODULE_DEVELOPER_UPSTREAM_CACHE_TTL` (in hours) under `web_environment` to change that, then `ddev restart`. `0` downloads on every run.

```yaml
web_environment:
  - MODULE_DEVELOPER_UPSTREAM_CACHE_TTL=6
```

When the download fails (no network, or git.drupalcode.org is down), the cache is used whatever its age, and the `Upstream files:` line says `OFFLINE, using the cache from …`. With nothing cached, the versions show as `?` and every status as `unknown`. A ref that doesn't exist is reported as `DOWNLOAD FAILED` rather than offline.

The same cache holds the other files the templates provide for the checks: the default `phpcs.xml.dist`, and cspell's `prepare-cspell.php` and default `.cspell.json`. So `ddev cspell` and `ddev phpcs` work offline once they have run online. With nothing cached and no network, `ddev cspell` stops with an error.


## The module-developer volume

The cache and the variant builds live in a Docker volume named `<project>-module-developer`, mounted in the web container at `/var/lib/module-developer`. It isn't in your project directory, so nothing in it is synced to the host (no Mutagen traffic) or seen by git, and it survives `ddev restart`.

- `ddev delete` removes it along with the project.
- `ddev add-on remove module-developer` removes it when the project is stopped. While the project is running, its web container still holds the volume, and Docker won't remove it. In a terminal, removal then asks whether to **stop** the project now and remove the volume, **retry** (after you've stopped it yourself), or **leave** it (the default). Without a terminal (CI, scripts) it is left. A volume that's left is not removed by `ddev restart`; remove it afterwards with:
  ```sh
  docker volume rm <project>-module-developer
  ```
