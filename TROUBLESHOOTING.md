# Troubleshooting

Problems you may meet when running Drupal GitLab CI's checks and variants
locally with this add-on, and how to fix them. Some fixes change your DDEV
project's configuration; each one says what it changes. For how the commands
work, see the [README](README.md) and [`docs/`](docs/).

- [Error: unknown command](#error-unknown-command)
- [ESLint or Stylelint reports missing plugin errors](#eslint-or-stylelint-reports-missing-plugin-errors)
- [Updating the add-on doesn't seem to take effect](#updating-the-add-on-doesnt-seem-to-take-effect)
- [PHPStan cannot find Drupal classes](#phpstan-cannot-find-drupal-classes)
- [A variant needs a PHP version the web container doesn't have](#a-variant-needs-a-php-version-the-web-container-doesnt-have)
- [FunctionalJavascript tests don't run against a build](#functionaljavascript-tests-dont-run-against-a-build)
- [The database differs from CI's](#the-database-differs-from-cis)
- [The browser differs from CI's](#the-browser-differs-from-cis)
- [FunctionalJavascript tests crash or crawl](#functionaljavascript-tests-crash-or-crawl)
- [A FunctionalJavascript test reads an old value after a click](#a-functionaljavascript-test-reads-an-old-value-after-a-click)
- [A build's tests use SQLite instead of the database server](#a-builds-tests-use-sqlite-instead-of-the-database-server)
- [The drupal-cms build is refused: no name or type](#the-drupal-cms-build-is-refused-no-name-or-type)
- [The drupal-cms build fails: drupal_cms has no ci/site-templates-ci-test.sh](#the-drupal-cms-build-fails-drupal_cms-has-no-cisite-templates-ci-testsh)
- [The drupal-cms build fails at composer require: Drupal 12](#the-drupal-cms-build-fails-at-composer-require-drupal-12)
- [The module-developer volume isn't writable](#the-module-developer-volume-isnt-writable)
- [The add-on's old web-build/Dockerfile](#the-add-ons-old-web-builddockerfile)
- [`ddev core-js-install` fails](#ddev-core-js-install-fails)
- [Stylelint fails locally but passes in CI](#stylelint-fails-locally-but-passes-in-ci)
- [A tool sees old files after `git checkout`](#a-tool-sees-old-files-after-git-checkout)

## Error: unknown command

Commands are only available when the DDEV project type is `drupal`. Confirm the type in `.ddev/config.yaml`:

```yaml
type: drupal
```

> [!TIP]
> Run `ddev restart` after editing `.ddev/config.yaml`.

## ESLint or Stylelint reports missing plugin errors

The bundled fallback configs use globally installed plugins. If you are pointing ESLint or Stylelint at a custom config that references plugins not installed globally, either install those plugins inside the container or add them to your project's `package.json` and run `yarn install` / `npm install`.

## Updating the add-on doesn't seem to take effect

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

The add-on's image steps are now in `.ddev/web-build/Dockerfile.module-developer`. Older versions installed them as `.ddev/web-build/Dockerfile`, which `ddev add-on get` now moves out of the way (see [The add-on's old web-build/Dockerfile](#the-add-ons-old-web-builddockerfile)).

## PHPStan cannot find Drupal classes

Make sure `drupal_root` is set correctly. When using the bundled config the `phpstan` command sets this automatically from `$DDEV_DOCROOT`. If you supply your own `phpstan.neon`, add:

```neon
parameters:
  drupal:
    drupal_root: /var/www/html/web
```

Adjust the path to match your project's docroot.

## A variant needs a PHP version the web container doesn't have

Each CI variant runs on a PHP version that upstream sets. The add-on uses the
web container's `php8.x` binaries, and DDEV's web image doesn't have every
version. Previous major (Drupal 10) needs PHP 8.1, for example. When a
version is missing you see:

```
$ ddev variants list
previous-major   yes   ~10.0   8.1   …   PHP 8.1 not in image

$ ddev checks
── Environment vs CI ─────────────────────────────────────────────
  ⚠  CI runs phpstan (previous major) and phpunit (previous major) on PHP 8.1, which the web container doesn't have, so they don't run here; a failure in phpunit (previous major) fails the pipeline (see …)
…
  -  PHPStan (previous major · ~10.0 · PHP 8.1)  (PHP 8.1 not in image)

$ ddev variants build previous-major
Can't build previous-major for mymodule: PHP 8.1 not in image: the web container has no php8.1

$ ddev variants run previous-major phpstan
The previous-major build of mymodule failed (PHP 8.1 not in image: the web container has no php8.1), so it can't be used. It was refused before anything was built, so there is no build log. …
```

The `-` lines don't change `ddev checks`' exit code, but CI runs these jobs,
and a failure in one without `allow_failure` fails the pipeline. Until the
PHP version is added, their results are only known from CI.

PHP installed on your computer (with Homebrew, for example) doesn't help:
every command runs inside the web container.

**Fix.** Add the PHP version and the extensions a Drupal build needs to the
web image, in `.ddev/config.yaml` (or a `.ddev/config.*.yaml` of your own):

```yaml
webimage_extra_packages: [php8.1-cli, php8.1-xml, php8.1-mbstring, php8.1-curl, php8.1-gd, php8.1-zip, php8.1-sqlite3, php8.1-intl, php8.1-bcmath]
```

Then run `ddev restart`, which rebuilds the image (this takes a minute), and
build the variant:

```sh
ddev variants build previous-major
```

The add-on looks for `php8.1` when it runs, so nothing else needs to change.
The packages come from the same repository (deb.sury.org) as the image's other
PHP versions. Replace `8.1` with the version the note names. Upstream stops
packaging a PHP version some time after its end of life (8.1's was December
2025), after which this no longer works.

## FunctionalJavascript tests don't run against a build

Against a variant build (`ddev variants run <variant> phpunit`, the variant
PHPUnit lines of `ddev checks`, `ddev checks --fresh-current`), every test
type runs, Functional tests included: phpunit serves the build with PHP's
built-in server for the run (see
[The build's web server](docs/variants.md#the-builds-web-server)).
FunctionalJavascript tests also need a browser, and without one they are
left out. You see:

```
Not run against a build: 5 FunctionalJavascript test classes (they need Selenium: 'ddev add-on get ddev/ddev-selenium-standalone-chrome && ddev restart'; see TROUBLESHOOTING.md in ddev-module-developer).
```

and in `ddev checks`, after each build's PHPUnit line:

```
  -  PHPUnit FunctionalJavascript (current build)  (not run — 5 test classes need Selenium: 'ddev add-on get ddev/ddev-selenium-standalone-chrome && ddev restart'; see TROUBLESHOOTING.md)
```

CI runs them, so a passing local run doesn't mean they pass in CI.

**Add DDEV's Selenium add-on.** It runs headless Chrome in a container of
its own (`selenium-chrome`) and sets `MINK_DRIVER_ARGS_WEBDRIVER` (and
`SIMPLETEST_BASE_URL`, for your site) in the web container. This changes
your project: it adds the add-on's files to `.ddev/` and a container to the
project.

```sh
ddev add-on get ddev/ddev-selenium-standalone-chrome
ddev restart
```

**What a run against a build then sets.** FunctionalJavascript tests run
whenever the WebDriver named in `MINK_DRIVER_ARGS_WEBDRIVER` (its URL, the
third element) answers `<url>/status`. For the run:

- `SIMPLETEST_BASE_URL` is `http://web:<port>/web`: the build's server, under
  the web root as in CI. The browser in the Selenium container loads it
  there too, since `web` is the web container's name on the project's
  network.
- `MINK_DRIVER_ARGS_WEBDRIVER` gets CI's browser options (your module's, when
  its `.gitlab-ci.yml` sets the variable; else CI's default, or its legacy
  options for core 11.0 and earlier), with the add-on's WebDriver URL. The
  add-on's own Chrome options apply to your site's runs only. The run prints
  the value it uses.
- `BROWSERTEST_OUTPUT_DIRECTORY` is the build's
  `web/sites/simpletest/browser_output`, and the add-on's
  `BROWSERTEST_OUTPUT_BASE_URL` is unset.

**When the WebDriver doesn't answer**, the line says so instead:

```
  -  PHPUnit FunctionalJavascript (next minor)  (not run — 5 test classes need a WebDriver; the one at http://selenium-chrome:4444/wd/hub (MINK_DRIVER_ARGS_WEBDRIVER) isn't answering; see TROUBLESHOOTING.md)
```

Check that the container runs (`ddev describe` lists `selenium-chrome`), and
that both directions work, while a run is in progress (the port is in its
`Serving the build at …` line):

```sh
ddev exec curl -s http://selenium-chrome:4444/status
ddev exec -s selenium-chrome curl -sI http://web:<port>/web/
```

To watch the browser, open the add-on's noVNC page with `ddev launch :7900`.

## The database differs from CI's

**Symptom.** `ddev checks` prints, under `── Environment vs CI ──`:

```
  ⚠  Database MariaDB 11.8 here; CI uses MySQL 8 (_TARGET_DB_TYPE, _TARGET_DB_VERSION)
```

or the same for builds (`… for the next minor build; CI uses MySQL 8 …`).

**Cause.** CI runs each phpunit job against a fresh database container of
`_TARGET_DB_TYPE` and `_TARGET_DB_VERSION`, MySQL 8 by default. Your site's
tests, and the builds' databases (see
[Build databases](docs/variants.md#build-databases)), use your project's
database server, MariaDB by default in DDEV. Most tests pass on both; ones
that depend on SQL behaviour (sorting, `GROUP BY`, collation, JSON
functions) can differ.

**Fix.** Switch the project's database server to the engine and major
version from the warning. This changes your project: it migrates the site's
database to the new server and records the type in `.ddev/config.yaml`, so
your team gets it too when you commit it.

```sh
ddev utility migrate-database mysql:8.0
```

It moves only the site's database. The builds' databases are on the same
server, and each build's is created again, on the new server, the next
time its tests run.
`ddev utility migrate-database` handles MySQL and MariaDB only; for
PostgreSQL, see DDEV's documentation on changing the database type.

What remains different: CI's MySQL image adds its own `my.cnf` (for example
`transaction_isolation = READ-COMMITTED`, `sql_mode =
ONLY_FULL_GROUP_BY,TRADITIONAL` and the `utf8` character set), which DDEV's
MySQL server doesn't use. The add-on doesn't run a separate CI-style
database container: CI's image is built for amd64 only, and a second
database server would cost every project memory.

## The browser differs from CI's

**Symptom.** `ddev checks` prints, under `── Environment vs CI ──`:

```
  ⚠  Browser Chromium 155.0 for the site and the current build (the WebDriver at http://selenium-chrome:4444/wd/hub); CI uses Chrome 127.0 (selenium/standalone-chrome:127.0)
```

**Cause.** CI runs FunctionalJavascript tests (core 11.1 and later) in
`selenium/standalone-chrome` at the version its templates pin. DDEV's
Selenium add-on runs a newer Chromium by default. A test can pass in one
browser version and fail in another (a changed default, a timing
difference). Only the major versions are compared, so Chromium and Chrome
of the same version match.

**Fix.** Run the version CI uses. The add-on reads its image from
`SELENIUM_CHROME_DOCKER_IMAGE`. This changes your project: it writes
`.ddev/.env.selenium-chrome`, which you can commit so your team uses the
same image.

```sh
ddev dotenv set .ddev/.env.selenium-chrome --selenium-chrome-docker-image=selenium/standalone-chromium:127.0
ddev restart
```

Use the version from the warning. `selenium/standalone-chromium` is built
for both amd64 and arm64 (Apple Silicon); `selenium/standalone-chrome`, CI's
exact image, only for amd64. Remove the line from
`.ddev/.env.selenium-chrome` to go back to the add-on's default.

For core 11.0 and earlier, CI uses a chromedriver image whose tag
(`production`) isn't pinned to a browser version, so the line is a `-`:
there is nothing to match.

## FunctionalJavascript tests crash or crawl

**Symptoms.** FunctionalJavascript tests fail with `tab crashed`, then
`Could not open connection`, or a run takes many times longer than usual.
Functional tests are unaffected. When the Selenium container was killed
during a run, `ddev phpunit` (on your site or a build) says so after a
failed run:

```
The WebDriver at http://selenium-chrome:4444/wd/hub stopped answering during the run, so FunctionalJavascript tests that failed with 'tab crashed' or 'Could not open connection' most likely failed for that reason: …
```

and `ddev checks` adds a line after that run's PHPUnit line. The builds it
tests after that leave their FunctionalJavascript tests out, as for a
WebDriver that doesn't answer:

```
  -  The WebDriver stopped answering during PHPUnit (next minor · 11.4.14 · PHP 8.3)  (http://selenium-chrome:4444/wd/hub; FunctionalJavascript tests may have failed for that reason; see TROUBLESHOOTING.md, "FunctionalJavascript tests crash or crawl")
```

**Cause.** The browser in the Selenium container has run out of memory. Each
FunctionalJavascript run drives Chrome there, and two or three runs at once
(`ddev checks` and `ddev variants run` together, or two modules) can exhaust a
small Docker VM, the more so with other DDEV projects running. On a 4 GB VM
with three projects up, two runs at once got the container OOM-killed, and
three took 27 minutes instead of 70 seconds. `ddev checks` runs its builds
one after another, so a single `ddev checks` doesn't do this.

**Fix.** Run one FunctionalJavascript run at a time, stop projects you aren't
using (`ddev stop <project>`), or give Docker more memory (in Docker Desktop's
or OrbStack's settings, or `colima start --memory 8`). After an OOM kill,
`ddev restart` starts the Selenium container again.

## A FunctionalJavascript test reads an old value after a click

A test that changes configuration or state by clicking in the browser, then
reads it in the test itself (`Context::load()`, `\Drupal::config()`,
`\Drupal::state()`), can get the value from before the click. A click doesn't
refresh the test's caches, as `drupalGet()` and `submitForm()` do, and with
APCu on, as in CI, core's caches keep what the test read earlier. Call
`$this->refreshVariables()` before reading. `ddev phpunit` runs PHPUnit with
APCu on, as CI does, so such a test fails locally too; with
`MODULE_DEVELOPER_PHPUNIT_APCU=0`, or a PHP without the APCu extension, it
passes here and fails in CI. See
[APCu in PHPUnit](docs/checks.md#apcu-in-phpunit).

## A build's tests use SQLite instead of the database server

phpunit against a build normally uses a database of the build's own on your
project's DDEV database server, `variant_<module>__<variant>` (see
[Build databases](docs/variants.md#build-databases)). When it can't create one, the run falls back to
SQLite inside the build and says why:

```
Warning: couldn't create the database variant_mymodule__next_minor on the db server (ERROR 2002 (HY000): Can't connect to server on 'db' (115)), so the next-minor build's tests use SQLite. See TROUBLESHOOTING.md in ddev-module-developer.
```

or `Warning: DDEV_DATABASE isn't set, …`. Tests that pass on SQLite can fail
on MySQL (and the other way round), so fix the cause:

- **The db container is omitted** (`omit_containers: [db]` in
  `.ddev/config.yaml`) or stopped. Remove `db` from `omit_containers`, then
  `ddev restart`. This changes your project: DDEV starts a database container
  for it again.
- **The root password was changed.** The add-on logs in as DDEV's root user
  with DDEV's password, `root`, to create the database and grant it to `db`.
  Check with:
  ```sh
  ddev exec 'mysql --no-defaults -h db -u root --password=root -e "SELECT 1"'
  ```

**Dropping build databases by hand.** `ddev variants clean` drops them with
their builds. To see or drop them yourself (MySQL or MariaDB):

```sh
ddev exec 'mysql --no-defaults -h db -u root --password=root -e "SHOW DATABASES LIKE \"variant%\""'
ddev exec 'mysql --no-defaults -h db -u root --password=root -e "DROP DATABASE variant_mymodule__next_minor"'
```

A database dropped by hand keeps its grant for `db`, which is harmless;
`ddev variants clean` revokes it too.

## The drupal-cms build is refused: no name or type

```
Can't build drupal-cms for mymodule: the module's composer.json has no type, which CI's Drupal CMS job needs
```

CI's Drupal CMS job requires your module by the `name` in its
`composer.json`, and enables it by its `type`. A module without a
`composer.json`, or with one that lacks either key, fails there too. Add
them to the module's `composer.json` (this changes your module, not the
DDEV project):

```json
{
  "name": "drupal/mymodule",
  "type": "drupal-module"
}
```

Use `drupal-theme` for a theme and `drupal-recipe` for a recipe. Then run
`ddev variants build drupal-cms` again.

## The drupal-cms build fails: drupal_cms has no ci/site-templates-ci-test.sh

```
Can't build drupal-cms for mymodule: drupal_cms 2.2.8 has no ci/site-templates-ci-test.sh (from _DRUPAL_CMS_TAG 2.2.8), so CI's job fails: …
```

From GitLab Templates 1.17.7, CI's Drupal CMS job downloads its test
script from the Drupal CMS release that `_DRUPAL_CMS_TAG` names, or
`CMS_STABLE` when that isn't set. Releases before 2.3.0 don't have the
script, so CI's job fails there too, after `chmod` can't find the file. Remove
`_DRUPAL_CMS_TAG` from your `.gitlab-ci.yml` to test against the latest
release, or set it to 2.3.0 or later (this changes your module's CI
settings). Then run `ddev variants build drupal-cms` again; `ddev checks`
offers to rebuild it once the release changes.

## The drupal-cms build fails at composer require: Drupal 12

```
ERROR: composer require failed: drupal/mymodule, drupal/drupal_cms_starter:@stable and drush/drush can't be installed together (see the log)
```

with, in the log, lines such as these (the first on PHP 8.3, which CI's job
uses; the second on PHP 8.5):

```
drupal/core 12.0.0 requires php >=8.5.0 -> your php version (8.3.x) does not satisfy that requirement.
drupal/drupal_cms_site_template_base[2.2.0, ..., 2.3.0] require drupal/core ^11.4 -> … but the package is fixed to 12.0.0 (lock file version) …
```

This isn't your module. Drupal CMS's test script (2.3.0, and the
`site-templates.ci.yml` older templates include) runs `composer
create-project drupal/recommended-project` without a version, which has
installed Drupal 12 since its release, while every Drupal CMS site template
still requires Drupal 11. CI's Drupal CMS job fails the same way, on any
PHP version, so the add-on reproduces it rather than hiding it. By default
the job is manual and allowed to fail, so `ddev checks` shows it as a
warning. It will pass again once Drupal CMS pins the version in its script
or its site templates support Drupal 12; no change is needed here.

## The module-developer volume isn't writable

The variant builds and the upstream cache are kept in a Docker volume,
`<project>-module-developer`, mounted at `/var/lib/module-developer`. A
volume takes its owner from the image directory it is first mounted on, and
the add-on's image steps make that directory the web user's. If the volume
was created before those steps ran (because `ddev add-on get` didn't replace an
old Dockerfile, for example), it stays owned by root. You see:

```
The module-developer volume at /var/lib/module-developer isn't writable by the web user (root:root 755).
```

or `not cached: /var/lib/module-developer isn't writable` in `ddev variants list`.

**Fix.** Make sure the add-on's image steps are in place
(`.ddev/web-build/Dockerfile.module-developer` exists; see the next section),
then recreate the volume. This removes the variant builds and the cache in
it:

```sh
ddev stop
docker volume rm <project>-module-developer
ddev start
```

## The add-on's old web-build/Dockerfile

The add-on's image steps (the tools, and the volume's mount point) are in
`.ddev/web-build/Dockerfile.module-developer`. Older versions installed them as
`.ddev/web-build/Dockerfile`, a name a project may also use for its own steps.
When you update the add-on, `ddev add-on get` moves that file out of the way:

- If it has the `#ddev-generated` marker, it is removed.
- If it doesn't, DDEV wouldn't overwrite it, and it may have changes of yours.
  It is moved to `.ddev/web-build/module-developer-Dockerfile.old`. If you
  added steps of your own to it, put them in a `.ddev/web-build/Dockerfile.<name>`
  of yours, then delete the `.old` file.

Then run `ddev restart`. If the old file was in use when the volume was
created, see [the previous section](#the-module-developer-volume-isnt-writable).

## `ddev core-js-install` fails

Core's `package.json` names the Yarn version it needs (`packageManager`), and
the Yarn 1 in DDEV's image refuses to run there:

```
Corepack must currently be enabled by running corepack enable in your terminal.
```

`ddev core-js-install` now runs that Yarn version through Corepack
(`corepack yarn install`), as CI does, without changing `yarn` for the rest of
the container. If you still see this message, update the add-on. Corepack
downloads that Yarn version the first time, so it needs the network.

## Stylelint fails locally but passes in CI

Without core's JavaScript dependencies, `ddev stylelint` uses the add-on's
fallback config, with newer rules than CI's. Run `ddev core-js-install`. The
add-on also checks more CSS files than CI does. See
[Stylelint and CI](docs/ci-differences.md#stylelint-and-ci).

## A tool sees old files after `git checkout`

With Mutagen (the default on macOS), your files reach the web container a
moment after they change on your computer. A command run straight after
`git checkout` or `git switch` can still see the previous files. Run
`ddev mutagen sync` first, which waits until the container has caught up.
