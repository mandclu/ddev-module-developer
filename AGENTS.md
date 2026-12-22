# AGENTS.md — ddev-module-developer

## Purpose

This DDEV add-on lets Drupal module developers run the same code-quality validators
locally that the [Drupal GitLab CI templates](https://www.drupal.org/project/gitlab_templates)
run in CI. The goal is parity: code that passes locally must pass in the pipeline,
and failures in the pipeline should be reproducible locally.

A developer should be able to `cd` into their module directory inside a DDEV-managed
Drupal project and run `ddev phpcs`, `ddev phpstan`, etc. with no extra setup.


## Repository layout

```
commands/web/       # DDEV web-container commands (one file per tool)
module-developer/
  config/           # Bundled default configs for each tool
  lib/              # init.sh — sourced by every command before it reads "$@"
                    # ci-versions.sh — resolves CI variant versions (sourced by `variants`)
                    # variants.sh — builds variant codebases in the volume (sourced by `variants`)
                    # phpunit-config.php — core's phpunit.xml.dist limited to given tests
                    # php-server-router.php — serves a build's web root under /<web root>/
  php-apcu/         # module-developer-apcu.ini — apc.enable_cli=1, for PHPUnit only
  scripts/          # remove-volume.sh, drop-build-databases.sh — run on the host by removal_actions
web-build/
  Dockerfile.module-developer  # Installs all tools at container-build time (a DDEV Dockerfile.* snippet)
docker-compose.module-developer.yaml  # The project-scoped module-developer volume
install.yaml        # DDEV add-on manifest
README.md           # Install, the commands, a first `ddev checks`; links into docs/
docs/               # User documentation (see "User documentation" below)
TROUBLESHOOTING.md  # Fixes for common problems, incl. ones that change the user's project
tests/test.bats     # Bats integration tests
```


## Commands

Each file in `commands/web/` is a bash script that DDEV injects as a `ddev <name>`
command running inside the web container.

| Command        | Tool                                     | Language  |
| -------------- | ---------------------------------------- | --------- |
| `checks`       | Orchestrator — runs all CI checks, plus phpstan and phpunit against built opted-in variants (`--variants`), asking first to rebuild stale and build missing ones (`--stale-builds`); `--fresh-current`: four of them against a CI-style `current` build | all       |
| `checks-fixes` | Orchestrator — runs all auto-fixers, then the PHP, core and PHP_CodeSniffer environment lines | all       |
| `composer-lint`| CI's `composer-lint` job: `composer validate`, then `parallel-lint` | PHP |
| `parallel-lint`| php-parallel-lint (PHP syntax)           | PHP       |
| `phpcs`        | PHP_CodeSniffer                          | PHP       |
| `phpcbf`       | PHP Code Beautifier and Fixer            | PHP       |
| `phpstan`      | PHPStan + mglaman/phpstan-drupal         | PHP       |
| `phpmd`        | PHP Mess Detector                        | PHP       |
| `rector`       | Drupal Rector                            | PHP       |
| `phpcompat`    | PHP compatibility checker                | PHP       |
| `twig-cs-fixer` | Twig CS Fixer with Drupal core rules | Twig |
| `stylelint`    | Stylelint                                | CSS/SCSS  |
| `eslint`       | ESLint + Prettier + yml plugin           | JS/YAML   |
| `cspell`       | CSpell                                   | all       |
| `core-js-install` | Runs `yarn install` in `web/core` for eslint/stylelint CI parity | JS |
| `variants`     | `list` the CI opt-in variants, the versions CI would use and the local builds; `build`, `clean`, `shell`, `copy` a variant build; `run` parallel-lint, phpstan or phpunit against one (phpcs: `current` only); `drupal-cms`: CI's Drupal CMS job (`build`, then `run drupal-cms`) | all |

All PHP tools are installed globally via Composer into `/usr/local/composer/` and
symlinked into `/usr/local/bin/`. Node.js tools are installed globally via npm.
Everything is installed at image-build time (in `web-build/Dockerfile.module-developer`) so there is
no per-start installation overhead.


## How each command script works

Every command script follows the same three-step pattern:

### 1. Resolve the binary

Prefer the project-local binary over the global one, matching how Drupal CI uses
`$COMPOSER_BIN_DIR`:

```bash
PHPCS="${DDEV_APPROOT}/vendor/bin/phpcs"
if [ ! -x "${PHPCS}" ]; then
  PHPCS="phpcs"
fi
```

For Node.js tools, check `node_modules/.bin/` first:

```bash
ESLINT="${DDEV_APPROOT}/node_modules/.bin/eslint"
if [ ! -x "${ESLINT}" ]; then
  ESLINT="eslint"
fi
```

### 1b. Source `init.sh` before reading arguments

Every command sources the shared init file as its first step — after resolving the
binary but before it reads `"$@"`, applies defaults, parses arguments, or builds
derived config/tool arguments:

```bash
# shellcheck source=../../module-developer/lib/init.sh
source /mnt/ddev_config/module-developer/lib/init.sh
```

That single line is the entire hook; there is no per-command boilerplate.
`module-developer/lib/init.sh` is sourced with no arguments, so inside it `"$@"`
is the *caller's* positional parameters, and a top-level `set --` in `init.sh`
rewrites the calling command's `"$@"` in place.

`init.sh` currently normalizes absolute host-path arguments:
`HostWorkingDir: true` only maps the *current directory* into the container;
arguments are passed through verbatim, so an absolute *host* path argument does not
resolve inside the container. `init.sh` converts it to its in-container equivalent
by stripping leading components until the remainder resolves under `${DDEV_APPROOT}`.
This lets IDE external tools and agents pass full host paths. It is a no-op for
relative paths, flags, already-in-container paths, and unresolvable paths. `init.sh`
must be sourced **before** the no-path default so the default and config-resolution
logic see container paths. `init.sh` also defines the shared `.gitlab-ci.yml`
lookup and readers (see "Reading `.gitlab-ci.yml`" below), the Drupal-root and
build-path helpers (see "Running against a variant build" below), and is the
designated home for any future shared global utilities the commands need.

**Known limitation — glob wildcards:** arguments containing `*` or `?` are left
untouched. Pass glob patterns as relative paths (e.g. `"**/*.css"`) rather than
absolute host paths.

**Known limitation — ambiguous path suffix:** the algorithm strips one leading
component at a time and stops at the first suffix that resolves under
`${DDEV_APPROOT}`. If the project contains a directory whose name matches a trailing
component of the host path (e.g. a `web/` docroot and a host path of
`/anything/web`), the shorter match wins. In practice this is rare because IDE tools
pass full module paths, not short generic names.

### 2. Default to the current directory when no path is given

Commands that accept a bare path argument (e.g. `phpcs`, `phpcbf`) default to `.`
when called with no arguments. DDEV maps the host's current working directory into
the container via `## HostWorkingDir: true`, so `ddev phpcs` run from inside a module
directory scans exactly that module — the same behaviour as CI passing
`$DRUPAL_PROJECT_FOLDER`:

```bash
if [ "$#" -eq 0 ]; then
  set -- .
fi
```

Commands that use subcommands (`phpstan`, `rector`) or take several positional
arguments (`phpmd`) handle their own argument defaulting separately. `phpmd
[path] [format] [ruleset]` defaults to `. text <bundled ruleset>`, as `checks
--bonus` runs it; a single argument is the path when it exists, else the
format when it is one of phpmd's. The path defaults to `.` only when
`ddev_module_developer_module_root .` finds a module (from the project root,
`.` would take in core and `vendor/`); otherwise it prints its usage and exits 1.

`phpstan` (`analyse`) and `phpunit` also add `.` when only flags are given, as CI
always passes the module (`analyze .`, `$DRUPAL_PROJECT_FOLDER`, run-tests.sh's
`--directory`): when `ddev_module_developer_needs_default_path <tool> "$@"`
(init.sh) says so and `ddev_module_developer_module_root .` finds a module
(from the project root, `.` would take in `vendor/`). A project-root config gets
it too (Decisions: CI never sees that file, as a run with no arguments already
gets `.`). `needs_default_path` is false when an argument is an existing path
(`ddev_module_developer_has_path_arg --tool=<tool>`, which skips the word after
an option that takes one, `ddev_module_developer_takes_value <tool> <arg>`, so
`-c phpstan.neon` or `--log-junit junit.xml` isn't the path), for phpstan's other
subcommands, `--version`, `--help`/`-h` (`-V`), and for phpunit's `--testsuite`
and `--exclude-testsuite` (a path makes PHPUnit ignore them), `--list-suites`,
`--check-version`, `--atleast-version`, `--generate-configuration`,
`--migrate-configuration` and `--warm-coverage-cache`. `--list-tests`,
`--list-groups`, `--group`, `--filter` and `-c` get the path. Build runs use the
same rule, with `_build_default_path`. phpunit's `_md_split_tests` and
`_md_ci_selection` skip option values the same way.

### 3. Resolve configuration (three-level priority)

1. **Project config** — if a recognised config file exists at `$DDEV_APPROOT`
   (e.g. `phpcs.xml`, `phpstan.neon`, `.stylelintrc.json`), use it as-is and
   exec immediately.
2. **Drupal core config** — for `eslint` and `stylelint` only: if
   `web/core/node_modules` is installed, use `core/.eslintrc.passing.json` /
   `core/.stylelintrc.json` — the exact files Drupal CI uses.
3. **Bundled defaults** — fall back to the add-on's own config files in
   `.ddev/module-developer/config/`.

`phpcs` and `phpcbf` differ: see "phpcs specifics" below.

Inside the container, bundled config files are available at both
`/mnt/ddev_config/module-developer/config/<file>` (DDEV's mount point) and
`${DDEV_APPROOT}/.ddev/module-developer/config/<file>` (the host-side path as seen
from inside the container). Both resolve to the same files. Prefer the
`${DDEV_APPROOT}/.ddev/` form in new command scripts for consistency with how other
paths in the scripts are expressed.

### 4. Environment lines after a standalone run

A command whose results depend on versions CI pins declares which
environment lines it gets, `ddev_module_developer_env_for "<parts>" "$@"`
(init.sh; `php`, `core`, `db`, `phpcs`, `apcu`), runs its tool with
`ddev_module_developer_exec` instead of `exec` and leaves through
`ddev_module_developer_exit <rc>` instead of `exit`. When
`ddev_module_developer_env_due` (stderr a terminal, no build,
`MODULE_DEVELOPER_ENV_WARNINGS` not `0`, no `DDEV_MODULE_DEVELOPER_ENV_QUIET`),
`ddev_module_developer_env_report` prints `ddev_module_developer_env_lines
<parts> <path>` on stderr under `── Environment vs CI ──`; otherwise `_exec`
still `exec`s. Those lines are `ddev_module_developer_env_warnings`' PHP,
core and database lines, filtered, and `ddev_module_developer_phpcs_versions_line`
for the module root of the first existing argument. The parts: phpcs and
phpcbf `php phpcs`; phpstan (`analyse`) `php core`; phpunit `php core db apcu`
(through `_md_run_watched`; `apcu` is `ddev_module_developer_apcu_lines
"site|<PHP_CMD or php>"`); parallel-lint and composer-lint `php`
(composer-lint quiets its parallel-lint); eslint and stylelint `core`; twig-cs-fixer `php core`;
rector (`process`, or no arguments) `php core`. `checks` and `checks-fixes`
export `DDEV_MODULE_DEVELOPER_ENV_QUIET=1` and print their own block once;
`checks-fixes` prints `php core phpcs` before its summary, with
`--env-warnings` / `--no-env-warnings` and the variable, as `checks`
(Decisions: the maintainer chose all three parts, terminal-only for the
tools). Tests: the `checks-fixes` and standalone tests in
`tests/env-warnings.bats` (`write_tty_run`, tests/helpers.bash).

### Reading `.gitlab-ci.yml`

Commands never grep `.gitlab-ci.yml`. They use the shared functions in `init.sh`:

| Function | Prints |
| -------- | ------ |
| `ddev_module_developer_find_ci_yml [<path>]` | the active file's path for `<path>` (default `.`), or nothing |
| `ddev_module_developer_find_ci_yml_for_args "$@"` | the same, starting from the first argument that isn't a flag, else `.` |
| `ddev_module_developer_ci_var <file> <NAME>` | a top-level `variables:` value |
| `ddev_module_developer_ci_job_var <file> <job> <NAME>` | a job's `variables:` value |
| `ddev_module_developer_ci_job_allow_failure <file> <job>` | a job's `allow_failure:` (`true` / `false`) |
| `ddev_module_developer_ci_vars <file>` | every top-level variable, as `NAME<TAB>value` lines (plain scalars only) |
| `ddev_module_developer_ci_job_vars <file> <job>` | every variable under a job, likewise |
| `ddev_module_developer_ci_includes <file>` | each `include:` entry as `project\|ref\|remote` |

**Lookup.** The active file is the first `.gitlab-ci.yml` found walking up from the
starting path, stopping at `${DDEV_APPROOT}`. Only that one file is read; it is never
merged with one further up. A file starts from its directory. A path that doesn't
exist (a glob such as `web/modules/custom/foo/**/*.css`) starts from its longest
existing leading directory. A start outside `${DDEV_APPROOT}` finds nothing. A file
yq can't parse is reported on stderr and treated as absent, and the walk doesn't
continue past it.

**Readers.** Values are read with `yq` (mikefarah v4, shipped in the ddev-webserver
image), so quoting and trailing comments behave as YAML says. The
`NAME: {value: …, description: …}` form is unwrapped. GitLab's `!reference [...]`
tags parse. A variable set under a job is never returned as a top-level one. Each
reader prints nothing for an absent file, job or key, and for non-scalar values (such
as `allow_failure: {exit_codes: …}`). `<file>` may be empty, so
`ddev_module_developer_ci_var "$(ddev_module_developer_find_ci_yml …)" NAME` is safe.
These readers don't expand `$VAR` references (`ci-versions.sh`'s do), and
variables set in the GitLab UI aren't visible.

**Which commands read it.** `checks` (from `TARGET`), `variants` (from its
path argument, via `ci-versions.sh`, which also expands `$VAR` references the
way GitLab does), `phpcs`, `phpstan` and `phpunit` (`ci_tool_var`, see their
sections), and `cspell`, `eslint`, `parallel-lint` and `stylelint` (via
`…_for_args "$@"`) for their `_*_EXTRA` / `_CSPELL_*` variables, through
`ddev_module_developer_ci_job_env_var <yml> <job> <NAME>` (ci-versions.sh,
after `ddev_module_developer_ci_versions_ensure`): the job's `variables:`
(`eslint`, `stylelint`, `cspell`, `composer-lint`), the top level, else the
environment when set (even to `''`), else upstream's default; 1 when none has
it, so `eslint` falls back to `--quiet` and `cspell` to
`.cspell-project-words.txt` only when upstream is unavailable. A value in the
file overrides the same variable in the environment, as before.
`ddev_module_developer_ci_tool_file_var` (which both use) counts a value set
to `''` as set (`_md_file_sets`, from `ci_vars` / `ci_job_vars`), as GitLab
does: `_ESLINT_EXTRA: ''` drops `--quiet`. phpunit's deprecation variables
still let an empty file value fall through to the environment. `cspell`
also passes `_CSPELL_MINWORDLENGTH` to `prepare-cspell.php` (by environment),
and puts `--no-progress` (unless `_CSPELL_SHOW_PROGRESS` is `1`) and
`_CSPELL_EXTRA` (word-split; `-v`/`--verbose` removed for the
`--accept-words` harvest, as CI's dictionary step does) on the command line.


## `checks` command

`checks` is an orchestrator, not a wrapper around a single binary. It calls the other
command scripts directly via `bash "${COMMANDS_DIR}/<script>"` — those scripts run in
the same container context with the same environment variables and working directory.
Using `bash script` (rather than invoking `ddev <command>` again) avoids spawning a
new DDEV process per check, and the individual scripts' `exec` calls propagate exit
codes correctly through the subshell.

### Three phases

**Phase 1 — CI checks** (always, in Drupal GitLab Templates job order):
`composer-lint` ("Composer lint": `composer validate`, then `parallel-lint`) → `phpcs` → `phpstan` → `eslint` → `stylelint` → `cspell` → `twig-cs-fixer` (when templates exist)

**Phase 2 — Bonus checks** (`--bonus` flag only; not part of Drupal CI):
`phpmd` → `phpcompat`

**Phase 3 — PHPUnit** (only when Phase 1 + 2 produced zero hard failures, and only
when the Drupal test bootstrap is installed). The bootstrap check mirrors the phpunit
command itself: `web/core/tests/bootstrap.php` must exist and `vendor/behat/mink`
must be present. When `core/tests` is missing because `drupal/core` was installed
from dist (`ddev_module_developer_core_tests_from_dist`, see "phpunit specifics"),
the skip line says so instead of "Drupal test bootstrap not installed".

### GitLab CI variable integration

`checks` reads variables from the **active** `.gitlab-ci.yml` for its target: the
first one found walking up from `TARGET` (default `.`), stopping at `${DDEV_APPROOT}`.
So `ddev checks web/modules/custom/foo` run from the project root uses the module's
own `.gitlab-ci.yml` when it has one, and the project root's only when it doesn't.
The two files are never merged. `checks` prints the file it used
(`CI settings from: …`) before the first check. The sub-commands it calls are passed
`TARGET` (stylelint gets `TARGET/**/*.css`), so they find the same file. See
"Reading `.gitlab-ci.yml`" below.

**SKIP variables** — a job with its `SKIP_*` variable set to `"1"` is skipped entirely
and shown as `-` in the summary. Does not affect the exit status. Like the
`_*_ALLOW_FAILURE` variables (steps 1 and 2 below), they are read with
`_ci_job_var <job> <parent> <NAME>`: the job's `variables:`, then its
parent's (every variant job `extends:` the plain `phpstan`/`phpunit`, and
GitLab's `rules: if:` sees job variables), then the top level, expanded
(`_md_expand`), `''` counting as set (`_md_file_sets`). `_is_skip <VAR>
[<job> <parent>]` takes the job from `SKIP_JOB`; the variant entries pass
`<tool> (<variant>)` and `<tool>`.

| Variable              | Skips            |
| --------------------- | ---------------- |
| `SKIP_COMPOSER_LINT`  | `composer-lint`  |
| `SKIP_PHPCS`          | `phpcs`          |
| `SKIP_PHPSTAN`        | `phpstan`        |
| `SKIP_ESLINT`         | `eslint`         |
| `SKIP_TWIG_CS_FIXER` | `twig-cs-fixer` |
| `SKIP_STYLELINT`      | `stylelint`      |
| `SKIP_CSPELL`         | `cspell`         |
| `SKIP_PHPUNIT`        | `phpunit`        |

**allow_failure** — a failing job shows as `⚠` (warning) or `✗` (hard failure).
If every failure in the run was a warning, `checks` exits 0 with
`Result: passed with warnings`. If any hard failure occurred, it exits 1 with
`Result: FAILED`. `_allow_failure <job> <VAR> <default> [<use_global>]` decides,
mirroring the rules in upstream `includes/include.drupalci.main.yml`; first match
wins:

1. the per-tool variable (`_PHPCS_ALLOW_FAILURE` etc.), only when `"1"` or `"0"`
2. `_ALL_VALIDATE_ALLOW_FAILURE`, only when `"1"` or `"0"`; validate jobs only,
   not phpunit
3. the job-level `allow_failure: true|false` in the active `.gitlab-ci.yml`, read
   with `ddev_module_developer_ci_job_allow_failure`. The `{exit_codes: …}` form
   reads as nothing and falls through, because local exit codes don't correspond
   to a CI job's
4. the template default: `1` for `phpcs`, `phpstan`, `eslint`, `stylelint` and
   `cspell` (job-level `allow_failure: true` upstream; phpstan via
   `.phpstan-base`); `0` for `composer-lint` and `phpunit`

The job names passed are the upstream ones: `composer-lint`, `phpcs`, `phpstan`,
`eslint`, `stylelint`, `cspell`, `phpunit`. Only the plain job is read; a key on a
variant job (`phpunit (previous minor)`) doesn't apply to the site run.
Optional arguments 5 and 6 are for variant jobs: `<parent job>` is read in
step 3 when the job itself has no key (every `phpstan (…)` variant
`extends: phpstan` and sets no `allow_failure:` of its own, so `phpstan:`'s
key reaches it), and `<strict>` `0` keeps `--strict` from applying (the
Decisions: variant results are unaffected by it); a given `<strict>` makes
the source `variant-default`, whose ⚠ line doesn't mention `--strict`. An
empty `<VAR>` skips step 1. Variant phpunit jobs go through
`_variant_phpunit_allow <job> <variant>` (main.yml @ 293f46e0):
`phpunit (max PHP version)`, `(next minor)` and `(next major)` set
`allow_failure: true` themselves, so `_allow_failure <job> "" 1 0 "" 0`
(no parent: `phpunit:`'s key doesn't reach them); `(previous minor)` and
`(previous major)` set none, so `_allow_failure <job> "" 0 0 phpunit 0`.
No variable applies, not even the deprecated `_PHPUNIT_ALLOW_FAILURE`
(CI has none).

**`--strict` / `--no-strict` / `MODULE_DEVELOPER_STRICT`** — strict mode turns only
step 4 into `0` (shown as `✗ … (--strict; CI allows this failure by default)`).
Explicit project settings in steps 1–3 still give `⚠`. A flag beats the variable.
`MODULE_DEVELOPER_STRICT` is read from the environment (set under
`web_environment`), not from `.gitlab-ci.yml`.

**`_PHPUNIT_ALLOW_FAILURE`** has no upstream counterpart. It is a deprecated alias
in step 1 for phpunit; when it is set, `checks` prints a notice pointing to
`allow_failure:` on the `phpunit:` job. Bonus checks always use allow_failure = 0;
they have no GitLab CI job counterpart.

### CI variants

`checks` sources `ci-versions.sh` after finding `CI_YML` and calls
`ddev_module_developer_ci_versions_load "${CI_YML}"` once, before Phase 1. It
sets `DDEV_MODULE_DEVELOPER_CONNECT_TIMEOUT=2` and `DDEV_MODULE_DEVELOPER_MAX_TIME=10`
first (defaults 5 and 30, used by `variants list`), so an offline run that has to try the
network costs about 2s at most. A cached run adds about 0.15s.

- **Entries.** For each row with `opted_in` = `1` (not `current`), or named
  in `--variants=`, one `variant_jobs` entry per job from
  `ddev_module_developer_ci_versions_jobs <variant>` (main.yml's
  phpstan/phpunit jobs; previous minor has no phpstan job):
  `variant tool job label note php`, separated by `\x1f` (`read` collapses
  empty tab-separated fields, and `note` is often empty). The label is
  `<variant> · <core> · PHP <php>`; `?`/`-` core or PHP is left out. The
  note follows the CI job's rule order: `not run in CI — CORE_… is blank`,
  then `skipped — SKIP_PHPSTAN` / `SKIP_PHPUNIT` (the variant jobs carry
  the skip rules too), then `versions unknown — upstream files unavailable`,
  then `not run in CI — CORE_PHP_MAX equals …` (blank for a named variant:
  it was asked for), then, for phpunit, `NO_TESTS` (below), then any other
  skip reason (`PHP 8.1 not in image`) as
  is. A blank note means "runs if the build is fresh".
- **Build states.** `_variant_builds`, before Phase 1 and before
  `--fresh-current`'s build, sources `variants.sh`, finds the module root of
  `TARGET` (none: every runnable entry says `not run — no module at …`),
  loads its `.gitlab-ci.yml` when it differs from `CI_YML` (as
  `_fresh_current_build` does) and records `VARIANT_STATUS`, `_REASON`,
  `_INSTALLED` and `_DIR` per variant from
  `ddev_module_developer_variant_status`, with the upstream scripts' hashes
  from the cache only. It never builds. It saves the module root as
  `VARIANT_ROOT`.
- **The prompt.** `_variant_prompt`, right after `_variant_builds` (so
  before `--fresh-current`'s build and any check), takes the variants from
  `_variants_wanted`: those with an entry whose note is blank and whose tool
  `_variant_runs_tool` accepts (`phpstan` and `phpunit`, so previous
  minor, which has only a phpunit job, is asked about too),
  unless `VARIANTS=0` or there is no module. Of those, the `stale` ones get
  one question, `[R]ebuild and run (default) / [u]se stale / [s]kip` (an
  unknown answer asks again; EOF is skip), and the `not-built` ones a
  second, `Build and run them? [y/N]`. Both go to stderr and are read from
  stdin, only when `[ -t 0 ]`. DDEV gives a custom command a TTY only
  when its stdout is a terminal too (verified for Step 10), so `ddev
  checks | tee …` doesn't ask. `VARIANT_ACTION[<v>]` becomes `rebuild`,
  `use` or `skip` for each stale one, `build` for each never-built one
  answered `y`; `VARIANT_SKIP_WHY` says why skip applied (`as answered`,
  `no answer`, `no terminal to ask on; …`, or `STALE_BUILDS_FROM`, the
  setting). Not asked about, and unchanged: `failed`, `building`, and
  variants whose entries all have notes (`SKIP_PHPSTAN` and
  `SKIP_PHPUNIT` together). A read answer other than `y` to the second
  question writes the epoch to `<volume>/<module>/.<variant>.declined`
  (`_variant_declined_file`, beside the build; `mkdir -p`; a failed write
  just means asking again) for each listed variant; `y` removes it; EOF
  and no terminal write nothing. For `VARIANT_DECLINE_DAYS` (7) days
  `_variant_declined` keeps a not-built variant out of the question
  (unless it is in `VARIANTS_NAMED`) and sets `VARIANT_DECLINED[<v>]` to
  the day it is asked again: a stdout note before the checks names them
  with `ddev variants build <v>` and `--variants=<v>`, and `_variant_jobs`'
  `-` lines say `not built, as answered; 'ddev variants build <v>' builds
  it; asked again from <date>` (Decisions: the maintainer chose a week,
  with a note on every run until the next ask).
- **`--stale-builds=prompt|rebuild|use|skip` / `MODULE_DEVELOPER_STALE_BUILDS`**
  (default `prompt`). `rebuild`/`use`/`skip` answer the first question
  without asking, on a terminal or not; nothing answers the second, so a
  never-built variant is built only by `y`. `prompt` without a TTY is
  `skip`. A flag beats the variable; an unknown flag value (or a bare
  `--stale-builds`) exits 2, an unknown variable value warns and is
  `prompt`. `VARIANTS=0` comes first: nothing is asked or built.
- **Builds.** `_variant_rebuilds` runs after Phase 2 (the site's lint and
  `--bonus` checks), before Phase 3. It loads `VARIANT_ROOT`'s
  `.gitlab-ci.yml` when it differs from `CI_YML` (reloading afterwards),
  and calls `_quiet_build <root> <variant>` for each `rebuild`/`build`, in
  main.yml's order, under a `── Build <variant> ──` heading. `_quiet_build`
  is `_fresh_current_build`'s build half, shared: the status line,
  `ddev_module_developer_variant_build <root> <v> 0` into `BUILD_OUT`
  (the EXIT trap removes it), the summary or the reason and last 20 lines;
  it sets `QB_DIR`/`QB_INSTALLED`/`QB_PHP` or `QB_FAILED`. A success sets
  the variant's state to `fresh`; a failure to `failed` with the reason
  (also when the preflight left an older built stamp in place).
- **`_variant_jobs <tool>`** records each entry: a note gives `-  <Tool>
  (<label>)  (<note>)`; `VARIANTS=0` gives `not run — --no-variants` (or
  `MODULE_DEVELOPER_VARIANTS is 0`); otherwise by status and action: stale
  with `skip` `stale build — <reasons>; skipped — <VARIANT_SKIP_WHY>`,
  stale and not asked about `stale build — <reasons>; 'ddev variants build
  <v>' rebuilds it`, `build failed — <error>; see 'ddev variants list'`,
  `being built right now`, `not built`. A fresh entry, or a stale one
  with `use`, runs through `run_check` with
  `RUN_ENV=(MODULE_DEVELOPER_DRUPAL_ROOT=<build> MODULE_DEVELOPER_PHP=)`
  (the machinery `--fresh-current` and `variants run` use), labelled
  `<Tool> (<variant> · <installed core> · PHP <V>)`, plus ` (stale build)`
  with the stamp's `inputs.php` for a stale one. phpstan gets
  `_allow_failure "<job>" _PHPSTAN_ALLOW_FAILURE 1 1 phpstan 0`, phpunit
  `_variant_phpunit_allow` (above). The result counts in
  `pass`/`warn`/`fail`, so a `✗` exits 1; a variant phpstan `✗` gates the
  site PHPUnit like any hard failure. A phpunit entry is
  `-  PHPUnit (<label>)  (skipped — preceding checks failed)` (counted as
  skipped) when `VARIANT_PHPUNIT_GATE`, `fail` taken just before
  `_variant_jobs phpunit` (so after the site PHPUnit), is above 0: the
  site's gate, chosen by the maintainer for variants too (CI has none).
  Variant phpunit results don't gate each other. Each phpunit run is
  followed by `_not_run_line <variant label> <variant>` (`-  PHPUnit
  FunctionalJavascript (<variant>)  (not run — N test classes need
  Selenium: …)`, or `need a WebDriver; the one at <url> … isn't answering`,
  from `DDEV_MODULE_DEVELOPER_WEBDRIVER_WHY`; the same helper the current
  build's line uses) and adds the variant to
  `PHPUNIT_BUILDS_RAN`, for the environment warnings.
  `-` lines never touch the counts or the exit code.
- **Order.** `_variant_jobs phpstan` runs after `_variant_rebuilds`, so
  every variant phpstan run (fresh ones too) follows the lint checks. Its
  lines are recorded into an empty `results` and spliced back in at
  `VARIANT_PHPSTAN_AT`, the index just after the site PHPStan's line, so
  the summary order is as before. `_variant_jobs phpunit` follows the site
  PHPUnit.
- **`--variants` / `--variants=a,b` / `--no-variants` /
  `MODULE_DEVELOPER_VARIANTS`** (`0`, `1` (default), or a list as for
  `=`). A flag beats the variable, so `--variants` alone drops the
  variable's list. Names are checked against
  `DDEV_MODULE_DEVELOPER_VARIANTS`; an unknown one or `current` exits 2. A
  named variant that isn't opted in is named on a header line.
- **No `.gitlab-ci.yml`.** With `CI_YML` empty there is no pipeline, so
  every row's `opted_in` (and the Drupal CMS row's) is taken as `0`,
  whatever upstream's defaults say (from 1.17.7 next minor's is `1` while a
  beta or rc exists); a variant named in `--variants=` still runs.
  `variants list` shows upstream's defaults, with a header line saying
  `checks` runs none.
- **Quiet by default.** No opt-ins means no extra output. A
  `CI variant versions: OFFLINE, using the cache from …` header line appears
  only when the status is `offline-cache` *and* there are variant entries. With
  status `unavailable`, one `  -  CI variants  (unknown — …)` line follows the
  phpunit lines.
- **Drupal CMS.** When `ddev_module_developer_ci_versions_dcms_row`'s
  opted field is `1`, or `--variants=drupal-cms`, one more entry (tool
  `drupal-cms`, label `Drupal CMS · [drupal_cms <ref> · ]<template
  basename> <version> · PHP <V>`, note from the row's reason) is
  appended; `_dcms_entry_label`, right after `_variant_builds`, adds the
  ref the build's stamp recorded (`drupal_cms_ref`, built or failed; not
  an unresolved `~`), so a never-built job has none; `_variant_runs_tool`
  accepts it, so it is in the prompt. `_variant_jobs drupal-cms` runs right
  after `_variant_jobs phpunit` (the last line), gated by
  `VARIANT_PHPUNIT_GATE`, and `_dcms_job` runs `run_check "Drupal CMS
  ([drupal_cms <stamp's drupal_cms_ref> · ]<template> <installed template>
  · Drupal <core> · PHP <V>)<suffix>"
  "$(_dcms_allow)" variants run drupal-cms "${TARGET}"`. `_dcms_allow`
  (Decisions: an MR pipeline): `_AUTORUN_DRUPAL_CMS` `all` or `*mr` →
  `_allow_failure "Drupal CMS" "" 0 0 "" 0` (the job-level key, else 0);
  otherwise `1:manual <value>` (`.make-job-manual`'s `allow_failure:
  true`, which no key beats), shown as `(warning — allowed to fail: CI's
  job is manual, _AUTORUN_DRUPAL_CMS is "none")`. No variable or
  `--strict` applies. A `failed` build whose `failed_step` is one of
  the job's steps (a Composer step, or `curl ci/site-templates-ci-test.sh`;
  not empty, `preflight` or `interrupted`; `_dcms_failed_counts`) is the
  job failing: `_dcms_failed_line` records it through `_record_result`
  with `_dcms_allow` (gated too); a preflight failure is a `-` line.
  `_variant_builds` makes such a failed build `stale` when
  `ddev_module_developer_dcms_failed_changes` reports input changes, age
  or (for the curl step) a new `DCMS_SOURCE` (`the last build failed; …`, Decisions: stale once inputs change), keeping
  the error in `VARIANT_FAILED_ERROR`, so `u` reports the recorded failure,
  `s` gives `-` and a rebuild clears it. `run_check`'s recording half is
  `_record_result <label> <allow> <rc> [<why>]`, shared with these lines.
- **`OPT_IN_TEST_CURRENT`.** When the `current` row's `opted_in` is `0` (CI's
  `.opt-in-current-rule` is `!= "1"`), `_opted_out_of_current` records the
  site PHPStan and PHPUnit as `-` (`skipped — opted out of current,
  OPT_IN_TEST_CURRENT is "0"`), counted as skipped. It comes before
  `SKIP_*` and the "preceding checks failed" gate, as the rule comes first in
  CI. `?` (upstream unavailable and the file doesn't set it) keeps them
  running. Lint jobs and the variant jobs are unaffected.
- **`.phpunit-tests-exist-rule`.** CI's phpunit jobs (plain and variant)
  end their rules with `exists: '**/tests/**/*Test.php'`. `NO_TESTS`, set
  before the entries when `ddev_module_developer_module_root "${TARGET}"`
  has no `*Test.php` under a `tests` directory (`find`, pruning `.git`,
  `vendor` and `node_modules`; no module: unset), makes the site PHPUnit a
  counted `-  PHPUnit  (not run in CI — no tests: nothing matches
  **/tests/**/*Test.php)` after the opt-out and `SKIP_PHPUNIT`, is each
  variant phpunit entry's note (after the max PHP check, so a named max PHP
  gets it), keeps `--fresh-current` from building for phpunit, and turns
  off the database comparison. Tests that need PHPUnit to run call
  `add_test_class` (tests/helpers.bash): clean_module has no tests.

### Environment warnings

After the last check and the variant lines, before the `═══` divider, `checks`
prints a `── Environment vs CI ──` block with the lines from
`ddev_module_developer_env_warnings` (in `ci-versions.sh`, after
`ddev_module_developer_ci_versions_load`). Like variant lines they never touch
`pass`/`warn`/`fail`/`skip_count` or the exit code, and they aren't in `results`.
Nothing is printed when everything matches; with any `⚠`, one
`Local results may differ from CI. --no-env-warnings hides this.` line follows.

- **PHP**: `php`'s major.minor against `ci_versions_var current PHP_VERSION`
  (`_TARGET_PHP` unless the project overrides `PHP_VERSION`; the line names
  which).
- **Core**: `\Drupal::VERSION` (one `php -r` that includes the project's
  `vendor/autoload.php`, output buffered; the same process prints the PHP
  version) against `current DRUPAL_CORE` (`CORE_STABLE`). The constraint is
  turned into a range by `_md_constraint_range` (the `~`, `^`, `X.Y.*`,
  `-dev` and exact forms the labels use; others aren't compared). The latest
  stable release in that range comes from Composer's cached Packagist metadata,
  `${COMPOSER_CACHE_DIR}/repo/https---repo.packagist.org/provider-drupal~core.json`
  (DDEV sets `COMPOSER_CACHE_DIR`), the only release list available offline;
  major.minor are compared. Without it, local major.minor is checked against
  the range and the line says `compared by X.Y only`. No network call.
- **Database** (`with_db` = 0 when `SKIP_PHPUNIT`, the current opt-out
  or `NO_TESTS` applies): engine, then major version, against `_TARGET_DB_TYPE` /
  `_TARGET_DB_VERSION` (globals). Local: `SIMPLETEST_DB=sqlite:…` →
  `sqlite`; else `DDEV_DATABASE` (`mariadb:11.8`, `mysql:8.0`,
  `postgres:16` → `pgsql`); else `SELECT VERSION()` / `SHOW server_version`.
  Not with `<build>` 1 (the site's phpunit didn't run). TROUBLESHOOTING.md's
  "The database differs from CI's" gives `ddev utility migrate-database`
  (Decisions: docs only, no CI-style database container; CI's image is
  amd64-only and has its own `my.cnf`). Tests run as the web user, not
  CI's `www-data` (Decisions: kept; the build links to the live checkout).
- **Build databases**: the arguments after `<ci yml>` (the module root's)
  are the builds whose phpunit ran (`PHPUNIT_BUILDS_RAN`: `current` for
  `--fresh-current`, then the variants). Each compares
  `ddev_module_developer_variant_db_kind` (`sqlite -` or the db server's
  `DDEV_DATABASE`; never `SIMPLETEST_DB`) with `_TARGET_DB_TYPE` /
  `_TARGET_DB_VERSION` as its phpunit job sees them
  (`ddev_module_developer_variant_phpunit_var`), through `_md_db_diff`;
  identical differences are grouped into one line, `Database <here> for the
  <a>, <b> and <c> builds; CI uses <there> (…)`. variants.sh must be
  sourced when any are passed (it is, whenever a build ran).
- **PHP_CodeSniffer**: `checks` itself (not `env_warnings`) appends
  `ddev_module_developer_phpcs_versions_line` (variants.sh, after
  `ddev_module_developer_variants_project` for `TARGET`'s module root,
  with that root's `.gitlab-ci.yml` loaded and `CI_YML` reloaded
  afterwards) when `SKIP_PHPCS` isn't set and phpcs didn't run on the
  build (`BUILD_DIR` empty). It compares `squizlabs/php_codesniffer` and
  `drupal/coder` in the installed.json of the phpcs `ddev phpcs` runs (the
  site's `vendor/` when `vendor/bin/phpcs` exists, else
  `/usr/local/composer`) with the current build's (CI's phpcs job
  `needs: [composer]`), as strings without a leading `v`: `⚠ … here (the
  site's|the image's); CI's current build has …` when they differ. With no
  `built` stamp or no installed.json, a `-` line names the local versions
  and why (Decisions: the maintainer chose a line even then). Coder isn't
  pinned in the image.
- **Browser**: `checks` itself appends `ddev_module_developer_browser_lines
  <module root's ci yml> <run>…` (variants.sh) for `BROWSER_RUNS`:
  `_browser_run <name> <variant> <web dir>`, after the site PHPUnit
  (`site current`), the `--fresh-current` one and each variant's, records
  `<name>|<variant>|<core>` when `ddev_module_developer_webdriver` answers and
  `TARGET` has FunctionalJavascript classes CI's `--types` keeps. The local
  browser is `ddev_module_developer_webdriver_browser` (init.sh): the
  WebDriver's `/status`, a Selenium server's first slot stereotype with a
  `browserVersion` (Chromium when `goog:chromeOptions.binary` says so), else
  a plain ChromeDriver's `build.version`; no session (verified on the
  Selenium add-on's `standalone-chromium:155.0`). CI's is `_mdv_ci_browser`:
  the URL in the job's `MINK_DRIVER_ARGS_WEBDRIVER` (else main.yml's
  default or legacy value by core, as `variant_webdriver_args`) picks
  main.yml's `.with-chrome` (`http://selenium:4444`) or
  `.with-chrome-legacy` (`localhost:9515` / `chrome:9515`) service, whose
  `name:` is read with yq from `ddev_module_developer_ci_file
  includes/include.drupalci.main.yml` and `_md_expand`ed (no image is
  written into the code). Major versions are compared (Decisions: Chromium
  and Chrome of one version match); results group like the build databases.
  `⚠` for a pinned tag of another major; `-` for an unpinned one (the legacy
  `webdriver-chromedriver:production`), another URL, an unreadable main.yml,
  or no version in `/status`. TROUBLESHOOTING.md's "The browser differs
  from CI's" gives `ddev dotenv set .ddev/.env.selenium-chrome
  --selenium-chrome-docker-image=selenium/standalone-chromium:<V>`
  (`standalone-chromium` has arm64 images; `standalone-chrome` doesn't).
- **APCu**: `checks` itself appends `ddev_module_developer_apcu_lines
  "${APCU_RUNS[@]}"` (init.sh): each PHPUnit run that happened, as
  `<site|variant>|<php command>` (the site's: `MODULE_DEVELOPER_PHP`'s,
  else `php`; a build's: `php<stamp inputs.php>`, `_build_php`). `⚠` when
  that PHP doesn't load APCu, or has it off for the CLI with
  `MODULE_DEVELOPER_PHPUNIT_APCU=0`; runs grouped as the build databases.
  See "APCu" under "phpunit specifics".
- **Variants CI runs that can't run here**: `checks` itself appends
  `_unrunnable_variant_lines`: one `⚠` per opted-in variant (not one only
  named in `--variants`) with entries whose note is `PHP X not in image`,
  naming those jobs and, by the same allow_failure as their result lines
  (`_allow_failure … phpstan 0`, `_variant_phpunit_allow`, `_dcms_allow`),
  which fail the pipeline (`phpunit (previous major)`: none of its own,
  extends `phpunit`). The result lines stay `-` and uncounted (Decisions:
  "A variant can't be built or run"); this is the run's only sign that CI
  may fail. Jobs CI skips have other notes and aren't named.
- **Unavailable**: values the project sets literally are still compared;
  one `-  <names> not compared with CI  (CI versions unknown — upstream files
  unavailable)` line names the rest.
- `--env-warnings` / `--no-env-warnings` / `MODULE_DEVELOPER_ENV_WARNINGS`
  (default `1`; only `"0"` turns it off).

### `--fresh-current`

`--fresh-current` / `--no-fresh-current` / `MODULE_DEVELOPER_FRESH_CURRENT`
(default `0`; only `"1"` turns it on). `_fresh_current_build` runs after the
header lines and before Phase 1, as CI's `composer` job comes first. It finds
the module root (`ddev_module_developer_variants_module_root "${TARGET}"`),
loads the root's `.gitlab-ci.yml` when it differs from `CI_YML` (and reloads
`CI_YML` afterwards), then calls `ddev_module_developer_variant_build <root>
current 0`, the same function `ddev variants build` uses. It builds when the
build is missing, failed or stale, and is a no-op when it is fresh. Its output
goes to a `mktemp` file (removed on every path, with an EXIT trap) and to the
build's own `build.log`. Only a summary is printed, plus the last 20 lines on
failure.

- **Routing.** `_build_check` runs Composer lint, PHP CodeSniffer, PHPStan and
  PHPUnit through
  `run_check` with `RUN_ENV=(MODULE_DEVELOPER_DRUPAL_ROOT=<build>
  MODULE_DEVELOPER_PHP=)` (`run_check` runs `env "${RUN_ENV[@]}" bash …`),
  so the tools' build branches (see "Running against a variant build")
  apply. Their labels get `(current build · <installed core> · PHP <V>)`.
  The other checks, `--bonus` and the variant lines are unchanged.
- **Failure.** Anything that leaves no usable build sets `BUILD_FAILED`: a
  failed step, the preflight (upstream unavailable, blank versions, no
  `php${V}`), no module, a held lock, or a build that still reads as stale.
  `_on_build` then records each of the four as
  `✗ <name> (current build)  (build failed — <reason>)`, counted in `fail`,
  without running, whatever allow_failure says. PHPUnit is ✗, not "skipped —
  preceding checks failed". The reason is the `Can't build current for …:`
  line, else the stamp's error, else the last line of output.
- **Skips.** `_fresh_current_needed` builds only when at least one of the
  four would run. `SKIP_*` and the opt-out apply as without the flag; with
  `OPT_IN_TEST_CURRENT=0`, Composer lint and PHP CodeSniffer still run on the
  build (CI's `composer-lint` and `phpcs` still `needs: [composer]`). The "preceding checks failed"
  gate stays. With a build, Phase 3's site bootstrap and mink checks are
  skipped, because phpunit's build branch checks the build's own. Every
  test type runs against the build (see "The build's web server" under
  "Running against a variant build"), FunctionalJavascript only when a
  WebDriver answers; when `ddev_module_developer_tests_not_run "${TARGET}"`
  counts FunctionalJavascript classes left out, one `-  PHPUnit
  FunctionalJavascript (current build)  (not run — N test classes need
  Selenium: …)` line follows, counted in `skip_count`.
- **Environment warnings.** With a usable build,
  `ddev_module_developer_env_warnings <with_db> 1 …` leaves out PHP, core
  and the site's database, and `checks` leaves out the PHP_CodeSniffer line; when its phpunit ran, `current` is in
  `PHPUNIT_BUILDS_RAN`, so the build's database is compared:
  `Database MariaDB 11.8 for the current build; CI uses …`. With a failed
  build the lines are the site's.
- **Without the flag** nothing changes: `RUN_ENV` is empty and the labels are
  plain.

**Flags** — the argument loop records each flag as `""` (not given), `"0"` or `"1"`
and resolves it against its `MODULE_DEVELOPER_*` variable afterwards, so later
settings follow the same pattern. Unknown `--*` flags are ignored, for
compatibility.

### Exit codes
- `0` — all checks passed (or all failures were warnings)
- `1` — one or more hard failures occurred


## `parallel-lint` specifics

`parallel-lint` wraps `php-parallel-lint/php-parallel-lint`. It is the fastest check
in the suite because it only validates PHP syntax (parse errors) and nothing else.
In the Drupal GitLab CI pipeline it runs inside the `composer-lint` job as the first
quality gate, providing immediate feedback on broken PHP before heavier tools run.

The command passes `-e php,module,install,theme,inc,profile` to match the
file types Drupal CI checks, and `--exclude vendor --exclude node_modules` to avoid
scanning third-party code. `_PARALLEL_LINT_EXTRA`, as CI's `composer-lint` job sees it (see "Which
commands read it"), is injected as extra flags.

The binary is symlinked as `/usr/local/bin/parallel-lint` (not `php-parallel-lint`,
which is the legacy alias). `checks` runs it through `composer-lint` (below), so
the skip variable is `SKIP_COMPOSER_LINT` (not `SKIP_PARALLEL_LINT`): in CI the
tool lives inside the `composer-lint` job.


## `composer-lint` specifics

`composer-lint` is CI's `composer-lint` job (main.yml @ 293f46e0), the
"Composer lint" line of `checks` (`SKIP_COMPOSER_LINT`,
`_COMPOSER_LINT_ALLOW_FAILURE`; no `allow_failure:` upstream, so `✗` by
default). In CI's order:

1. `composer validate` in the build root: the `composer.json` CI generates
   (`$CI_PROJECT_DIR`), against a build only (`--fresh-current`, `variants
   run current composer-lint`). On the site a note says it was left out.
2. `composer validate --no-check-lock` in the module root, when it has a
   `composer.json`: CI's composer job restores the module's original into
   `$DRUPAL_PROJECT_FOLDER` and the job moves its `composer.lock` aside, so
   it is the live module's own file without a lock check; nothing in the
   module is moved. The module root is `ddev_module_developer_module_root`
   of the first existing non-flag argument, or the build's
   `DDEV_MODULE_DEVELOPER_BUILD_SOURCE`.
3. `bash <commands>/parallel-lint "$@"`, which routes to the build itself.

Against a build (`ddev_module_developer_drupal_root`), Composer runs as
`<build PHP> $(command -v composer)` with `_mdv_composer_env` (CI's
`COMPOSER_*` variables, the build's `COMPOSER_HOME`). CI stops at the first
failing step; here every step runs (Decisions: the maintainer chose one line
per CI job, every step run and reported) and the command exits 1 when any
failed, ending with `composer-lint failed: <step> (exit N); …`. Arguments go
to parallel-lint. In `checks`, a missing parallel-lint (an old image) is a
note on the line (`RUN_NOTE`), no longer a skip, since the validation still
runs. Tests: `tests/fixtures.bats` (real Composer) and the `--fresh-current`
test in `tests/checks-variants.bats` (its composer shim's `validate`, with
`SHIM_VALIDATE_FAIL`).


## PHPStan specifics

The Drupal GitLab CI Docker image pre-installs `mglaman/phpstan-drupal`, so the
template's `phpstan.neon` does not reference it explicitly. Locally there is no
pre-built image, so the `phpstan` command must inject the extension when no
project-level config is found.

A complication: `mglaman/phpstan-drupal`'s autoloader calls
`InstalledVersions::getInstallPath('drupal/core')`. When PHPStan runs as a globally
installed phar its bundled `Composer\InstalledVersions` only knows about global
packages, so the lookup throws `OutOfBoundsException`. The fix is to load the
project's `vendor/autoload.php` as a `bootstrapFiles` entry **before** the mglaman
extension loads. The `phpstan` command builds two temporary neon files at runtime to
guarantee that ordering:

```
BOOTSTRAP_NEON  → parameters.bootstrapFiles: [project vendor/autoload.php]
TMPCONFIG       → includes: [BOOTSTRAP_NEON, extension.neon, rules.neon] + parameters
```

Both temp files are deleted after PHPStan exits.

### CI's level and options

`.phpstan-base` runs `phpstan analyze . --autoload-file=… $LEVEL
$_PHPSTAN_EXTRA`, `LEVEL` being `--level=$_PHPSTAN_LEVEL` when that is set.
The command reads both with `ci_tool_var <yml> phpstan <variant>` (`CI_ARGS`)
and inserts them right after `analyse`/`analyze`, so the caller's arguments
come later and win: on the site (also with a project-root config, as CI
applies them whatever the config) and against a build (after the no-argument
default). Other subcommands don't get them.

### The baseline

CI's `assets/phpstan.neon` (used when the module has no `phpstan.neon`,
`.neon.dist` or `.dist.neon`) has `includes: [BASELINE_PLACEHOLDER]`, which
`.phpstan-base` replaces with `$_PHPSTAN_BASELINE_FILENAME` (upstream default
`phpstan-baseline.neon`) after `touch`ing it in the module folder. The bundled
config leaves the include out, and the command adds it instead: the name
comes from `ddev_module_developer_ci_tool_var <yml> phpstan <variant>
_PHPSTAN_BASELINE_FILENAME` (after `ddev_module_developer_ci_versions_ensure`;
`phpstan-baseline.neon` when upstream is unavailable), and the file is
included by absolute path only when it exists (nothing is written into the
module). Site runs add it to the temp config after the bundled config, from
the module root (`_module_root`), not the current directory; build runs, which
otherwise pass `--configuration=<bundled>`, pass a temp neon of the bundled
config and `<module folder in the build>/<baseline>`, removed by an EXIT
trap (shared with next major's restore), so they don't `exec`. A module's own
config must include its baseline itself, as in CI.

### Extensions registered by the site but absent in CI

`phpstan/extension-installer` registers every extension in the site's
`vendor/` (via `GeneratedConfig.php`) whatever config is passed. The project
CI builds is `drupal/core-dev` (which brings `mglaman/phpstan-drupal`,
`phpstan-deprecation-rules` and `phpstan-phpunit`), merged with the module's own
`require`/`require-dev` (`scripts/expand_composer_json.php` in GitLab
Templates). Unless the project root has a config, the command therefore
neutralises two extensions that change results on ordinary Drupal code, with
the bundled config and with a module's own `phpstan.neon` (`.neon.dist`,
`.dist.neon`) in the current directory alike:

- **phpstan-strict-rules**: its `strictRules:` block is copied from the
  installed `rules.neon` with every leaf set to `false`. The core parameters it
  overrides (`checkFunctionNameCase`, `polluteScope…`, etc.) are reset to
  PHPStan's defaults. `allRules: false` alone is not enough, because
  `checkFunctionNameCase` makes core's level-0 rules report `staticMethod.nameCase`.
- **shipmonk/dead-code-detector**: its `shipmonkDeadCode.detect:` block is
  copied from the installed `rules.neon` with every leaf set to `false`, so the
  version-specific shape (e.g. nested `deadProperties` from 1.0) always matches.
  Pre-0.13 versions have no `detect:` and get identifier `ignoreErrors` instead.

Each block goes in its own temp neon (so the copied indentation never mixes)
included after the bundled config, or after the module's config: the temp
config is then `includes: [<module>/phpstan.neon, <neutralising neons…>]`, and
PHPStan resolves the relative paths in an included file from its directory, so
the module's `excludePaths` and baseline keep working. When nothing needs
neutralising, the module config is passed as `--configuration=./<file>`, as
before (and the unused temp config is removed before `exec`). A package is
only neutralised when:

- the project-local binary runs;
- `GeneratedConfig.php` lists the package;
- the module root's `composer.json` doesn't require it.

PHPStan rejects parameters no loaded extension declares, so they can't be added
unconditionally. `phpstan-prophecy` (type extension only) and `phpat` (inactive
until tests are registered) are harmless and left alone. A project-root config
is never altered: it is the site's own, and decides what runs.


## phpcs specifics

`ddev_module_developer_phpcs_standard "$@"` (init.sh, after
`ddev_module_developer_ci_versions_ensure`) prints the standard both commands
pass as `--standard=` (nothing when the arguments have `--standard`). CI's
phpcs job runs from `$CI_PROJECT_DIR`, where phpcs finds the module's own
config, else it fetches `assets/phpcs.xml.dist`; the site root's config,
which CI never sees, is kept between the two (Decisions: maintainer's choice):

1. `ddev_module_developer_module_root` (init.sh; moved from variants.sh,
   which keeps `…_variants_module_root` as a wrapper) of the first existing
   non-flag argument, else `.`: its `.phpcs.xml`, `phpcs.xml`,
   `.phpcs.xml.dist`, `phpcs.xml.dist` (phpcs's own order);
2. `${DDEV_APPROOT}`'s, in the same order;
3. `ddev_module_developer_ci_asset phpcs.xml.dist` (ci-versions.sh), a
   wrapper of `ddev_module_developer_ci_file assets/<name>`:
   `<upstream cache>/<path>` for the resolved ref (`includes/…` under
   the include's repo and ref, everything else under the files ref), with the same TTL
   and offline fallback as the other upstream files, a content check
   (`_md_upstream_file_ok`: `.php` has `<?php`, `.json` and `.yml` parse) before
   anything is used or cached; 1 when there is none or the cache isn't
   writable (`ci_file <path> <dest>` copies instead, downloading straight
   to `<dest>` when the cache can't be written);
4. the bundled `config/phpcs.xml`, with a note on stderr.

Passing it explicitly makes the choice independent of the working directory.
Nothing is written into the project (earlier versions downloaded
`phpcs.xml.dist` into `${DDEV_APPROOT}` from a hard-coded `default-ref`).
`phpcs` also appends `_PHPCS_EXTRA` (`ci_tool_var <yml> phpcs current`,
word-split) after `-s --standard=…`, with `--report-width=120` unless the
variable sets a width (CI's `--colors` is left out); the arguments come last.
`phpcbf` gets the standard only. With `MODULE_DEVELOPER_DRUPAL_ROOT` set to a build, `phpcs` runs the build's phpcs instead (see "Running against a variant build"); with `MODULE_DEVELOPER_PHP`, the site's phpcs runs on that PHP. tests: `tests/binary-precedence.bats` (with
the fixture `tests/testdata/upstream/assets/phpcs.xml.dist`, verbatim) and
`tests/config-cascade.bats` (real phpcs; `phpcs -e` names the standard).

## phpcompat specifics

`phpcompatibility/php-compatibility` only supports phpcs ^3.x, not ^4.x. The
global Composer install uses phpcs ^4 (matching Drupal 11 CI). To avoid a version
conflict, `phpcompat` installs its own isolated phpcs 3.x + PHPCompatibility suite
under `/usr/local/phpcompat/` and always invokes that binary directly — never the
project-local or global phpcs 4.x binary.

`testVersion` is `<min>-`, where `<min>` is
`ddev_module_developer_ci_versions_min_php`: the lowest PHP of the current
composer job (it runs even with `OPT_IN_TEST_CURRENT=0`) and every opted-in
variant CI would run (one only missing `php${V}` here still counts; one CI
suppresses doesn't). There is no upstream phpcompat job, so this is "the lowest
PHP the module's code has to run on in CI". The `.gitlab-ci.yml` is found with
`…_find_ci_yml_for_args "$@"`, and downloads use the same 2s/10s timeouts as
`checks`. With nothing resolvable (upstream unavailable), the local `php`'s
major.minor is used and the printed line says so. An argument containing
`testVersion` disables all of this.


## phpunit specifics

From Drupal 12, `drupal/core` dist packages leave out test files (core issue
#3067979), so a dist install has no `core/tests/bootstrap.php`. CI installs core
from source. `ddev_module_developer_core_tests_from_dist` (in `init.sh`) returns 0
when `${DDEV_DOCROOT}/core` exists, `core/tests` doesn't, and
`vendor/composer/installed.json` records `installation-source: dist` for
`drupal/core` (read with `jq`). `phpunit` then prints how to reinstall core from
source (`composer config preferred-install.drupal/core source`, `composer reinstall
drupal/core`) instead of the generic "bootstrap not found"; `checks` shows it in
the PHPUnit skip line. The check runs only on the no-project-config path, as the
bootstrap check does.

### Core's config and deprecations (run-tests.sh parity)

CI's default phpunit job (`_PHPUNIT_CONCURRENT: 1`) runs core's
`run-tests.sh`. Its `PhpUnitTestRunner::prepareCommand()` runs PHPUnit with
core's `phpunit.xml.dist` and, read in core 11.4 and 11.5:

- **11.5 and later:** `--fail-on-deprecation`, plus
  `--fail-on-phpunit-deprecation` unless `PHPUNIT_FAIL_ON_PHPUNIT_DEPRECATION`
  is false (`FILTER_VALIDATE_BOOLEAN`).
- **Up to 11.4:** the same flags only when `SYMFONY_DEPRECATIONS_HELPER`
  isn't `disabled`. The job's `.deprecation-handling-options` sets it to
  `disabled` when it is empty.

When there is no project `phpunit.xml(.dist)` and no `-c`/`--configuration`/
`--no-configuration` argument, `phpunit` does the same (`_md_deprecations`):
`--configuration=<web>/core/phpunit.xml.dist`, those flags and that default.
The core version is `ddev_module_developer_core_version` (init.sh, read
from `core/lib/Drupal.php`); none are added for Drupal 10 or an unreadable
version. The three variables come from the active `.gitlab-ci.yml`
(`ddev_module_developer_ci_tool_file_var <yml> phpunit <variant> <NAME>`:
`phpunit (<variant>)`, `phpunit:`, top-level; the variant is `current` for
the site, the build's otherwise), else the environment (kept as a local
override), else upstream's default (`ci_versions_var ""`, so
variables.yml's `PHPUNIT_FAIL_ON_PHPUNIT_DEPRECATION: '0'` applies).
`ddev_module_developer_ci_versions_ensure` (init.sh) sources `ci-versions.sh`
and loads it (2s/10s timeouts) when a build's setup hasn't; with status `unavailable` a note goes to stderr.
`ddev_module_developer_ci_tool_var` is the same with upstream's default
last (`variant_phpunit_var` wraps it). The config is used **in place**, not as CI's binary mode copies
it (`copy-core-phpunit-xml` + `prepare-phpunit-xml.php`, which removes
`<source>`): `<source ignoreSuppressionOfDeprecations="true">` is what makes
PHPUnit report `@trigger_error()` deprecations from core's `includes/`
(verified on 11.5: without it `drupal_requirements_severity()` was not
reported).

**Against a build** (no module `phpunit.xml(.dist)` in use; see "CI's test
selection"), `_md_split_tests 1` keeps every existing file and directory
argument, made absolute (`realpath -s`). It excludes the
`tests/src/<type>` directories below each directory that isn't in a
`tests/src/<type>` itself (`ddev_module_developer_type_test_dirs`, `find
-L`, so the build's links are followed) for the types CI's `--types`
leaves out, and, when `ddev_module_developer_webdriver` (init.sh) fails,
FunctionalJavascript, whose classes it counts
(`ddev_module_developer_test_count <dir> js`) and reports on stderr with
`DDEV_MODULE_DEVELOPER_WEBDRIVER_WHY`, not run.
`lib/phpunit-config.php` writes a copy of core's config with one
`module-developer` test suite of those paths and `<exclude>`s (its
`--exclude=<dir>` arguments), at
`<build>/<web>/core/.module-developer-phpunit-XXXXXX.xml` (next to the
original, so its relative paths resolve; removed by an EXIT trap). PHPUnit
gets no path arguments, so this works with PHPUnit 9 too. With only
FunctionalJavascript tests left out, nothing runs (exit 0).
`ddev_module_developer_webdriver` reads the URL (third element) from the
web container's `MINK_DRIVER_ARGS_WEBDRIVER` with `jq` and needs
`<url>/status` to answer within 2s (Decisions: any WebDriver, not only the
Selenium add-on's service; checked once per process, so `checks` calls it
in its own shell before the command substitution that counts). A module `.deprecation-ignore.txt` is merged
with core's at the build root (CI's `cat … >>`), replacing the link to it.
A WebDriver that answered when a run started and doesn't once it failed
(`ddev_module_developer_webdriver_gone`, init.sh: a fresh `/status` check,
which also resets the cached one) gets
`ddev_module_developer_webdriver_gone_hint` on stderr: phpunit runs every
site and build run through `_md_run_watched <command>` (run, hint, exit with
its code; the site checks the WebDriver first only when
`MINK_DRIVER_ARGS_WEBDRIVER` is set), so nothing `exec`s there. `checks`'
`_webdriver_watch` (before each site, `--fresh-current` and variant phpunit
run; with the label after its `_browser_run` and `_not_run_line`) records an
uncounted `-  The WebDriver stopped answering during <label>  (…)` line,
whatever the result, and later builds then see no WebDriver: the OOM kill
the "crash or crawl" TROUBLESHOOTING entry describes (the Selenium add-on's
container doesn't restart). Test hook: the build shims' `SHIM_HOOK`
(tests/helpers.bash).

### APCu

CI's PHP images (`drupalci-environments` `php-<V>-ubuntu-apache`, the
`_TARGET_PHP_IMAGE_VARIANT`) install APCu and set `apc.enable_cli = 1` in
both `conf/php/php-cli.ini` and `php.ini` (verified on the `production`
branch, 8.3 to 8.5). The web container loads APCu with `apc.enable_cli = 0`,
so a test process's ChainedFastBackend used no APCu here: a
FunctionalJavascript test reading config after a browser click, without
`refreshVariables()`, passed locally and failed in CI (Context #3024598).
`ddev_module_developer_phpunit_apcu <php>` (init.sh), called by phpunit
before it starts PHPUnit (site: `${DDEV_MODULE_DEVELOPER_PHP_CMD:-php}`,
before the project-config branch; build: the build's PHP, right after `cd
<build>`), exports `PHP_INI_SCAN_DIR="${PHP_INI_SCAN_DIR}:<add-on>/php-apcu"`
(an empty entry is PHP's compiled scan directory, so each `php${V}` keeps its
own `conf.d`) when `ddev_module_developer_apcu_state <php>` is `off` (loaded,
not on for the CLI; the last output line, because the tests' PHP shims print
one first). An environment variable rather than `-d`: run-tests.sh's
per-class processes (`#!/usr/bin/env php`, `--php`) inherit it, and the
site's PHPUnit runs through its shebang. Nothing for `missing` (no flag PHP
could fail on), for `on`, or with `MODULE_DEVELOPER_PHPUNIT_APCU=0` (only
`"0"`). Only phpunit does this (CI's other CLI tools have APCu too, but no
result depends on it). The build's built-in server (`cli-server` SAPI, which
`apc.enable_cli` doesn't govern) and DDEV's php-fpm already have APCu on, as
CI's Apache does. Verified with a FunctionalJavascript test that reads
`system.site` after a browser request: stale (as CI) with it, passing with
the opt-out or `refreshVariables()`.

### CI's test selection

`ddev_module_developer_ci_phpunit_selection <yml> <variant>` (ci-versions.sh;
`.phpunit-check-extra-variable` and `.phpunit-base-script` at 293f46e0)
reads `_PHPUNIT_CONCURRENT`, `_PHPUNIT_TESTGROUPS`, `_PHPUNIT_EXTRA` and
`_RUNTESTS_EXTRA` with `ddev_module_developer_ci_tool_var` (no environment
step) and sets `MD_PU_*`: CI's backwards-compatible copy of `_PHPUNIT_EXTRA`
into a blank `_RUNTESTS_EXTRA` (both `sed`s, verbatim), `-` as empty, and
CI's two wrong-runner checks (its regexes, verbatim), which return 1 with
`MD_PU_ERROR` (the command exits 1, as the job does). `_PHPUNIT_TESTGROUPS`
(spaces removed; not `--all` or blank) becomes `--group`. `0`:
`_PHPUNIT_EXTRA` word-split. `1`: `_RUNTESTS_EXTRA` translated (for the site, and for build runs that use the binary; others run run-tests.sh itself with `MD_PU_RUNTESTS`, see "Running against a variant build"), from
run-tests.sh's option list (core 11.4's
`TestRunner/Configuration.php`): `--types` to the `tests/src/<dir>` names
(`_MD_PU_TYPE_DIRS`, PhpUnitTestDiscovery's map; Unit-Component is
core's), `--suppress-deprecations` (no deprecation flags,
`SYMFONY_DEPRECATIONS_HELPER=disabled`, as `prepareCommand()`),
`--phpunit-configuration` to `--configuration`; run-only options dropped;
`--module`, `--class`, `--file`, `--directory`, `--list*`, `--clean` and
positional words noted as not applied. Another `_PHPUNIT_CONCURRENT` value
runs as `1`, with a note (CI runs nothing).

`phpunit`'s `_md_ci_selection` prints the notes to stderr and puts CI's
`--group` and options before the arguments (`CI_ARGS`), leaving out the
group when the arguments have `--group`, `--filter`, `--testsuite` or a
test file. `_md_ci_fail_flags` empties `FAIL_FLAGS` for `0` (binary mode
has no run-tests.sh) and for `--suppress-deprecations`. Against a build,
the module's `phpunit.xml(.dist)` is used only with `0`: run-tests.sh
passes core's config (`Config::get('phpunit-configuration')`, default
`<root>/core`; verified on core 11.1, 11.3 and 11.4). With `0`,
`phpunit-config.php --no-source` drops `<source>` and `<coverage>`, as
CI's `prepare-phpunit-xml.php`. On the site, `--types` or `0` makes
`_md_split_tests 0` (no WebDriver check) and a temp copy of core's config
at `<web>/core/.module-developer-phpunit-XXXXXX.xml` (EXIT trap; no
`exec`); otherwise core's config in place, as before; a project-root
`phpunit.xml` gets `CI_ARGS` only. `checks`' `_not_run_line` follows the
same rules (`ddev_module_developer_tests_not_run <dir> <types>`), but not
`--group` (Decisions: the count is informational). Tests:
`tests/binary-precedence.bats` (the build and site shims) and the not-run
line in `tests/checks-variants.bats`.


## cspell specifics

`scripts/prepare-cspell.php` and, when the module has no `.cspell.json`,
`assets/.cspell.json` come from `ddev_module_developer_ci_file <path> <dest>`
(see "phpcs specifics"), after `ddev_module_developer_ci_versions_ensure`; with
neither a download nor a cached copy the command exits 1 before touching the
module. Nothing is downloaded from a hard-coded URL.

`cspell` has no native autofix — there is nothing in a source file to rewrite for
a spelling issue. `ddev cspell --accept-words` does not fix any misspellings; it
only suppresses future failures by accepting every currently-flagged word into
the project dictionary. The name is deliberately not `--fix`, to avoid implying
it fixes anything — accepting a genuine typo into the dictionary just hides the
technical debt instead of resolving it.

The command strips `--accept-words` out of `"$@"` before the flag reaches the
`cspell` binary, re-runs `cspell` with `--words-only --unique` to collect just
the unrecognised words, and merges them into the project dictionary
(`_CSPELL_DICTIONARY`, default `.cspell-project-words.txt`) in the current
directory — deduplicated and sorted with `sort -u`, creating the file if it
doesn't exist. It always exits 0 unless the harvesting run produced no words
*and* exited non-zero, which signals a real tool failure (e.g. a config error)
rather than "nothing to accept".

Because it can silently paper over real spelling mistakes, `--accept-words` is
**not** wired into `checks-fixes` — unlike `phpcbf`, `eslint --fix`, and
`stylelint --fix`, it doesn't fix anything, so it doesn't belong alongside tools
that do.

### `.gitignore` handling

In CI the module is a fresh clone, so gitignored files never exist there. To
match that, both cspell runs (the normal check and the `--accept-words`
harvest) pass `--gitignore --gitignore-root <R>`, where R is the module's own
git root. `--gitignore-root` stops cspell from reading any `.gitignore` above R.

The trap is a Composer-installed module under `web/modules/contrib/` with no
`.git` of its own, inside a site repo whose `.gitignore` ignores that
directory. Naively applying `--gitignore` there skips every file. cspell 8 then
prints `Files checked: 0` and exits 1, which looks the same as "issues found"
by exit code, and it exits 0 if `mustFindFiles` is off. So the flags are added
only when **all** of these hold:

1. Every scanned path resolves (`git rev-parse --show-toplevel`) to the same
   root R. Scanned paths are each existing positional argument (a file via its
   directory), plus the current directory when there are no positional
   arguments or when one doesn't exist on disk (a glob, which expands relative
   to the current directory). This covers a bare `ddev cspell`, `checks`
   calling `cspell "${TARGET}"` from the project root, and a single file.
2. R is `${DDEV_APPROOT}` or below it.
3. No scanned path is itself ignored by R (`git check-ignore`, which also
   matches ignored ancestor directories). This rejects the site-repo case and
   an explicitly named gitignored file.

Otherwise the flags are left off, so behaviour is unchanged. This includes no
`git`, no repo, differing roots, and any git error (e.g. "dubious ownership").
When they are on and cspell reports `Files checked: 0`, the command prints a
warning and exits non-zero. It captures cspell's stderr to find that summary,
so stderr is shown after stdout in that mode.

Known limitation: a file that is tracked but also matches a `.gitignore`
pattern exists in a CI clone but is skipped locally. `--gitignore` matches
patterns only and cspell cannot re-include an excluded file, so instead the
command runs `git ls-files --cached --ignored --exclude-standard` over the
scanned paths and prints a warning listing any such files (capped at 20) before
cspell runs. The warning doesn't change the exit code.


## `variants` and `ci-versions.sh` specifics

`ddev variants list [path]` prints one row per Drupal GitLab CI composer
variant (`current`, `max-php`, `previous-minor`, `previous-major`,
`next-minor`, `next-major`): opted in or not, core constraint, PHP version,
stability, a status (always `not built` for now; `unknown` when upstream is
unavailable) and a note saying why CI would skip the variant or why it can't
run here. `checks` reports the same rows and runs phpstan and phpunit
against the fresh builds of opted-in variants (see "CI variants" under
`checks`); it builds only when asked (its prompt, `--stale-builds=rebuild`,
`--fresh-current`). The build subcommands are
described under "Variant builds" below.

The logic lives in `module-developer/lib/ci-versions.sh`, sourced after
`init.sh`. `ddev_module_developer_ci_versions_load <ci_yml>` loads everything;
`ddev_module_developer_ci_versions_rows` prints tab-separated rows
(`name job opted_in core php stability skip_reason`; only the last field can
be empty); `ddev_module_developer_ci_versions_var <variant|""> <NAME>` returns
any variable expanded as a variant's composer job (or the globals) sees it;
`ddev_module_developer_ci_versions_jobs <variant>` prints the variant's
phpstan/phpunit jobs as `tool<TAB>job name` (e.g. `phpstan (next minor)`);
`ddev_module_developer_ci_versions_min_php` prints the lowest PHP CI uses (see
"phpcompat specifics"); `ddev_module_developer_env_warnings [<with_db>] [<build>] [<ci yml> <variant>…]` prints
the environment lines (see "Environment warnings" under `checks`);
`ci-versions.sh` and `variants.sh` are sourced inside functions too
(`ddev_module_developer_drupal_root`, `_variant_builds`), so their
associative arrays are `declare -gA`: a plain `declare -A` would be local to
the sourcing function and gone when it returns.
`ddev_module_developer_ci_versions_names <variant>` lists every variable name a
variant's composer job can see; `ddev_module_developer_ci_versions_scripts`
fetches `scripts/expand_composer_json.php` and `scripts/symlink_project.php`
for the resolved ref into `<cache>/scripts/` (same TTL and offline fallback,
`DDEV_MODULE_DEVELOPER_SCRIPTS_DIR` / `_STATUS` / `_NOTE`). The template job
variables include `.composer-base`'s `COMPOSER_NO_INTERACTION` and each job's
`IGNORE_PROJECT_DRUPAL_CORE_VERSION: 1`.
`DDEV_MODULE_DEVELOPER_CONNECT_TIMEOUT` / `DDEV_MODULE_DEVELOPER_MAX_TIME`
(seconds, defaults 5 / 30) set the curl timeouts; they're internal, set by
callers, not user settings.

- **No hard-coded versions.** Never write a `CORE_*` or PHP value into the
  code. They are literals in upstream's `include.drupalci.hidden-variables.yml`,
  edited by hand on each Drupal release. The resolver downloads that file and
  `include.drupalci.variables.yml` for the resolved ref. What *is* written down
  is the shape of the `composer (…)` jobs in `include.drupalci.main.yml` (job
  names, the variable *references* each job sets, the `.opt-in-*-rule` and
  `.check-max-php-version-rule` conditions, which variants have a phpstan and
  a phpunit job), as read at `default-ref` commit `293f46e0` (1.17.7). Re-check it when
  upstream changes those jobs.
- **Templates ref, as a push/MR pipeline:** a literal `ref:` on the
  gitlab_templates `include:` (or the ref in a `remote:` URL), else
  `default-ref`. The repo: the include's literal `project:`, else
  `project/gitlab_templates`. `_GITLAB_TEMPLATES_REF` / `_GITLAB_TEMPLATES_REPO`
  in `.gitlab-ci.yml` are ignored (upstream `variables.yml`: "otherwise ignored
  due to the priority of global variables"; drupal.org appears to set them at
  instance level), so the template's `ref: $_GITLAB_TEMPLATES_REF` means
  `default-ref`. When the file sets them, `DDEV_MODULE_DEVELOPER_TEMPLATES_IGNORED`
  is set and `variants list` prints a note.
- **Scripts and assets ref, as `get-file-via-curl.sh`:** main.yml's
  `.calculate-gitlab-ref` fetches every `scripts/…` and `assets/…` from
  `$_CURL_TEMPLATES_REPO` / `$_CURL_TEMPLATES_REF`, falling back to
  `_GITLAB_TEMPLATES_REPO` / `_REF` (the instance's: `project/gitlab_templates`,
  `default-ref`), not from the include's ref; upstream's
  `docs/info/templates-version.md` tells a project that pins `ref:` to set
  `_CURL_TEMPLATES_REF` too. `_md_resolve_files_ref` reads both from the file's
  top-level variables (a single `$VAR` expanded; `$_GITLAB_TEMPLATES_*` is the
  default) into `DDEV_MODULE_DEVELOPER_FILES_REPO` / `_REF` / `_REF_SOURCE`.
  `_md_download_file` takes `includes/…` from the include's repo and ref and
  everything else from these; `_md_files_cache_dir` (the same directory when
  the two agree) holds `scripts/` and `assets/`. `variants list` prints a
  `Scripts, assets:` line when they differ from the include, and
  `ddev_module_developer_ci_versions_files_note` when a pinned include has no
  `_CURL_TEMPLATES_*`. The scripts' hashes are build inputs, so a change of
  scripts ref makes a build stale only when the scripts differ.
- **Precedence, as GitLab:** upstream files < `main.yml` globals
  (`PHP_VERSION: $_TARGET_PHP`, `DRUPAL_CORE: $CORE_STABLE`) < project top-level
  `variables:` < the template job's `variables:` < the project's `variables:` for
  the same job. `$VAR` / `${VAR}` references are expanded recursively, `$$` is a
  literal `$`. So a top-level `DRUPAL_CORE` reaches no variant.
- **PHP binaries:** `php${V}` is looked up on `PATH` at run time (the set in
  the ddev-webserver image moves with DDEV releases). Never list versions.
- **Cache:** `${DDEV_MODULE_DEVELOPER_DATA_DIR}/cache/upstream/<repo>@<ref>/`
  (`/` becomes `--`), with a `fetched-at` epoch stamp. Fresh for
  `MODULE_DEVELOPER_UPSTREAM_CACHE_TTL` hours (default 24; `0` = always
  download). A failed download falls back to the cache whatever its age and
  says `OFFLINE` (or `DOWNLOAD FAILED` for an HTTP error); with no cache, rows
  show `?` and `unknown`. Downloads go to a `mktemp -d` that is removed on every
  path. If the volume isn't mounted or writable, results are still shown and
  the note says they weren't cached.
- **Test-only override:** `MODULE_DEVELOPER_TEMPLATES_BASE_URL` replaces
  `https://git.drupalcode.org` in
  `<base>/<repo>/-/raw/<ref>/includes/include.drupalci.<name>.yml`, and may be
  `file://`. `tests/ci-versions.bats` uses it with the fixtures in
  `tests/testdata/upstream/` so tier-1 tests need no network. Likewise
  `MODULE_DEVELOPER_CMS_RELEASES_URL` replaces the Drupal CMS release
  history `get-dcms-tag.php` reads (see "The Drupal CMS job"). Don't
  document either for users.


## The module-developer volume

`docker-compose.module-developer.yaml` (installed into `.ddev/`) mounts a named
volume, `${DDEV_SITENAME}-module-developer`, at `/var/lib/module-developer`
in the web container. It holds the upstream cache and the variant builds. It is a Docker volume, not a `.ddev/` directory, so Mutagen never syncs
it and git never sees it.

- **Ownership.** A new named volume copies the owner and mode of the image
  directory it is mounted on; without one it is `root:root 0755`, which the web
  user can't write. `web-build/Dockerfile.module-developer` therefore creates
  `/var/lib/module-developer` owned by DDEV's `$uid:$gid` build args (mode
  0775). This only applies when the volume is first created, so a volume made
  without it (an old `web-build/Dockerfile` that DDEV didn't replace) stays
  root's: `ddev_module_developer_volume_not_writable` (init.sh) says how to
  recreate it.
- **The Dockerfile.** It is a `Dockerfile.*` snippet, which DDEV adds after
  its own base (`FROM`, `ARG uid`/`gid`), so it has no `FROM` and doesn't
  clash with a project's own `web-build/Dockerfile`. Versions before 2026-12
  installed it as `web-build/Dockerfile`; a `pre_install_actions` entry in
  `install.yaml` (inline, since the add-on's files aren't there yet; bash 3.2;
  it runs from the project root, unlike `removal_actions`, so it `cd`s into
  `.ddev/`)
  removes that file when it has the marker and moves it to
  `web-build/module-developer-Dockerfile.old` when it doesn't. Every version
  of it has the "PHP code quality tools" header, which is how it is
  recognised.
- **Removal.** `ddev delete` removes the volume (it removes every volume with
  the project's compose label, orphans included). `ddev add-on remove` runs
  `module-developer/scripts/remove-volume.sh` from a `removal_actions` entry
  (on the host, cwd `.ddev/`, add-on files still present; keep it bash
  3.2-compatible). `docker volume rm` fails while any container references the
  volume, and `ddev restart` without the add-on doesn't remove it, it just
  orphans it. So when `docker ps -a --filter volume=…` shows users, the script
  asks on `/dev/tty`: stop the project and remove, retry, or leave (default).
  It must use `/dev/tty`, because DDEV captures an action's stdout and prints
  it only when the action ends. Without a terminal it leaves the volume and
  prints `docker volume rm …`. It never fails the removal.
  The build databases are on the db server, not in the volume, so an
  earlier `removal_actions` entry runs `module-developer/scripts/
  drop-build-databases.sh` (host, bash 3.2) first, before anything may stop
  the project: with the web and db containers running, `ddev exec` sources
  init.sh, ci-versions.sh and variants.sh and calls
  `ddev_module_developer_variant_db_drop_all` (engine-aware, revokes the
  grants; verified that `ddev exec` works inside `ddev add-on remove`).
  Stopped (`ddev stop` removes the containers, so nothing reaches the
  server), or when that fails, it prints how to drop them later. A project
  without a db container is skipped. Test: `tests/test.bats`.
- **Action text is a Go template.** DDEV renders `removal_actions` /
  `post_install_actions` as templates, so `{{…}}` (e.g. a docker `--format`)
  turns into `<no value>`. Put such commands in a script file.


## Variant builds (`variants build | clean | shell | copy`)

The logic lives in `module-developer/lib/variants.sh`, sourced after
`ci-versions.sh` and `ddev_module_developer_ci_versions_load`. A build is
CI's `$CI_PROJECT_DIR` for one module and variant, at
`<volume>/<module>/<variant>/` (and, for phpunit, a database
`variant_<module>__<variant>` on the db server; see "Build databases"), with its metadata in
`<build>/.module-developer/` (`stamp.json`, `build.log`, `composer-home/`) and
`<volume>/<module>/.<variant>.lock` held (`flock`) while building. `<module>`
is the `PROJECT_NAME` CI derives (`ddev_module_developer_variants_project`
mirrors `.create-environment-variables`: `PROJECT_NAME`/`PROJECT_TYPE`
variables, `recipe.yml`, the `*.info.yml` rules, the directory name; the
project folder is `<_WEB_ROOT>/<type>s/custom/<name>` or
`recipes/<name>`). The module root is its git top level when that is below
`${DDEV_APPROOT}`, else the outermost directory with a `*.info.yml` or
`recipe.yml` (`ddev_module_developer_variants_module_root`).

**Explicit builds are the intended exception to "No per-start
installation"**, like `core-js-install`: only `ddev variants build`,
`checks --fresh-current` (explicitly requested, `current` only) and
`checks`' variant builds (an answer at its prompt, or
`--stale-builds=rebuild` for stale builds) install anything. Nothing else
may call `ddev_module_developer_variant_build`.

`ddev_module_developer_variant_build` follows `.composer-base` in `main.yml`
(read at `default-ref` commit `293f46e0`, 1.17.7), in order:

1. Preflight: a variant whose row says `upstream versions unavailable`, a
   blank `CORE_*`/`DRUPAL_CORE`/`PHP_VERSION`, or `PHP X not in image` isn't
   built; nor is one whose scripts can't be fetched. It exits 1 and records
   `failed`, unless a `built` stamp exists, which is left alone. A fresh build
   is skipped without `--force`; a stale one is rebuilt.
2. The module's top-level entries (`ls -A`, gitignored ones left out when the
   module root is its own repository's top level) become relative symlinks at
   the build root. `_MDV_ROOT_COPIES` (`composer.lock`, `.editorconfig`,
   `.gitattributes`, `recipes`, `drush`) are copied, because Composer writes
   to them there (the scaffold's `[project-root]` files, installer-paths), and
   `_MDV_ROOT_SKIP` (`.git`, `.idea`, `build.env`, `get-file-via-curl.sh`,
   `vendor`) is left out. `composer.json` is copied, or `{}`. A top-level
   `<_WEB_ROOT>` directory fails, with CI's message.
3. With `_LENIENT_ALLOW_LIST` (or the deprecated `LENIENT_ALLOW_LIST`), CI's
   `composer global config`/`global require mglaman/composer-drupal-lenient`.
4. `expand_composer_json.php` with `PROJECT_NAME`, `DRUPAL_CORE`,
   `IGNORE_PROJECT_DRUPAL_CORE_VERSION`, `MINIMUM_STABILITY_OVERRIDE`,
   `_LENIENT_ALLOW_LIST`, `_COMPOSER_PATCHES_FILE` (or `COMPOSER_PATCHES_FILE`)
   and `_WEB_ROOT`; `SCRIPT_VERBOSE: "1"` adds `--verbose`.
5. `composer install --prefer-dist $COMPOSER_EXTRA` (`--prefer-dist` beats the
   expanded `preferred-install: {drupal/core: source}`; verified), then CI's
   require-drush step (`show -- drush/drush`, else
   `require --dev --update-with-all-dependencies --prefer-dist drush/drush`,
   reverting and reinstalling on failure; a warning only).
6. Unless core was installed from source: `git init`, `remote add origin
   <source.url>`, `git fetch --depth 1 origin <source.reference>` from
   `composer.lock` (for a non-dev version, `refs/tags/<version>` on failure),
   `checkout FETCH_HEAD`, `rsync -a --ignore-existing --exclude=/.git` into
   `<_WEB_ROOT>/core`.
7. `INSTALLED_DRUPAL_VERSION` as CI computes it.
8. `symlink_project.php` run from the **live module directory** (it links
   from its working directory and loads `<script dir>/vendor/autoload.php`,
   so the script is copied into the build root) with `DRUPAL_PROJECT_FOLDER`
   and `PROJECT_FILES`; `--copy` when `_COMPOSER_SYMLINK: "0"`. Its absolute
   links are then made relative. Then `touch <_WEB_ROOT>/core/.env`.
9. The stamp.

Every command runs as `php${V} $(command -v composer)` (or `php${V}
<script>`) from the variant's row. Composer's environment
(`_mdv_composer_env`) is every `COMPOSER_*` CI variable as the job sees it
(`COMPOSER_NO_INTERACTION`, `COMPOSER_NO_BLOCKING`, …; not `COMPOSER_EXTRA`
or `COMPOSER_PLUGIN_CONSTRAINT`), `COMPOSER_HOME=<build>/.module-developer/composer-home`
(the container's `/usr/local/composer` isn't writable by the web user, and a
global plugin there would affect the site), and `COMPOSER_AUTH` from the
container's `auth.json` when unset, so no secret is written to the volume.
`COMPOSER_CACHE_DIR` is inherited: DDEV's per-project
`/mnt/ddev-project-cache/composer`, shared with the site's Composer, not in
the volume. Output goes to the terminal and `build.log`; temp files
(`.module-developer/tmp`, the copied scripts, a `mktemp` scripts directory)
are removed on every path, including INT/TERM, which records `failed`
(`interrupted`).

**The stamp** (`stamp.json`): `status` (`building`, `built`, `failed`),
`variant`, `module`, `inputs` (`source`, sha256 of `composer.json`,
`composer.lock` and the patches file, `core`, `php`, `stability`, `lenient`,
`composer_extra`, `ignore_core` (`IGNORE_PROJECT_DRUPAL_CORE_VERSION`),
`composer_symlink` (`_COMPOSER_SYMLINK`), `composer_vars` (sha256 of
`_mdv_composer_vars`), `web_root`, `project_folder`, `templates`, sha256 of
both upstream scripts), `input_hash`, `started_at`, and for `built`
`installed_core`, `core_ref`, `drush`, `php_binary`, `built_at`; for `failed`
`failed_step` and `error`. `ddev_module_developer_variant_status` compares
the stamp's inputs with the current ones (all but `templates`, which is
recorded only: every value the build takes from the templates is an input of
its own, and a pinned sha and `default-ref` naming the same commit must not
read as stale): `fresh`, `stale` with `_mdv_stale_reasons`, `failed`, or `building` (a `building` stamp whose lock
isn't held reads as `failed`, `interrupted`). The script hashes are compared
only when the scripts are known (cache or download). A `built` build of a
`-dev` core (`inputs.core` or `installed_core` matching `-dev`, `dev-` or
`@dev`) whose `built_at` is more than `MODULE_DEVELOPER_DEV_BUILD_MAX_AGE`
days ago (default 7; `0` off; not a whole number: 7) is also `stale`, with
`-dev build is N days old (limit M, MODULE_DEVELOPER_DEV_BUILD_MAX_AGE)`
after any input reasons (`_mdv_dev_age_reason`). Being in the status,
it applies to `variants list`, `variants run`, `variants build` (which
rebuilds it without `--force`) and `checks` alike. A release build never
ages.

**Other subcommands.** Every `clean` form also drops the build databases it
covers (see "Build databases"). `clean <variant>` removes one build (refused while it
builds); `clean --all` removes every variant's build of the current module
only (builds are per module, so other modules' builds are never touched);
`clean --everywhere` removes every `<module>/<variant>` in the volume and
keeps `cache/`; `--everywhere --everything` empties the volume
(`--everything` without `--everywhere` exits 2). All of them refuse while a
build they would remove is running. `shell` `cd`s into the build with `php` → `php${V}` (a link in
`.module-developer/bin`), `vendor/bin` on `PATH` and the build's
`COMPOSER_HOME`; interactive with a terminal, else it runs stdin. `copy
<variant> <path>` copies a path inside the build to
`.ddev/module-developer/variant-copies/<module>/<variant>/<path>` (the folder
gets a `.gitignore` of `*`), then rewrites every symlink that points into the
build or the project to a relative one for the copy's location, because
Mutagen (posix-raw) syncs links as they are and absolute container paths
don't resolve on the host. `list` adds `INSTALLED`, `SIZE` (`du -sh`) and
`AGE` columns, and puts the build's reason first in `NOTE`; when the upstream
files are offline it uses the cached scripts rather than trying again.

**Tests.** `tests/variants-build.bats` (tier 2) serves the fixture scripts in
`tests/testdata/upstream/scripts/` (verbatim from `293f46e0`) and shims
`composer`, `git`, `php8.3` and `php8.5`; its `release` test builds `current`
for real.

## Running against a variant build (`variants run`)

`parallel-lint`, `phpcs`, `phpstan` and `phpunit` (and `composer-lint`, which
runs parallel-lint) read `MODULE_DEVELOPER_DRUPAL_ROOT`
(unset, empty or `${DDEV_APPROOT}` = the site, unchanged) and
`MODULE_DEVELOPER_PHP` (`8.3` → `php8.3`, or a command/path; for the site it
prefixes the tool, otherwise the shebang runs it). `ddev variants run <variant>
<tool> [args]` finds the module from the first existing non-flag argument
(else `.`), refuses a never-built variant, and execs `bash <commands>/<tool>`
with the root set to the build and `MODULE_DEVELOPER_PHP` cleared. The tool's
exit code passes straight through. Nothing here builds.

- **init.sh.** Each of the four calls `ddev_module_developer_drupal_root ||
  exit 1` after its own argument defaulting. For a root other than the site,
  that sources `ci-versions.sh` and `variants.sh` and calls
  `ddev_module_developer_variant_use <dir>`. Everything about the build comes
  from its stamp (`variant`, `inputs.source`, `inputs.project_folder`,
  `inputs.web_root`, `inputs.php`). The module's `.gitlab-ci.yml` is loaded
  only for `ddev_module_developer_variant_status <root> <variant> <dir>`,
  with timeouts of 2s and 10s, and the script hashes come from the cache
  only. No stamp, a failed stamp, or `building` with the lock held: exit 1
  with the reason. For a failed one, `_mdv_failed_hint` names `build.log`
  only when the build started (a preflight refusal, `failed_step:
  preflight`, writes only the stamp) and points at the TROUBLESHOOTING.md
  entry for a missing `php${V}` or drupal-cms's `composer.json`; `ddev
  variants run drupal-cms` uses it too. Stale: a warning on stderr, then it runs. A missing
  `php${V}`: exit 1. It sets `DDEV_MODULE_DEVELOPER_BUILD`, `_BUILD_VARIANT`,
  `_BUILD_SOURCE` (live module root), `_BUILD_PROJECT` (CI's
  `$DRUPAL_PROJECT_FOLDER`), `_BUILD_WEB` and `DDEV_MODULE_DEVELOPER_PHP_CMD`
  (a full path).
- **Paths.** `ddev_module_developer_build_paths "$@"` (after host-path
  normalization) turns an existing path inside the live module (compared
  physically) into the same path under `_BUILD_PROJECT`, when that exists.
  Any other existing path becomes absolute, because the command `cd`s. Flags
  and non-existent arguments are left alone. When
  `ddev_module_developer_needs_default_path` says so (no existing path, the
  flags don't choose the tests; see "Default to the current directory"),
  phpstan's `analyse` and phpunit get `ddev_module_developer_build_default_path`: the current directory's
  place in the build when it's inside the module, else `_BUILD_PROJECT`. CI
  always passes a path.
- **phpstan** (`.phpstan-base`): `cd _BUILD_PROJECT`, then `php${V}
  <build>/vendor/bin/phpstan analyse --autoload-file=<build>/vendor/autoload.php
  [--configuration=<bundled phpstan.neon>] <args>`. `--configuration` is added
  only when the folder has no `phpstan.neon` / `.neon.dist` / `.dist.neon`
  (PHPStan finds those itself, as in CI). The project-root config shortcut,
  the global mglaman injection and the extension neutralising are skipped.
  Other subcommands run as given. For `next-major`, `analyse` isn't
  `exec`ed: an EXIT trap (INT and TERM exit through it) calls
  `ddev_module_developer_variant_amend_restore`, then
  `ddev_module_developer_variant_amend_next_major` makes CI's
  `.amend-core-requirements-next-major` rewrite (see below), and the exit code
  is phpstan's.
- **Next major's rewrite** (`variants.sh`, for phpstan and phpunit). The
  `find -L . -name '*.info.yml'` list under `_BUILD_PROJECT` is collected
  first. Each file CI's exact `sed` expression (`DRUPAL_NEXT_MAJOR` from
  `ddev_module_developer_ci_versions_var next-major`, exit 1 when blank)
  would change is replaced. Every linked directory on its path becomes a
  real directory of relative links to that directory's entries, and the
  file's link (or a copied file, after a backup to
  `.module-developer/next-major-backup/`) becomes the patched copy. It
  refuses a file whose directory doesn't resolve inside the build. Each
  change goes to `.module-developer/next-major-amend` (journal: `link
  <path> <target>` / `file <path> <backup>`) before it is made. Restore
  replays it in reverse (`rm -rf` the path, which never follows links, and
  relink, or move the backup back), then removes it. A journal left by a
  killed run is replayed before the next rewrite. `flock` on
  `.module-developer/next-major-amend.lock` serialises runs on one build.
  The per-file part is `_mdv_amend_file <base> <rel> <major>` (0 changed, 2
  unchanged, 1 refused).
- **Next major's dependency rewrite** (phpunit only, as in CI:
  `.amend-dependents-core-compatibility-next-major`). When
  `_LENIENT_ALLOW_LIST` (or `LENIENT_ALLOW_LIST`) is set and
  `_PHPUNIT_LENIENT_COMPATIBILITY` is `"1"` (upstream default; both read
  with `ddev_module_developer_variant_phpunit_var`, so a `phpunit (next
  major)` / `phpunit` job variable counts),
  `ddev_module_developer_variant_amend_dependents` runs CI's `find .
  -regextype egrep -iregex ".*/($PATTERN)[a-z_]*\.info\.yml" | grep -v
  '/tests/'` from `_BUILD_WEB` (no `-L`, as CI), PATTERN being the list
  without spaces and with `|` for commas, and passes each file to
  `_mdv_amend_file`, into the same journal (after the first rewrite took
  the lock). Those files are mostly the build's own (Composer installed
  them), so they take the backup path; restore moves the backups back.
  Nothing outside the build is touched.
- **phpunit** (`.phpunit-base-script`): `cd <build>`
  (CI's `$CI_PROJECT_DIR`, not the module folder, so a root `phpunit.xml` is
  found). With `_PHPUNIT_CONCURRENT` 1, `_md_runtests_target` (Decisions:
  run-tests.sh in builds only; one path maps to it, PHPUnit options don't)
  picks **run-tests.sh** (`RT=1`) when the build has
  `<web>/core/scripts/run-tests.sh` (fake builds don't, so they take the
  binary silently), the arguments are exactly one existing path, and
  `_md_split_tests 1 <path>` leaves no FunctionalJavascript class out
  (`NOT_RUN`); each other case prints why on stderr. The module folder
  (`realpath -s` of `_BUILD_PROJECT`) gets main.yml's `DIRECTORY_ARGUMENT`
  (`--directory`, absolute: run-tests.sh `chdir`s into the web root; core
  `^(11\.([4-9]|[1-3][0-9])|12)` or `--all`) as `RT_DIR` and `WHAT_TO_RUN`
  (`MD_PU_TESTGROUPS` unless `--all`) as `RT_WHAT`; another directory
  `--directory`, a file `--file`, without the groups (noted). Then
  `_md_deprecations` (exports the variables; run-tests.sh adds the flags),
  and `php${V} <web>/core/scripts/run-tests.sh [--php php${V}] (core
  `^(8|9|10|11\.[0-3]\.)`) --concurrency N --repeat 1 --sqlite
  sites/default/files/.sqlite --dburl $SIMPLETEST_DB --url
  $SIMPLETEST_BASE_URL --xml <web>/sites/default/files/simpletest [--color
  on a terminal] --keep-results --verbose --non-html RT_DIR
  $MD_PU_RUNTESTS RT_WHAT` (CI's order; `MD_PU_RUNTESTS` and
  `MD_PU_COPY_NOTE` from `ddev_module_developer_ci_phpunit_selection`),
  through `_md_run_watched`, with `<build>/.module-developer/bin` (a
  `php` link to `php${V}`) first on `PATH`: from 11.4 run-tests.sh starts
  each class through PHPUnit's `#!/usr/bin/env php`, which would otherwise
  be the container's default (found by the release test). N is `_CONCURRENCY_THREADS`
  (`ci_tool_var`) capped by `MODULE_DEVELOPER_RUNTESTS_CONCURRENCY`
  (default 4; Decisions: min(CI's, 4)); `PHP_CLI_SERVER_WORKERS` defaults
  to max(4, N). The `.sqlite` and `*.xml` results are removed first.
  Verified on Smart Date (11.4.14 and 11.3.23 builds, every type, 20/20
  classes). Otherwise `php${V} <build>/vendor/bin/phpunit`, with CI's test selection
  (see "CI's test selection" under "phpunit specifics"). With
  `_PHPUNIT_CONCURRENT: 0`, a module
  `phpunit.xml(.dist)` is linked at the build root, and PHPUnit `realpath()`s
  its config, which would resolve its relative paths against the live module.
  So a `cp -L` copy, `<build>/.module-developer-phpunit-XXXXXX.xml`, is passed
  with `--configuration` and removed by an EXIT trap (INT and TERM exit
  through it). Otherwise core's config, the deprecation flags and only Unit
  and Kernel tests (see "Core's config and deprecations" under "phpunit
  specifics"), with `--bootstrap=<build>/<web>/core/tests/bootstrap.php` and
  the usual display flags; without core's `phpunit.xml.dist`, just those. `SIMPLETEST_DB` is
  `sqlite://localhost//<build>/<web>/sites/default/files/db.sqlite` (two
  slashes = absolute; a relative SQLite path would resolve from the working
  directory) only when `_TARGET_DB_TYPE` is `sqlite`; otherwise the
  build's own database on the db server (see "Build databases" below).
  `SIMPLETEST_BASE_URL` is the build's server (below),
  `BROWSERTEST_OUTPUT_DIRECTORY` is the build's (CI's value, emptied at the
  start of the run) and `BROWSERTEST_OUTPUT_BASE_URL` (the Selenium add-on
  sets it to the site) is unset. The site's are never used. For `next-major`,
  `ddev_module_developer_variant_amend_next_major` and then
  `ddev_module_developer_variant_amend_dependents` run first (CI's
  `phpunit (next major)` has both anchors). One EXIT trap
  (`_md_build_cleanup`: the server, the temp config, and the rewrite's
  restore) covers every path; INT and TERM exit through it, so nothing in
  the build branch `exec`s (`_md_build_run` starts the server, runs phpunit
  and exits with its code). `phpunit` runs with `set -eu`, so the library
  calls are wrapped in `set +eu`.
- **The build's web server** (phpunit's build branch; CI's
  `.setup-webserver` serves `$CI_PROJECT_DIR` with Apache, and
  `SIMPLETEST_BASE_URL: http://localhost/$_WEB_ROOT`, so the base path is
  `/<web root>/`; Decisions: the subdirectory, as CI). `_md_server_start`,
  from `_md_build_run`, runs `[setpriv --pdeathsig TERM] <PHP_CMD> -S
  0.0.0.0:<port> -t <build> <lib>/php-server-router.php` in the background
  with `MODULE_DEVELOPER_SERVER_WEB_ROOT=<web root>` and
  `PHP_CLI_SERVER_WORKERS` (default 4). The router redirects `/<web root>`
  to `/<web root>/` (301, as Apache's DirectorySlash does: Drupal computes
  a base path of "" for `/web`), answers anything else outside it with a 404
  *page*, leaves existing files to the server, and otherwise does what
  core's `.ht.router.php` does with the prefix (`SCRIPT_NAME
  /web/index.php`). Both matter for FunctionalJavascript: core's
  `initFrontPage()` loads the base URL (no slash) and then sets its cookie,
  and for an empty 404 Chrome shows its own error page, of another origin,
  so every test failed with `invalid cookie domain` (verified on Smart
  Date). The built-in server logs only `Accepted`/`Closing` for requests
  its router handles, not their paths. The port is `20000 + RANDOM % 10000`, up to 10 tries:
  the bind is atomic and a taken port makes PHP exit at once, so it waits
  until `curl http://127.0.0.1:<port>/` answers or the process is gone.
  Then `SIMPLETEST_BASE_URL=http://web:<port>/<web root>`: `web` is the web
  container's name on the project network, which the Selenium container
  resolves too (verified: both reach it; no firewall). Verified on Smart
  Date: identical results with 1, 2, 4 and 8 workers. The workers die with
  the server's main process, even on SIGKILL, so only that one is killed
  (`_md_server_kill`, TERM then `wait`). When the script itself is
  SIGKILLed, no trap runs; `--pdeathsig` then makes the kernel send the
  server TERM. A non-interactive shell's background job ignores SIGINT, so
  Ctrl-C reaches the server only through the trap. Output goes to
  `.module-developer/php-server-XXXXXX.log`, moved to `php-server.log`
  when it stops (CI keeps Apache's logs).
- **The browser.** With `ddev_module_developer_webdriver`,
  `ddev_module_developer_variant_webdriver_args <ci yml> <core> <url>`
  (variants.sh) gives `MINK_DRIVER_ARGS_WEBDRIVER`: the variant's phpunit
  job's (`ddev_module_developer_variant_phpunit_var`), else main.yml's
  `MINK_DRIVER_ARGS_WEBDRIVER_DEFAULT`, or `_LEGACY` for core matching
  `^(8|9|10|11\.0)` (`.phpunit-webdriver-variables`, read at 293f46e0;
  both copied into `_MDV_MINK_*`), with its third element set to the local
  WebDriver's URL (Decisions: CI's options, the add-on's URL). A value
  that isn't a JSON array is used as is.
- **Build databases** (`variants.sh`, Decisions: option B). CI's
  `.simpletest-db` gives each phpunit job a fresh database container.
  `ddev_module_developer_variant_db <ci yml>` (from phpunit's build branch)
  sets `MDV_DB_URL` and `MDV_DB_LABEL`: with `_TARGET_DB_TYPE` `sqlite` (as
  the variant's phpunit job sees it: `phpunit (<v>)`'s variables, then
  `phpunit:`'s, then the globals, via
  `ddev_module_developer_variant_phpunit_var`), SQLite in the build;
  otherwise `ddev_module_developer_variant_db_name <module> <variant>`
  (`variant_<module>__<variant>`: lowercase, `[^a-z0-9_]` and `-` as `_`;
  over 63 characters, the module part is cut and an 8-hex sha256 of the
  module name added, so it always ends `__<variant>`) on the db server, of
  whatever engine `DDEV_DATABASE` says (`_mdv_db_server`; the
  engine-mismatch choice was the maintainer's: use the project's server,
  warn in the env lines). MySQL/MariaDB: `CREATE DATABASE IF NOT EXISTS` and
  `GRANT ALL PRIVILEGES ON <name with _ escaped as \_>.* TO 'db'@'%'` as
  root (`mysql --no-defaults`, so the container's `~/.my.cnf`, which logs
  in as db, isn't read; DDEV's root password `root`; DDEV's `db` user can
  only use `db.*`), and Drupal connects as `db`. PostgreSQL: `db` is a
  superuser there and creates it (`psql`). The module comes from the
  stamp (`DDEV_MODULE_DEVELOPER_BUILD_MODULE`, set by `variant_use`). It
  persists between runs. No `DDEV_DATABASE`, or a failure to create it:
  SQLite in the build, with a warning (never a failure).
  `ddev_module_developer_variant_db_drop <name>…` drops those that exist
  and revokes their grants (a grant outlives its database; REVOKE errors
  when there is none, so each runs alone and errors are ignored), quiet
  without a db server and a warning when it can't be reached;
  `…_db_drop_all` drops every `^variant_.+__(<variant names>)$`.
  `variants clean <v>` (also with no build left), `clean --all` and
  `clean --everywhere` (both forms) call them after removing the builds.
- **composer-lint** (`composer-lint:`, `needs: [composer]`): `variants run`
  takes it for `current` only, as phpcs; see "`composer-lint` specifics".
- **phpcs** (`phpcs:`, which `needs: [composer]`; `variants run` takes it
  for `current` only, exit 2 otherwise, as CI has no variant phpcs jobs):
  `cd <build>` (`$CI_PROJECT_DIR`), `php${V} <build>/vendor/bin/phpcs -s
  [--standard=<asset>] --basepath=<_BUILD_PROJECT> [--report-width=120]
  $_PHPCS_EXTRA <args>`, the args translated, `_BUILD_PROJECT` by default.
  phpcs finds a module config linked at the build root itself, as CI's
  does; only without one is `ddev_module_developer_ci_asset
  phpcs.xml.dist` (else the bundled copy, with a note) passed. The site
  root's config never applies. `--basepath` (CI's) and `--report-width`
  are left out when the arguments or `_PHPCS_EXTRA` set them. phpcbf has
  no build branch: it rewrites the live files with the site's tools.
- **parallel-lint** (`composer-lint`) runs `php${V}
  <build>/vendor/bin/parallel-lint` (it lints with `PHP_BINARY`) with the
  site's arguments, on the **live** files, untranslated. parallel-lint doesn't
  follow symlinked directories at `.` (verified: it silently skipped a
  symlinked `src/`), and the build's module folder is made of them. CI runs
  it in `$CI_PROJECT_DIR` for the same reason.
- **Tests.** `tests/binary-precedence.bats`, `tests/host-path-args.bats`
  and the variant phpstan and phpunit tests in `tests/checks-variants.bats`
  (its `SHIM_SHOW_INFO` / `SHIM_KILL_PARENT` hooks check next major's
  rewrites; the build databases are real ones, on the test project's db
  server, checked with SQL as root)
  use `fake_build` from `tests/helpers.bash`: a hand-made build in the
  volume, with `vendor/bin` shims, links back to the module, and a stamp from
  the add-on's own `_mdv_inputs` (fresh, with the file:// upstream fixtures).
  The prompt tests there (Step 10) answer on a pseudo-terminal through
  `.md-shims/tty-run.sh`, which runs the command under util-linux `script`
  in the container. Two of `script`'s habits shape it. It sends EOF as soon
  as its input ends, which can come before the prompt reads, so the input
  stays open until the command removes a marker file. And when the command
  ends with the input still open, `script -e` returns 0, so the exit code
  goes through a file. Answers typed early are echoed before the prompt
  prints, so the line after a prompt can share its line.

## The Drupal CMS job (`drupal-cms`)

`include.drupalci.main.yml`'s `Drupal CMS:` job (`stage: build`) is opted
into with `OPT_IN_TEST_DRUPAL_CMS`. From 1.17.7 (`293f46e0`) its script
fetches the templates' `scripts/get-dcms-tag.php` (scripts/assets ref) to
choose `DCMS_SOURCE`, then curls and `source`s
`project/drupal_cms/-/raw/$DCMS_SOURCE/ci/site-templates-ci-test.sh`.
Before 1.17.7 (`36d594cc`, 1.17.6), main.yml had a `remote:` include of
drupal_cms's `site-templates.ci.yml` at a pinned tag (2.2.10) and the job
ran its `.cms-site-template-base`. Both have the same steps in the same
order. `drupal-cms` is in `DDEV_MODULE_DEVELOPER_BUILDS`
(the composer variants plus `drupal-cms`), so `ddev_module_developer_is_variant`,
`build`, `list`, `clean`, `shell` and `copy` take it; `run` takes only
`run drupal-cms [path]`, and `variant_use` (the tools' build branch)
refuses its build.

- **Versions** (`ci-versions.sh`). `_md_template_job_vars drupal-cms` gives
  the job's `SITE_TEMPLATE: $_DCMS_SITE_TEMPLATE_NAME` and
  `SITE_TEMPLATE_VERSION: $_DCMS_SITE_TEMPLATE_VERSION`; the project's
  `Drupal CMS:` job variables are loaded into `_MD_PROJECT_VARS`. `PHP_VERSION`
  is main.yml's global. `ddev_module_developer_ci_versions_dcms_row` prints
  `drupal-cms  Drupal CMS  opted  template  version  php  reason`.
- **The steps are mirrored, not run.** The add-on writes down
  `ci/site-templates-ci-test.sh` 2.3.0 (`_MD_DCMS_MIRRORED_REF`, `_SHA`)
  and `site-templates.ci.yml` 2.2.10 (`_MD_DCMS_MIRRORED_INCLUDE_REF`,
  `_SHA`). `ddev_module_developer_ci_versions_dcms [<cache-only>]`:
  `_md_dcms_templates` downloads main.yml (cache
  `<upstream cache>/drupal-cms/`, with `kind`: `include`, `script` or
  `none`; a cache without `kind` is an older add-on's and is refetched)
  and finds, with `yq`, the include (then downloads that file, as before)
  or the job script's `…/ci/site-templates-ci-test.sh` URL and
  `get-dcms-tag.php` (`DDEV_MODULE_DEVELOPER_DCMS_KIND`). For `script`,
  `_md_dcms_resolve` runs the templates' `get-dcms-tag.php` verbatim on the
  container's `php` (with `CMS_STABLE` and `_DRUPAL_CMS_TAG` from
  `ci_versions_var drupal-cms`; `SCRIPT_VERBOSE` unset), with its
  `CMS_RELEASES_ENDPOINT` line rewritten to a copy of the release history
  fetched by `_md_fetch_cached` (`<data>/cache/upstream/drupal-cms-releases/`,
  same TTL and offline fallback, curl timeouts; checked to have
  `<releases>` and `<supported_branches>`), so the script never goes to
  the network. The endpoint is read from the script (not written down);
  `MODULE_DEVELOPER_CMS_RELEASES_URL` (test-only, may be `file://`)
  replaces it. A `~` value it can't look up (no script, no history) stays
  as it is with `_RESOLVE_NOTE` and status `unavailable`; then the script
  at that ref is fetched with `_md_fetch_cached` into the `project/drupal_cms@<ref>`
  cache directory (base URL rewritten by `MODULE_DEVELOPER_TEMPLATES_BASE_URL`).
  Statuses: `downloaded`, `cached`, `offline-cache`, `unavailable`,
  `missing` (curl 22 with 404, or 37 for `file://`, and nothing cached:
  drupal_cms tags before 2.3.0 have no script) and `absent` (neither kind).
  `_FILE`, `_URL`, `_REF` (the resolved `DCMS_SOURCE`, or the include's
  tag), `_SHA`, `_FROM` (`CMS_STABLE ~2.0` / `_DRUPAL_CMS_TAG x`).
  `…_dcms_label` prints `drupal_cms <ref>` (not for an unresolved `~`),
  used in `list`'s note; `checks`' labels take the ref from the build's
  stamp instead (see "CI variants" under `checks`). A different sha gives a note
  (`…_dcms_note`) in `list`, `build` and `checks`, never staleness
  (Decisions); so does an unresolved release. Re-read the job, and the
  script at the tag `CMS_STABLE` resolves to, when upstream changes them.
- **Build** (`_mdv_dcms_build_steps`; the composer part only, Decisions):
  `bin/php` → `php${V}` first on `PATH`; the module's entries
  (`_mdv_dcms_package_files`) linked into the package directory;
  `create-project drupal/recommended-project drupal --no-install`;
  `repository add <name> path <package dir>`; `require --no-install
  <name>:@dev <template>:<version> drush/drush`; `remove --no-update
  drupal/core-recipe-unpack`; `install`. Then the installed template and
  core, and a copy of `web/sites/default` in `.module-developer/sites-default`.
  The preflight (`_mdv_dcms_package_problem`: no `composer.json`, no
  `name`, no `type`; plus PHP) records `failed_step: preflight`. Status
  `missing` refuses the build too, but as the job failing (CI ignores
  curl's 404, then `chmod +x` fails): `failed_step: curl
  ci/site-templates-ci-test.sh`, with `drupal_cms_ref` and
  `drupal_cms_file`, so `checks` counts it by `_dcms_allow`;
  `ddev_module_developer_dcms_failed_changes` makes it stale when
  `DCMS_SOURCE` (cache only) resolves differently. The stamp adds
  `installed_template`, `extension`, `package_type`, `drupal_cms_ref`,
  `drupal_cms_file`, `drupal_cms_from`, `site_templates_sha` (the checked
  file's sha, either kind); a failed stamp has `drupal_cms_ref` and
  `drupal_cms_file` too. Inputs (`_mdv_dcms_inputs`): `composer.json`'s
  sha, the package files' sha, template, version, PHP, the `COMPOSER_*`
  variables' sha; not the drupal_cms ref (Decisions: recorded, not
  compared; the steps don't use it, and the build ages anyway). It always ages by `MODULE_DEVELOPER_DEV_BUILD_MAX_AGE`
  (CI installs the latest releases). `site:install` leaves
  `web/sites/default` at 0555, so builds are removed with `_mdv_rm_build`
  (`chmod -R u+w`, then `rm -rf`).
- **Run** (`ddev_module_developer_dcms_run`, exits): refuses not-built,
  building and failed builds and warns on stale; takes
  `.module-developer/run.lock`; resets `web/sites/default` from the copy;
  `composer exec drush --` `site:install --db-url=sqlite://localhost/db.sqlite
  --yes ../recipes/<template basename>`, then `pm:enable` /
  `theme:install` / `recipe ../recipes/<name>` by `package_type` (others:
  `Unsupported package type`). `_mdv_dcms_serve` starts `drush serve
  127.0.0.1:<port>` (random 20000–29999, a taken port retried) with
  `setsid` in its own process group, waits for it to answer (CI sleeps 2s),
  and starts a watchdog that kills the group when the run's shell is gone
  (a SIGKILLed run). `PAGES` (`ddev_module_developer_ci_versions_var
  drupal-cms PAGES`, split on whitespace) are curled: `Visited <p> (HTTP
  <code>)`, or `Failed to visit …` and exit 1. `_mdv_dcms_run_cleanup`
  (EXIT; INT → 130, TERM → 143) kills the watchdog and the group (TERM,
  then KILL) and releases the lock.
- **Tests.** `tests/drupal-cms.bats` (its own project) shims `php8.3`,
  `php8.5`, `composer` (including `exec drush`, whose `serve` runs `php -S`
  with a router that logs pages) and publishes `tests/testdata/upstream/main.yml`
  (1.17.7) and `drupal_cms/ci/site-templates-ci-test.sh` (verbatim, 2.3.0;
  its sha is checked); `get-dcms-tag.php` comes with the other scripts and
  `cms-release-history.xml` (trimmed) through `FAKE_RELEASES_URL`
  (helpers.bash). `_dcms_upstream_1176` publishes `main-1.17.6.yml` and
  `drupal_cms/site-templates.ci.yml` (verbatim, 2.2.10) instead. The
  `release` test builds and runs it for real; while drupal_cms's script
  runs an unversioned `create-project drupal/recommended-project` (12.x,
  whose core no site template accepts), it accepts only that failure at
  `composer require`, as CI's job fails (Decisions: reproduce it).

## stylelint specifics

**A known, kept difference from CI.** CI's stylelint job runs
`stylelint … ./**/*.css` unquoted in a shell without `globstar`, so `**` is
`*` and only CSS exactly one directory below the module is checked (when
nothing matches, stylelint gets the pattern and searches everything).
`stylelint` and `checks` (`"${TARGET}/**/*.css"`) quote the pattern, so
stylelint's own glob library searches every directory. This was chosen
deliberately (the files ship with the module), so it is documented
(docs/ci-differences.md, "Stylelint and CI") rather than changed. The bundled fallback config
(no `web/core/node_modules`) also runs newer rules than core's pinned
versions; the docs say so, and point at `core-js-install`.


## `core-js-install` specifics

`ddev core-js-install` is a thin wrapper around `cd web/core && corepack yarn
install` (plain `yarn install` without Corepack). Core's `package.json` has a
`packageManager` field, and the image's Yarn 1 refuses to run there unless
Corepack is enabled; CI runs `corepack enable` first. `corepack yarn` runs
the same Yarn without enabling Corepack image-wide (which would replace
`yarn` for other projects in the container), with
`COREPACK_ENABLE_DOWNLOAD_PROMPT=0` so it doesn't ask before downloading it.
It exists so that `stylelint`'s "web/core/node_modules is not installed" note
(and the equivalent install step) can point at a single `ddev` command instead
of a raw shell one-liner. It is deliberately **not** run automatically by any
other command — per the no-per-start-installation invariant below, commands
must not perform installation as a side effect of a check. It requires
network access and can take tens of seconds on a cold cache, which is not
something a lint/check command should impose silently.


## Bundled default configs

| File | Tool | Notes |
| ---- | ---- | ----- |
| `module-developer/config/phpcs.xml` | phpcs / phpcbf | Enforces `Drupal` standard; `DrupalPractice` is commented out |
| `module-developer/config/phpstan.neon` | phpstan | Level 0, Drupal file extensions; CI's `assets/phpstan.neon` without its baseline placeholder (the command includes the module's baseline) |
| `module-developer/config/phpmd-ruleset.xml` | phpmd | Drupal-appropriate ruleset |
| `module-developer/config/.stylelintrc.json` | stylelint | Matches GitLab Templates |
| `module-developer/config/.eslintrc.json` | eslint | Matches GitLab Templates |

Default configs should match the [Drupal GitLab Templates](https://git.drupalcode.org/project/gitlab_templates)
defaults exactly. When the upstream template changes a default, update the
corresponding file here.


## Key invariants for contributors

- **Parity with CI is the north star.** Any behaviour difference between a local
  `ddev phpcs` run and the CI `phpcs` job is a bug.
- **No per-start installation.** All tools must be installed in `web-build/Dockerfile.module-developer`.
  Commands must not `composer require` or `npm install` at runtime. The intended
  exceptions are commands whose whole job is installing, run only on explicit
  request: `core-js-install`, `variants build`, `checks --fresh-current`,
  and the variant builds `checks` makes when its prompt is answered that way
  (or `--stale-builds=rebuild`, for stale builds). Nothing may call them as
  a side effect.
- **Project-local binary wins.** When the project vendors a tool (e.g. phpcs via
  `drupal/coder`), that binary takes precedence over the globally installed one.
- **`HostWorkingDir: true` is set on every command** so the container's working
  directory matches wherever the developer ran the `ddev` command on the host.
- **Every command sources `init.sh` before reading positional arguments.** A single
  `source /mnt/ddev_config/module-developer/lib/init.sh` line, placed after binary
  resolution but before the command reads `"$@"`, applies defaults, or parses
  arguments, normalizes absolute host-path arguments (and is the hook for any future
  shared utilities). New commands must follow the same pattern.
- **Never hard-code Drupal core or PHP versions.** Resolve them from upstream
  with `module-developer/lib/ci-versions.sh`, and detect `php${V}` at run time.
- **Read `.gitlab-ci.yml` only through the `init.sh` readers.** Don't grep it, and
  don't assume it's in the current directory or the project root (see "Reading
  `.gitlab-ci.yml`").
- **Temp files must always be cleaned up.** Commands that create temp neon/config
  files must remove them in all exit paths (capture exit code, then `rm -f`, then
  `exit`).
- **Config file paths inside the container** — bundled configs are available at
  `/mnt/ddev_config/module-developer/config/<file>` (the DDEV mount point for files
  in `.ddev/`). Use this path in command scripts, not the host-side
  `.ddev/module-developer/config/` path.


## Adding a new command

1. Add a `commands/web/<toolname>` bash script following the binary-resolution /
   default-path / config-priority pattern above.
2. Source `module-developer/lib/init.sh` after binary resolution and **before** the
   script reads `"$@"`, applies defaults, or parses arguments, so the command gets
   host-path normalization (see "Source `init.sh` before reading arguments" above):
   ```bash
   # shellcheck source=../../module-developer/lib/init.sh
   source /mnt/ddev_config/module-developer/lib/init.sh
   ```
   Skipping this means absolute host paths silently won't resolve for the command.
3. Add the command to `install.yaml` under `project_files`.
4. Add tool installation to `web-build/Dockerfile.module-developer` (Composer global require or
   `npm install -g`).
5. If the tool has a configurable default, add a bundled config to
   `module-developer/config/` and list it in `install.yaml`.
6. Add a Bats test in `tests/fixtures.bats` that verifies the command exits 0 on a
   clean fixture and non-zero on a dirty fixture.
7. If the new tool has a corresponding Drupal GitLab CI job, add it to the Phase 1
   sequence in `commands/web/checks` with the appropriate `SKIP_*` and
   `_*_ALLOW_FAILURE` variable names. Also add `parallel-lint` to the binary loop in
   `tests/helpers.bash`. The `ddev help` assertion needs no edit: it checks every
   file in `commands/web/` after a directory install, and the commands the
   installed manifest lists after a release install.
8. If the tool's results depend on PHP, core, the database or
   PHP_CodeSniffer's version, declare its environment lines and run it
   through `ddev_module_developer_exec` / `_exit` (see "Environment lines
   after a standalone run").
9. Add the command to the README's command list, document it in `docs/` (see "User documentation"), and update the command table in `AGENTS.md`.


## User documentation

Written for module developers using the add-on; AGENTS.md is for
contributors. Each user-facing change updates the page it belongs to:

| File | Covers |
| ---- | ------ |
| `README.md` | What the add-on is, install, the command list, a first `ddev checks`, `checks-fixes`; links to the rest |
| `docs/checks.md` | `ddev checks`: options, allow_failure, strict mode, skips, environment warnings, `--fresh-current`, PHPUnit |
| `docs/variants.md` | CI variants, builds, `variants run`, the build's server and databases, the Drupal CMS job, the volume |
| `docs/configuration.md` | Every flag, `web_environment` variable and `.gitlab-ci.yml` variable (the settings reference), precedence, config files |
| `docs/ci-differences.md` | Every known difference from CI, kept on purpose or not yet fixed |
| `TROUBLESHOOTING.md` | Fixes; seven command messages name this file, so it stays at the root |

A new setting goes in the settings reference in `docs/configuration.md`
as well as on its own page; a new precedence rule under "Precedence"
there; a difference from CI found or kept, in `docs/ci-differences.md`.
Links between pages use GitHub's heading anchors; check them after
renaming a heading.


## Testing

Tests use [Bats](https://bats-core.readthedocs.io/en/stable/). Run them after
initialising the submodules:

```bash
git submodule update --init
./tests/bats/bin/bats ./tests
```

Tests run automatically on every push via GitHub Actions and on a nightly schedule.

CI runs each DDEV version in two shards, `tests/run-shard.sh variants` (just
`tests/checks-variants.bats`, the longest file) and `rest` (every other
file, three at a time with `bats --jobs 3 --no-parallelize-within-files`,
which needs GNU parallel). A new test file lands in `rest` without any
change. Files can therefore run at once: each must use a project name of
its own and keep its scratch files inside its own containers or
`TESTDIR`. `helpers.bash` wraps `ddev start|stop|restart|delete|poweroff`
in a host-wide `flock` (when `flock` exists), because those start and stop
DDEV's shared router. The tests in one file always run in order. The same
command works locally (`BATS_SHARD_JOBS` sets the number of files at a
time; `brew install parallel flock` on macOS).
