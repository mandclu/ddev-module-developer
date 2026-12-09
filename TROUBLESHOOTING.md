# Troubleshooting

Problems you may meet when running Drupal GitLab CI's checks and variants
locally with this add-on, and how to fix them. Some fixes change your DDEV
project's configuration; each one says what it changes. General problems
(commands not found, PHPStan configuration) are under
[Troubleshooting in the README](README.md#troubleshooting).

- [A variant needs a PHP version the web container doesn't have](#a-variant-needs-a-php-version-the-web-container-doesnt-have)
- [Functional tests don't run against a build](#functional-tests-dont-run-against-a-build)
- [A build's tests use SQLite instead of the database server](#a-builds-tests-use-sqlite-instead-of-the-database-server)
- [The module-developer volume isn't writable](#the-module-developer-volume-isnt-writable)
- [The add-on's old web-build/Dockerfile](#the-add-ons-old-web-builddockerfile)
- [`ddev core-js-install` fails](#ddev-core-js-install-fails)
- [Stylelint fails locally but passes in CI](#stylelint-fails-locally-but-passes-in-ci)
- [A tool sees old files after `git checkout`](#a-tool-sees-old-files-after-git-checkout)

## A variant needs a PHP version the web container doesn't have

Each CI variant runs on a PHP version that upstream sets. The add-on uses the
web container's `php8.x` binaries, and DDEV's web image doesn't have every
version. Previous major (Drupal 10) needs PHP 8.1, for example. When a
version is missing you see:

```
$ ddev variants list
previous-major   yes   ~10.0   8.1   …   PHP 8.1 not in image

$ ddev checks
  -  PHPStan (previous major · ~10.0 · PHP 8.1)  (PHP 8.1 not in image)

$ ddev variants build previous-major
Can't build previous-major for mymodule: PHP 8.1 not in image: the web container has no php8.1
```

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

## Functional tests don't run against a build

Against a variant build (`ddev variants run <variant> phpunit`, the variant
PHPUnit lines of `ddev checks`, `ddev checks --fresh-current`), only Unit and
Kernel tests run. Functional and
FunctionalJavascript tests need the codebase served over HTTP, and nothing
serves a build yet. You see:

```
Not run against a build: 9 test classes in Functional, FunctionalJavascript (they need a web server; see TROUBLESHOOTING.md in ddev-module-developer).
```

and in `ddev checks`, after each build's PHPUnit line:

```
  -  PHPUnit Functional, FunctionalJavascript (current build)  (not run — 9 test classes need a web server; see TROUBLESHOOTING.md)
  -  PHPUnit Functional, FunctionalJavascript (next minor)  (not run — 9 test classes need a web server; see TROUBLESHOOTING.md)
```

CI runs them, so a passing local run doesn't mean they pass in CI. Until
builds can be served (planned), run them against your site, which DDEV does
serve:

```sh
ddev phpunit web/modules/custom/mymodule/tests/src/Functional
```

**FunctionalJavascript tests** also need a browser. Add DDEV's Selenium
add-on, which runs headless Chrome in its own container and sets
`SIMPLETEST_BASE_URL` and `MINK_DRIVER_ARGS_WEBDRIVER` in the web container
for you:

```sh
ddev add-on get ddev/ddev-selenium-standalone-chrome
ddev restart
ddev phpunit web/modules/custom/mymodule/tests/src/FunctionalJavascript
```

Your site's core and PHP may differ from CI's. `ddev checks` lists the
differences under `── Environment vs CI ──`.

## A build's tests use SQLite instead of the database server

phpunit against a build normally uses a database of the build's own on your
project's DDEV database server, `variant_<module>__<variant>` (see "Build
databases" in the README). When it can't create one, the run falls back to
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
[Stylelint and CI](README.md#stylelint-and-ci).

## A tool sees old files after `git checkout`

With Mutagen (the default on macOS), your files reach the web container a
moment after they change on your computer. A command run straight after
`git checkout` or `git switch` can still see the previous files. Run
`ddev mutagen sync` first, which waits until the container has caught up.
