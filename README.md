[![add-on registry](https://img.shields.io/badge/DDEV-Add--on_Registry-blue)](https://addons.ddev.com)
[![tests](https://github.com/mandclu/ddev-module-developer/actions/workflows/tests.yml/badge.svg?branch=main)](https://github.com/mandclu/ddev-module-developer/actions/workflows/tests.yml?query=branch%3Amain)
[![last commit](https://img.shields.io/github/last-commit/mandclu/ddev-module-developer)](https://github.com/mandclu/ddev-module-developer/commits)
[![release](https://img.shields.io/github/v/release/mandclu/ddev-module-developer)](https://github.com/mandclu/ddev-module-developer/releases/latest)


# DDEV Module Developer

DDEV add-on providing code quality validation commands for Drupal module development. The commands and their default configurations [match the Drupal GitLab CI template](https://www.drupal.org/project/gitlab_templates) from the Drupal Association, so code that passes locally will pass in CI.

All tools are installed at container build time — they are available immediately after `ddev restart` with no per-start installation overhead.


## Documentation

This README covers installing the add-on, the commands and a first run of `ddev checks`. The rest is in [`docs/`](docs/):

- [`ddev checks`](docs/checks.md): warnings and `allow_failure`, strict mode, skipping checks, environment warnings, `--fresh-current`, and PHPUnit.
- [CI variants and builds](docs/variants.md): testing against the other Drupal core and PHP versions CI can use, building them locally, running tools against a build, and the Drupal CMS job.
- [Configuration](docs/configuration.md): every flag, environment variable and `.gitlab-ci.yml` variable the commands read, which one wins when several apply, and each tool's config files.
- [Differences from CI](docs/ci-differences.md): where local results can still differ from the pipeline, and why.
- [TROUBLESHOOTING.md](TROUBLESHOOTING.md): fixes for common problems.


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

Without this step both commands still work using the bundled fallback configurations. Those run the latest Stylelint and ESLint plugins installed in the image, not the versions core pins, so they can report problems CI doesn't (see [Stylelint](docs/ci-differences.md#stylelint-and-ci)). `ddev core-js-install` runs Yarn through Corepack, as CI does, because core's `package.json` names the Yarn version it needs.


## Commands

This add-on provides the following DDEV commands, all running inside the web container.

- `ddev checks` — Run all Drupal GitLab CI checks in sequence and print a summary. See [Running all checks](#running-all-checks) below.
- `ddev checks-fixes` — Auto-fix code style violations by running `phpcbf`, `eslint --fix`, `stylelint --fix`, and `twig-cs-fixer --fix` in sequence. See [Automatically fix coding standard violations](#automatically-fix-coding-standard-violations) below.
- `ddev composer-lint` — Run CI's `composer-lint` job: `composer validate` on your module's `composer.json`, then `parallel-lint`. See [Composer lint](docs/checks.md#composer-lint).
- `ddev parallel-lint` — Run [php-parallel-lint](https://github.com/php-parallel-lint/php-parallel-lint) to check PHP files for syntax errors.
- `ddev phpcs` — Run [PHP_CodeSniffer](https://github.com/PHPCSStandards/PHP_CodeSniffer) against Drupal coding standards.
- `ddev phpcbf` — Auto-fix phpcs violations using PHP Code Beautifier and Fixer.
- `ddev phpstan` — Run [PHPStan](https://phpstan.org) static analysis with the Drupal extension.
- `ddev phpmd` — Run [PHP Mess Detector](https://phpmd.org) with the bundled Drupal ruleset. Not part of Drupal CI (`ddev checks --bonus` runs it). Takes `[path] [format] [ruleset]`, all optional: `ddev phpmd` from a module directory reports on it as `text`, and `ddev phpmd json` does the same in another format.
- `ddev rector` — Run [Drupal Rector](https://github.com/palantirnet/drupal-rector) to find and fix deprecated API usage.
- `ddev phpunit` — Run [PHPUnit](https://phpunit.de) tests.
- `ddev twig-cs-fixer` — Lint Twig templates with Drupal core’s rules (11.5+). Use `--fix` to apply fixes.
- `ddev stylelint` — Run [Stylelint](https://stylelint.io) on CSS/SCSS files.
- `ddev eslint` — Run [ESLint](https://eslint.org) on JavaScript and YAML files, with Prettier formatting checks.
- `ddev cspell` — Run [CSpell](https://cspell.org) spell-checking across project files. When the module is its own git repository, files ignored by the module's own `.gitignore` are skipped (they never exist in a fresh CI clone). This does not apply to a module without a `.git` of its own, such as one installed by Composer: there, every file is checked and the site's `.gitignore` is never used.
- `ddev core-js-install` — Run `yarn install` in `web/core` so `eslint` and `stylelint` use Drupal core's own configuration files instead of the bundled fallback. See step 4 of [Install](#install) above.
- `ddev variants list` — Show the Drupal GitLab CI variants (current, max PHP, previous and next minor, previous and next major), whether CI runs each for your module (your `.gitlab-ci.yml`'s opt-ins, or the templates' defaults: next minor is on while it has a beta or release candidate), the Drupal core and PHP versions CI would use, and the state of each local build. See [CI variants](docs/variants.md#ci-variants-and-builds) below.
- `ddev variants build | clean | shell | copy` — Build a variant's codebase the way CI's composer job does, then remove it, open a shell in it, or copy parts of it into the project. See [Building variants](docs/variants.md#building-variants) below.
- `ddev variants run <variant> parallel-lint | phpstan | phpunit [args]` (and `ddev variants run current phpcs | composer-lint`) — Run one of those tools against a variant's build, the way CI's job for it does. See [Running tools against a build](docs/variants.md#running-tools-against-a-build) below.
- `ddev variants build drupal-cms` / `ddev variants run drupal-cms` — Build and run CI's Drupal CMS job: install your module into Drupal CMS's starter site template and check that the site still serves its pages. See [The Drupal CMS job](docs/variants.md#the-drupal-cms-job) below.

Pass a path as the first argument to any command to target a specific file or directory:

```sh
ddev checks web/modules/custom/mymodule
ddev parallel-lint web/modules/custom/mymodule
ddev phpcs web/modules/custom/mymodule
ddev phpstan analyse web/modules/custom/mymodule
ddev phpunit web/modules/custom/mymodule
ddev stylelint 'web/modules/custom/mymodule/**/*.css'
ddev twig-cs-fixer web/modules/custom/mymodule
ddev eslint web/modules/custom/mymodule/js
ddev phpmd web/modules/custom/mymodule
```

Run without a path argument from inside a module directory to target that module:

```sh
cd web/modules/custom/mymodule
ddev checks
ddev phpcs
ddev phpunit
ddev phpmd
```

`ddev phpunit` and `ddev phpstan` do the same when you pass only flags, because CI always passes the module: `ddev phpunit --stop-on-failure` tests the current directory, as `ddev phpunit` does. Flags that choose the tests or run none keep their meaning and get no path: `--testsuite`, `--list-suites`, `--version`, `--help`, and phpstan's subcommands other than `analyse`. Run from outside a module (the project root, say), flags-only runs get no path.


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

1. **Composer lint** (`composer-lint`) — `composer validate` on your module's `composer.json`, then a fast PHP syntax check (`parallel-lint`) that catches parse errors before heavier tools run.
2. **PHP CodeSniffer** — Drupal coding standards.
3. **PHPStan** — static analysis.
4. **ESLint** — JavaScript and YAML formatting.
5. **Stylelint** — CSS/SCSS validation.
6. **CSpell** — spell checking.
7. **Twig CS Fixer** — Drupal coding standards when the target contains Twig templates.
8. **PHPUnit** — unit and functional tests, but only when no preceding check failed hard (warnings don't count) and the Drupal test bootstrap is installed. Automatically skipped otherwise.

Each tool prints its normal output inline. At the end, a summary shows the result for every check:

```
══════════════════════════════════════════════════════
  ✓  Composer lint
  ✓  PHP CodeSniffer
  ✓  PHPStan
  ✓  ESLint
  ✓  Stylelint
  ✓  CSpell
  ✓  Twig CS Fixer
  -  PHPUnit  (skipped — Drupal test bootstrap not installed)

Result: passed  (1 skipped, 7 passed)
```

`ddev checks` exits 0 when every check passes or every failure is a warning (`⚠`), and 1 when any check fails hard (`✗`). As in CI, most lint failures are warnings by default; see [Warnings and allow_failure](docs/checks.md#warnings-and-allow_failure) and `--strict`.

`ddev checks` has options that change what runs and how it counts, and with CI variants opted into in your `.gitlab-ci.yml` it also runs PHPStan and PHPUnit against local builds of them. See [`ddev checks`](docs/checks.md) and [CI variants and builds](docs/variants.md).


## Twig templates

From a module or theme directory, run `ddev twig-cs-fixer` to check the current directory.
The command uses the project's Composer binary first, then the web container's global
installation. Both use `core/.twig-cs-fixer.php` from the Drupal docroot, as in GitLab CI.
To use a module or theme's own rules, run `ddev twig-cs-fixer --config=.twig-cs-fixer.php .`.

Both aggregate commands omit Twig when there are no templates. With templates but no
core configuration, `checks` reports a warning by default. The standalone command and
`checks-fixes` report a failure. See [CI settings](docs/checks.md#skipping-checks).

## Automatically fix coding standard violations

`ddev checks-fixes` runs the auto-fixers in sequence and prints a summary — the quickest way to clean up a module before running `ddev checks`:

```sh
ddev checks-fixes
ddev checks-fixes web/modules/custom/mymodule
```

What the fixers rewrite depends on your versions, so `checks-fixes` ends with the PHP, Drupal core and PHP_CodeSniffer/Coder lines of [Environment warnings](docs/checks.md#environment-warnings) where they differ from CI's (`--no-env-warnings` hides them).

The individual fixers can also be run directly:

```sh
ddev phpcbf web/modules/custom/mymodule
ddev twig-cs-fixer --fix web/modules/custom/mymodule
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

See [TROUBLESHOOTING.md](TROUBLESHOOTING.md): unknown commands, missing plugins, updates that don't take effect, PHPStan and Drupal classes, CI variants, FunctionalJavascript tests and the module-developer volume.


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
