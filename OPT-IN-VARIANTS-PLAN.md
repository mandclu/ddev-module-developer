# Plan: Drupal GitLab CI opt-in variants in `ddev checks`

Branch: `opt-in-variants`. All work for this plan is implemented, tested and
committed on this branch until it is ready to merge into `main`.

Read `AGENTS.md` first. This plan assumes you know the command-script pattern,
`init.sh`, the `checks` orchestrator and the contributor invariants described
there.

## How to use this file

- Work through the steps in order. Each step is meant to be built, reviewed and
  merged on its own, and leaves the add-on in a usable state.
- Start each step by doing its **Verify first** items. If one turns out
  differently from what the plan assumes, stop and report back before building
  around it.
- When a step is done, tick it in the progress list below and add a one-line
  note (commit hash, anything that changed from the plan).
- Every step updates README.md and AGENTS.md for whatever it changes, and adds
  any new project file to `install.yaml`.
- New command files carry the `#ddev-generated` marker, set
  `HostWorkingDir: true`, and source `init.sh` after binary resolution and
  before reading arguments.

## Progress

- [x] Step 1: read the right `.gitlab-ci.yml`, with a proper YAML reader
  — commit "Read the active .gitlab-ci.yml with yq, walking up from the target"; yq v4.54.3 verified; additions: `checks` prints `CI settings from: …`, unparseable files warn and are ignored, starts outside `${DDEV_APPROOT}` find nothing.
- [x] Step 2: match CI's allow-failure defaults; add `--strict`
  — commit "Match Drupal CI's allow-failure defaults in checks; add --strict"; job names checked against upstream `default-ref` (36d594cc); additions: `_ALL_VALIDATE_ALLOW_FAILURE` no longer applies to phpunit (as upstream), only `"1"`/`"0"` are decisive, `{exit_codes: …}` falls through to the default.
- [x] Step 3: resolve upstream versions; builds volume; read-only `ddev variants list`
  — commit "Resolve upstream CI variant versions; add the module-developer volume and ddev variants list"; upstream read at `default-ref` (36d594cc); changes: volume `${DDEV_SITENAME}-module-developer` at `/var/lib/module-developer`, removal asks (on /dev/tty) to stop the project, retry or leave the volume while the web container holds it, and leaves it without a terminal, cache TTL `MODULE_DEVELOPER_UPSTREAM_CACHE_TTL` hours (default 24), bulk/include readers added to init.sh, repo and `remote:` URLs resolved too; ref order changed to include `ref:` then `default-ref` (`_GITLAB_TEMPLATES_REF` in the file ignored with a note).
- [x] Step 4: `checks` reports opted-in variants; honours `OPT_IN_TEST_CURRENT=0`
  — commit "Report opted-in CI variants in checks; honour OPT_IN_TEST_CURRENT"; main.yml re-read at `default-ref` (36d594cc), matrix confirmed; changes: lines use the summary's `label  (note)` form (`-  PHPStan (next minor · 11.5.x-dev · PHP 8.3)  (not built)`), aren't counted in `Result:`, and honour `SKIP_PHPSTAN`/`SKIP_PHPUNIT` (the variant jobs have the skip rules); any `OPT_IN_TEST_CURRENT` other than `"1"` opts out, as upstream; `checks` downloads with a 2s connect timeout.
- [x] Step 5: environment-version warnings
  — commit "Warn when the local PHP, core or database differ from CI; resolve phpcompat's testVersion"; upstream re-read at `default-ref` (36d594cc), `DDEV_DATABASE` is `<engine>:<version>` (mariadb, mysql, postgres); additions: core is compared with the latest matching release in Composer's per-project Packagist cache (major.minor), falling back to the constraint by X.Y; phpcompat's testVersion is the lowest PHP of current plus opted-in variants CI runs; the database isn't compared when CI doesn't run the site's phpunit, and a SQLite `SIMPLETEST_DB` counts; with upstream unavailable one `-` line names what wasn't compared.
- [x] Step 6: build machinery: `ddev variants build | clean | shell | copy`
  — commit "Build Drupal GitLab CI variants locally: ddev variants build, clean, shell and copy"; upstream read at `default-ref` (36d594cc); git fetch by commit verified for a release, a -dev tip and a non-tip commit; Composer's cache is DDEV's per-project `/mnt/ddev-project-cache/composer` (not global, not in the volume); changes agreed with the maintainer: the build root gets relative links to every top-level module entry, with Composer's write targets (`composer.json`/`.lock`, `.editorconfig`, `.gitattributes`, `recipes/`, `drush/`) copied and `vendor/` and gitignored entries left out; upstream `symlink_project.php` runs from the live module and its links are made relative; per-build `COMPOSER_HOME` (the image's isn't writable); all of `.composer-base` is mirrored (`PROJECT_NAME`/`PROJECT_TYPE`, `COMPOSER_EXTRA`, every `COMPOSER_*` variable, require-drush, the `_WEB_ROOT` clash check, `core/.env`); `clean --all` is this module's builds, `clean --everywhere` every module's and `--everywhere --everything` the whole volume (changed with the maintainer after implementation); `list` gains INSTALLED, SIZE and AGE columns. `checks` still says `(not built)` for built variants (Steps 9–10).
- [x] Step 7: point parallel-lint, phpstan and phpunit at a build; `ddev variants run`
  — commit 6985b52 "Run parallel-lint, phpstan and phpunit against a variant build; add ddev variants run"; upstream read at `default-ref` (36d594cc); changes agreed with the maintainer: phpunit runs from the build root (CI's `$CI_PROJECT_DIR`), not the module folder, using a temporary real copy of a linked module `phpunit.xml(.dist)` (PHPUnit realpaths its config); parallel-lint runs the build's binary on the variant's PHP over the live files with today's arguments, because it doesn't follow the build's symlinks (CI runs it in a real clone for the same reason); phpunit uses SQLite inside the build until Step 11, and unsets the site's base URL; missing, failed and building builds are refused (exit 1), stale ones run after a warning; with no path argument, phpstan and phpunit get the module's folder in the build, as CI always passes one; `MODULE_DEVELOPER_PHP` also applies to site runs.
- [x] Step 8: `--fresh-current`
  — commit a26e6bf "Add checks --fresh-current: run PHP Lint, PHPStan and PHPUnit against a CI-style current build"; upstream read at `default-ref` (36d594cc, unchanged); changes agreed with the maintainer: the build runs before Phase 1 (as CI's composer job), its output goes to build.log with a one-line summary (last 20 lines on failure); results are labelled `(current build · <core> · PHP <V>)`; a failed or unbuildable build (no module, upstream unavailable, no php${V}) is ✗ for all three whatever allow_failure says, PHPUnit included; nothing is built when all three are skipped, and with `OPT_IN_TEST_CURRENT=0` PHP Lint still runs on the build (CI's composer-lint `needs: [composer]`); env warnings drop PHP and core and compare the build's SQLite; the "preceding checks failed" gate stays; phpunit's build branch, not Phase 3, checks the build's bootstrap.
- [x] Step 9: variant phpstan in `checks`; `--variants[=list]`
  — commit 73e5acc "Run phpstan against built CI variants in checks; add --variants"; upstream re-read at `default-ref` (36d594cc, unchanged); as planned, plus: a variant job without its own `allow_failure:` inherits `phpstan:`'s (`extends: phpstan`), which is what makes Smart Date's max PHP ✗; the next-major rewrite is in phpstan's build branch (journalled, restored by an EXIT trap, a killed run undone by the next), so `ddev variants run next-major phpstan` gets it too; `--variants=` names run even when CI's max-PHP check would skip them, and an unknown name or `current` exits 2; built variants' phpunit lines say "not run" until Step 11; ci-versions.sh arrays are now `declare -gA` (they were local when sourced inside a function); Smart Date commits 2–5 match CI in every cell.
- [x] Step 10: stale-build and missing-build prompt; age limit
  — commit d2b9dba "Ask before running stale or missing variant builds in checks; age out -dev builds"; verified that DDEV custom web commands get a TTY on stdin/stdout/stderr from a terminal (and none at all when stdout is piped, so `ddev checks | tee` doesn't ask); as planned, plus: one prompt with two questions, `[R]ebuild/[u]se/[s]kip` for all stale builds and `[y/N]` for never-built ones; `--stale-builds=rebuild|use|skip` answers only the first, so only a `y` builds a never-built variant; only variants whose phpstan job checks would run are asked about (not previous minor until Step 11, not failed builds); builds run after Phase 2 and before Phase 3, and every variant phpstan run now follows them (lines spliced back after the site PHPStan), so a variant ✗ still gates the site PHPUnit; a `use`d stale build counts with CI's allow_failure, labelled `(stale build)`; a failed rebuild is a `-` line; a `-dev` build is one whose `inputs.core` or `installed_core` is dev, aged in `ddev_module_developer_variant_status` so `variants list`/`run`/`build` see it; `_fresh_current_build`'s quiet build is now the shared `_quiet_build`.
- [x] Step 11: variant phpunit (Unit and Kernel)
  — commit 82b66d4 "Run phpunit against built CI variants in checks, each on its own database"; upstream re-read at `default-ref` (36d594cc, unchanged); choices agreed with the maintainer: each build (current too) gets `variant_<module>__<variant>` on the project's own db server whatever its engine (a `⚠` in the env lines when it differs from CI), created as root and granted to `db` (DDEV's `db` can only use `db.*`; a grant outlives DROP DATABASE, so clean revokes it too; on Postgres `db` is a superuser and creates it); `_TARGET_DB_TYPE: sqlite` (globals, `phpunit:` or `phpunit (<v>)`) uses CI's SQLite path in the build, and a failure to create the database falls back to it with a warning; variant PHPUnit takes the site's "preceding checks failed" gate (snapshot after the site PHPUnit; variants don't gate each other); allow_failure from main.yml's job definitions, no variable (max PHP, next minor, next major `true`; previous minor/major inherit `phpunit:`); next major's dependency rewrite shares the info.yml journal; previous minor is now asked about in the prompt; variant ⚠ lines say "allowed to fail by default, as in CI" instead of mentioning `--strict`.
- [x] Step 12: variant Functional tests
  — commit a1625db "Serve variant builds for Functional tests; run FunctionalJavascript through a WebDriver"; upstream re-read at `default-ref` (36d594cc, unchanged); choices agreed with the maintainer: the build is served under `/<web root>/`, as CI's Apache serves `http://localhost/$_WEB_ROOT` (a router of the add-on's, `lib/php-server-router.php`, which also redirects `/web` to `/web/` and gives 404s a page: without that, core's `initFrontPage()` landed on Chrome's own error page and every FunctionalJavascript test failed with `invalid cookie domain`); FunctionalJavascript runs when the WebDriver in `MINK_DRIVER_ARGS_WEBDRIVER` answers `<url>/status` (any WebDriver, not only the add-on's service), with CI's browser options (the module's `MINK_DRIVER_ARGS_WEBDRIVER`, else main.yml's default or, for core up to 11.0, legacy one) sent to the local WebDriver's URL; PHP's built-in server on the build's PHP, a random port in 20000–29999 retried when the bind fails, `PHP_CLI_SERVER_WORKERS` (default 4; 1–8 gave the same results), stopped by phpunit's EXIT trap and, when the run is SIGKILLed, by `setpriv --pdeathsig`; verified that `web` resolves from the Selenium container and nothing firewalls it, and that Functional tests leave the build's database as they found it; the not-run line names only FunctionalJavascript, with the Selenium hint or the WebDriver that isn't answering; `browser_output` is emptied at the start of a run and the server's log kept; Smart Date's MR 254 (pipeline 1089968): every Functional and FunctionalJavascript class matches CI on current, max PHP, previous minor, next minor and next major, and each run's exit status matches its job's. Full suite: every test passes except the known `install from release` (tests/test.bats); it ran in two parts, because another project's Selenium briefly held port 7900, and ci-yml-lookup, host-path-args and variants-build were also run on their own.
- [x] Step 13: the Drupal CMS job
  — commit 4e07c98 "Build and run CI's Drupal CMS job as the drupal-cms variant"; upstream re-read at `default-ref` (36d594cc, unchanged; drupal_cms `site-templates.ci.yml` 2.2.10); choices agreed with the maintainer: the build is the job's composer steps, each run resets `sites/default`, installs the site template on SQLite, enables the module, serves it with `drush serve` on php${V} (random port, own process group, watchdog) and visits `PAGES`; the steps are mirrored from 2.2.10 and a different included file is a note, not staleness; a failed composer step counts by allow_failure as an MR pipeline sees it (manual unless `_AUTORUN_DRUPAL_CMS` is `all` or `*mr`), a preflight refusal is `-`, and a failed build reads as stale once its inputs change or it ages; the build always ages by `MODULE_DEVELOPER_DEV_BUILD_MAX_AGE`; the checks line is last, gated like variant PHPUnit, in the prompt and `--variants`; every `ddev variants` subcommand takes `drupal-cms`. Smart Date 4.3.x: `ddev checks --variants=drupal-cms` ✓ (drupal_cms_starter 2.2.10, Drupal 11.4.14, PHP 8.3, both pages 200), identical to the job script run by hand. Full suite: every test passes except the known `install from release` (tests/test.bats).
- [x] Follow-ups from the Later list (2026-12-09), agreed with the maintainer:
  — 3ef82d0 a build's templates ref is recorded only, not compared (its values and the scripts' hashes are inputs already); `IGNORE_PROJECT_DRUPAL_CORE_VERSION`, `_COMPOSER_SYMLINK` and the `COMPOSER_*` variables became inputs. 094e554 phpunit's deprecation variables are read as CI's job sees them (the variant's `phpunit (…)` job, `phpunit:`, top level; then the environment; then upstream's defaults, so `PHPUNIT_FAIL_ON_PHPUNIT_DEPRECATION: '0'` applies). 22bdd12 the module's `$_PHPSTAN_BASELINE_FILENAME` is included with the bundled config, on site and build runs. 9403b3a phpcs reads `_PHPCS_EXTRA` (and `--report-width=120`), phpstan `_PHPSTAN_LEVEL` and `_PHPSTAN_EXTRA`; the phpcs standard is the module's config, then the site root's, then CI's `assets/phpcs.xml.dist` cached in the volume, then the bundled copy, and nothing is downloaded into the project. c8e7d54 `ddev variants run current phpcs` and `checks --fresh-current` run the build's phpcs; otherwise an environment line compares Coder and PHP_CodeSniffer with the current build's (a `-` line without one); Coder isn't pinned in the image.
- [x] User documentation (2026-12-10, raised by the maintainer)
  — 16971d7 the README keeps install, the commands and a first `ddev checks`; `docs/checks.md`, `docs/variants.md`, `docs/configuration.md` (settings reference, where settings go, precedence) and `docs/ci-differences.md` hold the rest; TROUBLESHOOTING.md stays at the root (command messages name it) and takes the README's troubleshooting entries; AGENTS.md says which page a change belongs on.
- [x] Lint commands' CI variables (2026-12-10, agreed with the maintainer)
  — 737b385 eslint, stylelint, cspell and parallel-lint read their variables as CI's jobs see them (`ddev_module_developer_ci_job_env_var`: the job's `variables:`, top level, `$VAR` expanded; then the environment; then upstream's default); a value set to `''` counts as set in `ci_tool_file_var`, so `_ESLINT_EXTRA: ''` drops `--quiet`; cspell gained `_CSPELL_MINWORDLENGTH`, `_CSPELL_EXTRA` and `_CSPELL_SHOW_PROGRESS`. Still top-level only: `SKIP_*` and `_*_ALLOW_FAILURE`.
  — 3214553 cspell's `prepare-cspell.php` and default `.cspell.json` come from the upstream cache (`ddev_module_developer_ci_file`, the generalised `ci_asset`, with a content check), not a hard-coded `default-ref` URL; offline it uses the cached copies.
- [x] Scripts and assets from `_CURL_TEMPLATES_REF` (2026-12-10, agreed with the maintainer)
  — 497d13e scripts and assets come from `_CURL_TEMPLATES_REPO`/`_CURL_TEMPLATES_REF` (top-level, single `$VAR` expanded), else `project/gitlab_templates` at `default-ref`, as main.yml's `.calculate-gitlab-ref` and upstream's `docs/info/templates-version.md`; includes still come from the include's ref; `variants list` shows a `Scripts, assets:` line when they differ and notes a pinned include without `_CURL_TEMPLATES_*`.
- [x] Unbuildable variants (2026-12-10, from the Later list, as proposed to the maintainer)
  — 2769bc8 an opted-in variant CI runs on a PHP the web container lacks keeps its `-` lines (Decisions unchanged), and `checks` adds a `⚠` under `── Environment vs CI ──` naming its jobs and which fail the pipeline by CI's allow_failure (`phpunit (previous major)` does; `_unrunnable_variant_lines`); a variant only named in `--variants` and jobs CI skips get none. `variants run` against a build the preflight refused no longer points at a `build.log` that doesn't exist, and names the TROUBLESHOOTING.md entry (`_mdv_failed_hint`, also for `run drupal-cms`).

- [x] Composer lint (2026-12-10, agreed with the maintainer: option A and a command)
  — c944c2e `ddev composer-lint` runs CI's `composer-lint` job: `composer validate` on the generated `composer.json` (build only: `--fresh-current`, `variants run current composer-lint`), `composer validate --no-check-lock` on the module's (CI restores the original into `$DRUPAL_PROJECT_FOLDER` and moves its lock aside), then parallel-lint; every step runs, exit 1 when any failed. `checks`' first line is now "Composer lint" (was "PHP Lint"); a missing parallel-lint is a note on it, not a skip. Verified with Composer 2.11.4: no `description` exits 2, a capitalised `name` 1, no `license` only warns.
- [x] PHPUnit's test selection (2026-12-10, item #2 of the pending-issues review)
  — f99c08d `ddev_module_developer_ci_phpunit_selection` (ci-versions.sh) resolves `_PHPUNIT_CONCURRENT`, `_PHPUNIT_TESTGROUPS`, `_PHPUNIT_EXTRA` and `_RUNTESTS_EXTRA` as main.yml's `.phpunit-check-extra-variable` and `.phpunit-base-script` do (BC copy, `-`, both exit-1 checks); `phpunit` adds `--group`, `_PHPUNIT_EXTRA` (binary mode, which also drops run-tests.sh's deprecation flags and core's `<source>`) or the translated `_RUNTESTS_EXTRA` (`--types` as excluded `tests/src/<type>` directories, on the site through a temp copy of core's config too). Against a build the module's `phpunit.xml(.dist)` is used only with `_PHPUNIT_CONCURRENT: 0`. `checks`' not-run line follows `--types`.
- [x] Remember a "no" to the never-built question for a week (2026-12-10, agreed with the maintainer)
  — e3e4ca8 `_variant_declined` / `_variant_declined_file` in `checks`: `<volume>/<module>/.<variant>.declined` holds the answer's epoch; for `VARIANT_DECLINE_DAYS` (7) days the variant isn't asked about (unless named in `--variants`), a note before the checks gives `ddev variants build <v>`, and its `-` lines say `not built, as answered; … asked again from <date>`. `y` removes the record.
- [x] `SKIP_*` and `_*_ALLOW_FAILURE` as CI's jobs see them (2026-12-10, item #5 of the pending-issues review)
  — 83492ee `checks`' `_ci_job_var <job> <parent> <NAME>`: the job's `variables:`, then the job it extends (every `phpstan (…)` / `phpunit (…)` job `extends:` the plain one, at 36d594cc), then the top level, `$VAR` expanded, `''` counting as set. `_is_skip` (job from `SKIP_JOB`; variant entries pass their job and tool) and `_allow_failure` steps 1–2 use it, as does the `_PHPUNIT_ALLOW_FAILURE` notice. GitLab's job-rules docs use a job variable in `rules:if`; whether a `$VAR` value is expanded there isn't documented, and it is expanded here, as the tool options are.
- [x] `ddev add-on remove` drops the build databases (2026-12-10, from the Later list, at the maintainer's request)
  — dfb12f9 a `removal_actions` entry before the volume's runs `module-developer/scripts/drop-build-databases.sh`: with the project running, `ddev exec` calls `ddev_module_developer_variant_db_drop_all` (MySQL/MariaDB/PostgreSQL, grants revoked); stopped, `ddev stop` has removed the containers, so it prints how to drop them (or `ddev delete`).
- [x] CI fixes and small Later items (2026-12-10, at the maintainer's request)
  — 5ef18b0 the workflow's `--filter-tags !release` is unquoted (the add-on test action runs `$TEST_COMMAND` unquoted, and bats 1.14 fails an empty suite, so every push and PR run failed). d3c455a the old add-on Dockerfiles are fixtures, not `git show` (CI's checkout is shallow). a5c91fb the stylelint-order follow-up is gone: the five tests pass, and "checks: exits 0 on clean_module…" now runs with `--strict` and refuses `passed with warnings`; a TROUBLESHOOTING entry for browser tests running out of memory; documented: test sites left in a build's database, a shared `browser_output`, the Drupal CMS build's absolute path, Nightwatch, and the target's versus the module root's `.gitlab-ci.yml`. Left for later as not small: CI's `.phpunit-tests-exist-rule` (clean_module has no tests, so five test files' PHPUnit expectations change), a path for flags-only site runs, the Selenium version in the env lines.
- [x] CI's `.phpunit-tests-exist-rule` (2026-12-10, from the Later list, at the maintainer's request)
  — 4fd3785 `checks`' `NO_TESTS`: no `*Test.php` under a `tests` directory of the module root (`vendor`, `node_modules`, `.git` pruned) makes the site PHPUnit `-  PHPUnit  (not run in CI — no tests: nothing matches **/tests/**/*Test.php)` (counted, after the opt-out and `SKIP_PHPUNIT`), every variant phpunit entry's note (after the max PHP check, upstream's rule order at 36d594cc), keeps `--fresh-current` from building for phpunit alone, and drops the database comparison. Tests that need PHPUnit to run use `add_test_class` (clean_module has no tests).
- [x] A path for flags-only runs (2026-12-11, agreed with the maintainer: CI's choice in each case)
  — d21ae02 `phpstan analyse` and `phpunit` with only flags get the path a run without arguments gets (`.` on the site, `_build_default_path` on a build), as CI always passes the module (`analyze .`, `$DRUPAL_PROJECT_FOLDER`, `--directory`; read at 36d594cc): `ddev_module_developer_needs_default_path` (init.sh). Not for `--testsuite`/`--exclude-testsuite` (a path makes PHPUnit ignore them), `--list-suites`, `--version`, `--help` and the like, or phpstan's other subcommands; on the site, not outside a module. A project-root config gets it too, as do `--list-tests`, `--list-groups` and `-c` (all as CI). An option's value (`-c phpstan.neon`, `--log-junit junit.xml`) no longer counts as a path, on build runs and in `_md_split_tests` / `_md_ci_selection` too (`ddev_module_developer_takes_value`).
- [x] The browser in the environment warnings (2026-12-11, agreed with the maintainer: a `⚠` line and a TROUBLESHOOTING entry; Chromium and Chrome of one major version match)
  — ccc8cc4 found first: CI's browser depends on core (main.yml at 36d594cc): `.with-chrome` (`selenium/standalone-chrome:127.0`, a literal) for 11.1 and later, `.with-chrome-legacy` (`$_CONFIG_DOCKERHUB_ROOT/$_TARGET_CHROMEDRIVER:$_TARGET_CHROMEDRIVER_TAG`, `webdriver-chromedriver:production`, Chrome stable at image build time) up to 11.0; the local version comes from the WebDriver's `/status` (Selenium slot stereotypes say `browserVersion` and the chromium binary), with no session; `selenium/standalone-chromium:127.0` exists for arm64, so the warning can be fixed on Apple Silicon too. `checks` records the phpunit runs whose FunctionalJavascript tests used the WebDriver (`BROWSER_RUNS`) and appends `ddev_module_developer_browser_lines` (variants.sh): CI's service from the job's `MINK_DRIVER_ARGS_WEBDRIVER` URL, its image read from main.yml (`ddev_module_developer_ci_file` now caches `includes/…` under the include's ref), majors compared, grouped like the build databases; `-` for the unpinned legacy image, another WebDriver, no version. The fixtures gained main.yml's two services and the three legacy variables.
- [x] A hint when the WebDriver stops answering mid-run (2026-12-11, from the Later list)
  — 5d2ba8d phpunit runs every site and build run through `_md_run_watched`: a failed run whose WebDriver answered at the start and no longer answers `/status` (`ddev_module_developer_webdriver_gone`) says so on stderr and names TROUBLESHOOTING.md's "FunctionalJavascript tests crash or crawl" (which now shows both messages); `checks` adds an uncounted `-` line after that PHPUnit line and resets its WebDriver check, so later builds leave FunctionalJavascript out rather than run it into a dead browser. Covers the OOM kill the Later item saw (the add-on's container doesn't restart); a tab crash with the container alive still answers `/status`, so it isn't detected.
- [x] Environment warnings in `checks-fixes` and the standalone commands (2026-12-11, agreed with the maintainer: option A, all three)
  — 43272bd `checks-fixes` prints PHP, core and PHP_CodeSniffer lines before its summary (`--env-warnings` / `--no-env-warnings`, `MODULE_DEVELOPER_ENV_WARNINGS`), since versions change what phpcbf and rector rewrite. The tools print their own lines on stderr after a run, only when stderr is a terminal and not against a build: phpcs and phpcbf PHP and PHP_CodeSniffer, phpstan (`analyse`) and rector (`process`) PHP and core, phpunit PHP, core and database, parallel-lint and composer-lint PHP, eslint and stylelint core (init.sh's `ddev_module_developer_env_for` / `_exec` / `_exit`; `exec` still when nothing is due). `checks` and `checks-fixes` set `DDEV_MODULE_DEVELOPER_ENV_QUIET`, so the block appears once. Tests: tests/env-warnings.bats (pseudo-terminal through `write_tty_run`, moved to helpers.bash).
- [x] CI time (2026-12-11, the maintainer chose both options)
  — 0be70f3 Found first: ddev/github-action-add-on-test@v2 has no cache input, and a Composer cache wouldn't help: the PR suite installs nothing with Composer (builds are shims; only the nightly `release` tests install). The 37 minutes were about 22s of project setup per file and ~30 minutes of tests, `checks-variants.bats` alone 13. Each DDEV version now runs two shards (`tests/run-shard.sh`): `variants` (checks-variants.bats alone) and `rest` (every other file, three at a time with `bats --jobs 3 --no-parallelize-within-files`, GNU parallel installed by the workflow). Each file already had a project of its own and kept its scratch files in its containers; helpers.bash puts `ddev start|stop|restart|delete|poweroff` under one host-wide `flock`, since those start and stop DDEV's shared router. The floor is now checks-variants.bats.
- [x] MySQL 8 and `www-data` (2026-12-11, the maintainer chose docs only and keep, from the options below)
  — a71ff24 Found first: CI's database image (`drupalci-environments` `mysql-8:production`) is `FROM mysql:8.0-debian`, published for amd64 only, plus a `my.cnf` (`transaction_isolation = READ-COMMITTED`, `sql_mode = ONLY_FULL_GROUP_BY,TRADITIONAL`, `utf8`, `mysql_native_password`). Options were an optional compose-profile sidecar (`ddev start --profiles`, `mysql:8.0` with that `my.cnf`), docs only, or nothing. Docs only: TROUBLESHOOTING.md's new "The database differs from CI's" (`ddev utility migrate-database mysql:8.0`, what stays different), linked from docs/checks.md and docs/ci-differences.md; the warning line is unchanged. In DDEV's web container `sudo -u www-data` needs a password, but `sudo setpriv --reuid=www-data` works; `www-data` can't write the bind-mounted project, and a build's module files link to it, so matching CI would mean changing the owner of the live checkout. Kept as the web user; docs/ci-differences.md says why.
- [x] run-tests.sh in builds (2026-12-11, the maintainer chose builds only; one file or directory maps to run-tests.sh, PHPUnit options to the binary; concurrency min(CI's, 4))
  — af32c2d Verified first, by hand on Smart Date's real builds: run-tests.sh needs an absolute `--directory` (it `chdir`s into the web root; CI's `$DRUPAL_PROJECT_FOLDER` is absolute), and absolute `--file` and subdirectory `--directory` work. A build phpunit run with `_PHPUNIT_CONCURRENT` 1 and exactly one path (the module's folder by default, so `checks` and `--fresh-current` too) runs the build's `core/scripts/run-tests.sh` with main.yml's arguments in its order: `--php` up to 11.3, `--concurrency` (`_CONCURRENCY_THREADS` capped by `MODULE_DEVELOPER_RUNTESTS_CONCURRENCY`, default 4), `--repeat 1`, `--sqlite`, `--dburl`, `--url` (the build's server), `--xml`, `--keep-results --verbose --non-html`, `DIRECTORY_ARGUMENT`, `_RUNTESTS_EXTRA` and `WHAT_TO_RUN`; the deprecation variables in the environment. PHPUnit options, several paths, or FunctionalJavascript classes without a WebDriver keep the binary, with a note. Verified with the add-on's code on Smart Date: 11.4.14 (20/20 classes, FunctionalJavascript included, concurrency 4, 100s) and 11.3.23 (`--php`, `--all` → `--directory`, cap 2). Tests: tests/binary-precedence.bats (a run-tests.sh shim in the fake build). The site keeps the binary. Fixed afterwards (with the item below's release-test run): from core 11.4 run-tests.sh starts each class through `vendor/phpunit/phpunit/phpunit`'s `#!/usr/bin/env php`, so the tests ran on the container's default PHP (8.4) in an 8.3 build; the run now puts a `php` link to the build's PHP first on `PATH`. The release test's Functional fixture lacked `#[RunTestsInSeparateProcesses]`, a deprecation core 11.5 fails in run-tests.sh, as in CI; the fixture has it now.
- [x] No `.gitlab-ci.yml`: no variants (2026-12-11, the maintainer chose the recommended approach)
  — (committed with this entry) Found first, on checklistapi (no `.gitlab-ci.yml`): `ddev checks` listed next minor as opted in, because upstream's defaults (1.17.7: `OPT_IN_TEST_NEXT_MINOR` is '1' while a beta or rc exists) applied with no pipeline to apply them to. Without a `.gitlab-ci.yml`, `checks` now takes every variant (and Drupal CMS) as not opted in; `--variants=<name>` still runs one. `variants list` keeps showing upstream's defaults, with a header line saying `checks` runs none. Tests: tests/checks-variants.bats (a fixture whose next minor defaults to '1'), tests/ci-versions.bats (the header).
---

## Background: what upstream does

Source: `https://git.drupalcode.org/project/gitlab_templates`, ref `default-ref`,
as read in December 2026. Line numbers will drift; search by anchor or job name.

Files:
- `includes/include.drupalci.main.yml`: jobs, rules and anchors
- `includes/include.drupalci.variables.yml`: user-facing variables and their defaults
- `includes/include.drupalci.hidden-variables.yml`: the `CORE_*` and PHP version labels
- `scripts/expand_composer_json.php` and `scripts/symlink_project.php`: how CI
  builds the codebase
- `docs/info/variants.md` and `docs/info/customizations.md`

### Version labels

The `CORE_*` and PHP values are hard-coded literals in
`hidden-variables.yml`, updated by hand by the maintainers.
`scripts/check-versions.php` checks them against drupal.org. They are not
computed. Values seen in December 2026:

| Variable | Value |
|---|---|
| `CORE_STABLE` | `~11.0` |
| `CORE_PREVIOUS_MINOR` | `~11.3.0` |
| `CORE_NEXT_MINOR` | `11.5.x-dev` |
| `CORE_PREVIOUS_STABLE` | `~10.0` |
| `CORE_MAJOR_DEVELOPMENT` | `main-dev` |
| `CORE_PHP_MIN` | `8.3` |
| `CORE_PHP_MAX` | `8.5` |
| `CORE_NEXT_PHP_MIN` | `8.5` |
| `CORE_PREVIOUS_PHP_MIN` | `8.1` |
| `DRUPAL_NEXT_MAJOR` | `12` |
| `MYSQL_PERCONA_MARIADB` | `mysql` |
| `CORE_MYSQL_TEST_DEFAULT` | `8` |

Drupal 12 is about to go stable. When upstream switches, expect roughly:
`CORE_STABLE ~12.0`, `CORE_PHP_MIN 8.5`, `CORE_PREVIOUS_STABLE ~11.0`,
`CORE_PREVIOUS_PHP_MIN 8.3`, `CORE_PREVIOUS_MINOR` blank until 12.1. For
Drupal 11, the switch came about nine weeks after release. **Never hard-code
any of these values**; always resolve them (step 3).

The global default is `PHP_VERSION: $_TARGET_PHP`, and `_TARGET_PHP` defaults
to `$CORE_PHP_MIN`. So variants that don't set `PHP_VERSION` (current,
previous minor, next minor) run on `CORE_PHP_MIN`, not on the DDEV project's
PHP.

### Variant matrix

| Variant | Core | PHP | Stability | phpstan job | phpunit job | phpunit allow_failure |
|---|---|---|---|---|---|---|
| current | `CORE_STABLE` | `_TARGET_PHP` | – | ✓ | ✓ | false |
| max PHP | `CORE_STABLE` | `CORE_PHP_MAX` | – | ✓ | ✓ | true |
| previous minor | `CORE_PREVIOUS_MINOR` | `_TARGET_PHP` | – | **none** | ✓ | false |
| previous major | `CORE_PREVIOUS_STABLE` | `CORE_PREVIOUS_PHP_MIN` | – | ✓ | ✓ | false |
| next minor | `CORE_NEXT_MINOR` | `_TARGET_PHP` | dev | ✓ | ✓ | true |
| next major | `CORE_MAJOR_DEVELOPMENT` | `CORE_NEXT_PHP_MIN` | dev | ✓ + amend | ✓ + amend ×2 | true |

- Every `composer (…)` job sets `IGNORE_PROJECT_DRUPAL_CORE_VERSION: 1`,
  including plain `composer` (current). CI's "current" is itself a fresh build,
  not the developer's site.
- Previous major also sets `PHP_IMAGE_VARIANT: apache` and `_NODE_VERSION: v20`.
- phpstan variants use `.phpstan-allow-failure-rule`, so they follow
  `_PHPSTAN_ALLOW_FAILURE` / `_ALL_VALIDATE_ALLOW_FAILURE` like current phpstan.
- Nightwatch has all five variants. It is out of scope.
- The `deprecation - composer*` jobs only warn about deprecated variable names.
  Nothing to port.

### Rules

- `OPT_IN_TEST_CURRENT` defaults to `1`. Setting it to `0` turns off current
  `phpstan`, `phpunit` and `nightwatch` (`*opt-in-current-rule`). The lint jobs
  keep running.
- All other `OPT_IN_TEST_*` default to `0`.
- A variant is suppressed when its `CORE_*` value is blank. Max PHP is
  suppressed when `CORE_PHP_MIN == CORE_PHP_MAX` (`.check-max-php-version-rule`).
- `_AUTORUN_*` defaults to `none` for all variants, so each variant's
  `composer (…)` job is `when: manual, allow_failure: true`. Opting in adds a ▶
  button in CI. Locally, building a variant is the equivalent of pressing ▶.
- A failed composer job leaves no `COMPOSER_END_CODE`, and dependent jobs exit 1
  (`.check-composer-end-code`).

### Allow-failure

- Variables exist only for the validate jobs: `_ALL_VALIDATE_ALLOW_FAILURE`,
  `_COMPOSER_LINT_ALLOW_FAILURE`, `_PHPCS_ALLOW_FAILURE`,
  `_PHPSTAN_ALLOW_FAILURE`, `_ESLINT_ALLOW_FAILURE`,
  `_STYLELINT_ALLOW_FAILURE`, `_CSPELL_ALLOW_FAILURE`,
  `_TWIG_CS_FIXER_ALLOW_FAILURE`.
- There is **no** `_PHPUNIT_ALLOW_FAILURE` upstream, although this add-on reads
  one today.
- phpcs, phpstan (`.phpstan-base`), stylelint, eslint and cspell all have
  job-level `allow_failure: true`. Rules override it only when a variable is
  `"1"` or `"0"`. So by default CI shows their failures as warnings
  (`docs/info/customizations.md`: "Linting jobs are allowed to fail by
  default"). composer-lint has no job-level `allow_failure` and fails hard.
- Projects override per job in `.gitlab-ci.yml`, in either direction:
  ```yaml
  phpunit (previous minor):
    allow_failure: true
  ```
  Variants `extends: phpunit`, so an override on plain `phpunit:` reaches the
  previous minor and previous major variants, but not next minor, next major or
  max PHP, which set their own value. When a phpstan rule sets allow_failure
  (variable is `"1"` or `"0"`), the rule wins over a job-level key. These
  GitLab precedence details are inferred from GitLab's docs; pin them with
  tests.

### Next major extras

- `.amend-core-requirements-next-major` (phpstan and phpunit) runs `sed -i` on
  the project's `*.info.yml`, replacing `core_version_requirement` with
  `^$DRUPAL_NEXT_MAJOR` unless it already contains it.
- `.amend-dependents-core-compatibility-next-major` (phpunit only) does the
  same to the info.yml files of `_LENIENT_ALLOW_LIST` modules under the web
  root, when `_PHPUNIT_LENIENT_COMPATIBILITY == "1"` (default `1`).
- `.add-composer-drupal-lenient` installs `mglaman/composer-drupal-lenient`
  globally in **every** composer job when `_LENIENT_ALLOW_LIST` is set.
  `expand_composer_json.php` writes `extra.drupal-lenient.allowed-list`.

### How CI builds the codebase

1. The module root is the composer root.
2. `expand_composer_json.php` merges the module's `composer.json` with
   defaults: `drupal/core-recommended`, `core-dev` and `core-composer-scaffold`
   at `DRUPAL_CORE`, `minimum-stability` override, lenient list, patches.
3. `composer install` runs.
4. `symlink_project.php` symlinks each top-level module entry into
   `web/modules/custom/<name>` (`DRUPAL_PROJECT_FOLDER`).
5. phpstan runs from `DRUPAL_PROJECT_FOLDER` as
   `$COMPOSER_BIN_DIR/phpstan analyze . --autoload-file=$CI_PROJECT_DIR/vendor/autoload.php`.
   `drupal/core-dev` brings phpstan, `mglaman/phpstan-drupal`,
   `phpstan/extension-installer` and `phpstan-phpunit`.
6. phpunit defaults to `run-tests.sh` (`_PHPUNIT_CONCURRENT: 1`).

Core is installed from **source**: upstream work item #3572437 (templates
1.17.1). Drupal core issue #3067979 removes test files from Composer dist
packages, starting with main/12.x, so a dist install has no `KernelTestBase`
and no `core/tests/bootstrap.php`.

### Database

Each phpunit job gets a fresh database service container. `_TARGET_DB_TYPE`
defaults to `$MYSQL_PERCONA_MARIADB` = `mysql`, and the version to
`CORE_MYSQL_TEST_DEFAULT` = `8`. So CI's default is **MySQL 8**, although the
variable's description says MariaDB.
`SIMPLETEST_DB=mysql://drupaltestbot:drupaltestbotpw@database/mysql`.

### Drupal CMS

This is not a composer variant. It is one standalone job, `Drupal CMS`, whose
script comes from a remote include pinned in `main.yml` (currently
`drupal_cms/-/raw/2.2.10/site-templates.ci.yml`). It:
1. runs `composer create-project drupal/recommended-project`
2. adds the module as a path repository
3. requires the module and `$_DCMS_SITE_TEMPLATE_NAME:$_DCMS_SITE_TEMPLATE_VERSION`
   (defaults `drupal/drupal_cms_starter`, `@stable`)
4. runs `drush si` on SQLite
5. enables or installs the module, theme or recipe
6. runs `drush serve` and curls `/` and `/user/login`

### Templates ref

`gitlab-ci/template.gitlab-ci.yml` includes the templates with
`ref: $_GITLAB_TEMPLATES_REF` (default `default-ref`). Some projects pin a ref
in their `include:` instead.

## Background: this add-on and the image

- `ddev/ddev-webserver:v1.25.6` (both the base image and project `-built`
  images) ships `php8.2` to `php8.6` and `php-fpm8.2` to `php-fpm8.6`. Each has
  mysql, sqlite, gd, intl, xml and zip. The default is 8.4. There is **no
  `php8.1`**. The image also has `yq`, `jq`, `python3` and `git`. "One PHP per
  project" limits only what nginx/fpm serves; CLI work can call
  `php8.5 /usr/local/bin/composer …` directly. Detect `php${V}` at runtime;
  the set moves with DDEV releases.
- This user's DDEV uses Mutagen (`performance_mode: mutagen`). The project's
  `.ddev/mutagen/mutagen.yml` doesn't exclude `.ddev/`, and its symlink mode is
  `posix-raw`.
- Current state before this plan:
  - `commands/web/checks` reads only `${DDEV_APPROOT}/.gitlab-ci.yml`, with grep
    (`_ci_var`).
  - `cspell`, `eslint`, `parallel-lint` and `stylelint` read `./.gitlab-ci.yml`
    in the current directory only, each with its own grep. `checks` doesn't `cd`
    into its target, so its sub-commands read the file in the directory
    `ddev checks` was run from.
  - The grep approach misses the `value:` form, matches job-scoped variables
    first, mangles trailing comments, and can't see `$VAR` references or
    variables set in the GitLab UI.
  - `checks` treats every lint failure as ✗ unless an `_*_ALLOW_FAILURE`
    variable is set.
  - `phpunit` uses `mysql://db:db@db/db` (this user's site: MariaDB 11.8) and the
    plain phpunit binary.
  - `phpcompat` hard-codes `--runtime-set testVersion 8.2-`.
  - No command warns when local PHP, core or database differ from CI.

---

## Decisions

These were settled with the maintainer. Don't re-open them without asking.

**Approach.** Opt-in builds with an explicit command. `checks` runs only built
variants, so installing happens only on explicit request, extending the
`core-js-install` pattern. The first visible deliverable is report-only.

**Local site checks.** The standard checks keep using the site's own PHP, core
and database, but `checks` warns when they differ from CI. A fresh CI-style
"current" build can be requested instead (`--fresh-current`).

**Which `.gitlab-ci.yml`.** Walk up from the target (or the current directory)
to the first `.gitlab-ci.yml`, stopping at `${DDEV_APPROOT}`. Use that one file
only; never merge it with the root's.

**Build location.** A project-scoped Docker named volume mounted into the web
container, with tools to look inside, reset and clear it. Not a host-visible
`.ddev/` directory.

**Build tooling.** One `ddev variants` command with subcommands `list`,
`build [--force]`, `shell`, `copy`,
`clean [<variant>|--all|--everywhere|--everywhere --everything]` and `run`
(changed with the maintainer after Step 6: `--all` is this module's builds
only, `--everywhere` every module's). There is one build per module and variant; switching branches
rebuilds. `current` counts as a variant. Removing the add-on deletes the volume.

**A variant can't be built or run.**
- In `checks` it shows `-` with the reason (not built, stale, build failed,
  PHP binary missing) and doesn't affect the exit code.
- `ddev variants build` exits non-zero and marks the build failed.
- With `--fresh-current`, a failed build makes parallel-lint, phpstan and
  phpunit ✗.

**A variant runs and reports errors.** Mirror CI's allow_failure per job (see
the matrix), including job-level `allow_failure:` overrides in `.gitlab-ci.yml`.

**Lint defaults (option c).** Mirror CI: phpcs, phpstan, eslint, stylelint and
cspell default to ⚠. `--strict` turns only the template default into ✗
(option i). Explicit project settings (`_X_ALLOW_FAILURE: "1"`, job-level
`allow_failure: true`) still give ⚠, and variant results are unaffected. So
`--strict` equals today's behaviour. `_PHPUNIT_ALLOW_FAILURE` keeps working as a
deprecated alias.

**Running variants.** By default, `checks` runs every variant the active
`.gitlab-ci.yml` opts into that is built and fresh. `--no-variants` still lists
them as `-`. `--variants=a,b` also runs named built variants that aren't opted
in.

**Stale and missing builds.**
- One prompt before any checks run: `[R]ebuild and run (default) / [u]se stale /
  [s]kip`.
- Never-built opted-in variants appear in the same prompt, defaulting to No.
- Rebuilds happen after the site checks, so lint results come first.
- Results from stale builds are labelled `(stale build)`.
- Without a TTY, `prompt` behaves as `skip`.
- `-dev` builds go stale after `MODULE_DEVELOPER_DEV_BUILD_MAX_AGE` days
  (default 7, `0` = off). Builds pinned to released versions go stale only when
  their inputs change.
- `--fresh-current` builds without prompting.

**phpunit database for variants (option B).**
- Each variant gets its own database in the DDEV db container (e.g.
  `variant_next_minor`), created as root and dropped by `variants clean`.
- SQLite is used when the active `.gitlab-ci.yml` sets `_TARGET_DB_TYPE: sqlite`.
- A developer's `SIMPLETEST_DB` applies to site runs only, not to variants.

**Environment warnings** cover PHP, Drupal core and the database. They print
after the last check, just before the summary, in `ddev checks` only, and never
change the exit code.

**Core in builds.**
1. Composer installs dist.
2. Shallow-fetch the commit locked in `composer.lock`
   (`drupal/core` `source.reference`) with `git init` and
   `git fetch --depth 1 origin <sha>`. Fetching by commit matters for `-dev`
   branches, which can move between resolving and cloning.
3. Copy it into `web/core` with `rsync --ignore-existing`, so patched files are
   kept and the missing test files are added.

Known limits: patches to core test files don't apply, and a file a patch
deletes comes back.

**Composer lint (2026-12-10).** CI's `composer-lint` job is one line,
"Composer lint" (it was "PHP Lint"), run by a `ddev composer-lint` command:
`composer validate` on the generated `composer.json` (against a build only),
then on the module's own, then parallel-lint. Unlike CI, every step runs
even after one fails, so one run shows every problem.

**PHPUnit's test selection (2026-12-10).** `ddev phpunit` follows
`_PHPUNIT_TESTGROUPS`, `_PHPUNIT_CONCURRENT`, `_PHPUNIT_EXTRA` and
`_RUNTESTS_EXTRA` on the site and against builds. CI's two wrong-runner
checks are mirrored: the command exits 1 where CI's job does. A module's own
`phpunit.xml(.dist)` is used against a build only with
`_PHPUNIT_CONCURRENT: 0`, since run-tests.sh always passes core's config.
`_RUNTESTS_EXTRA`'s `--types`, `--suppress-deprecations` and
`--phpunit-configuration` are translated; `--module`, `--class`, `--file`,
`--directory` and test names aren't, with a note. CI's `--group` is left out
when the arguments choose the tests (`--group`, `--filter`, `--testsuite`,
a test file). `checks`' FunctionalJavascript "not run" line follows
`--types` but not the group: it is a `-` line, so overcounting is harmless.

**A "no" to building never-built variants (2026-12-10).** Remembered for a
week per module and variant, in the volume, so a module opted in only by
upstream's default (`OPT_IN_TEST_NEXT_MINOR: '1'` on `main` since 043117e3,
"in the lead-up to a new Minor release"; not yet in `default-ref`) isn't
asked on every run. Each run until the next ask has a note with the command
that builds it, and its `-` lines say the same. `--variants=<v>` asks anyway.

**PHP 8.1** is not added to the Dockerfile. Previous major reports "PHP 8.1 not
in image" until upstream moves `CORE_PREVIOUS_PHP_MIN` to 8.3.

## Settings

| Flag(s) | Variable | Default | Step |
|---|---|---|---|
| `--strict` / `--no-strict` | `MODULE_DEVELOPER_STRICT` | `0` | 2 |
| `--env-warnings` / `--no-env-warnings` | `MODULE_DEVELOPER_ENV_WARNINGS` | `1` | 5 |
| `--fresh-current` / `--no-fresh-current` | `MODULE_DEVELOPER_FRESH_CURRENT` | `0` | 8 |
| `--variants[=a,b]` / `--no-variants` | `MODULE_DEVELOPER_VARIANTS` | `1` | 9 |
| `--stale-builds=prompt\|rebuild\|use\|skip` | `MODULE_DEVELOPER_STALE_BUILDS` | `prompt` | 10 |
| (none) | `MODULE_DEVELOPER_DEV_BUILD_MAX_AGE` | `7` | 10 |
| (none) | `PHP_CLI_SERVER_WORKERS` (PHP's own) | `4` | 12 |

- A flag always beats its variable.
- Variables are set under `web_environment`: in `.ddev/config.yaml` for the
  team, `.ddev/config.local.yaml` for one developer and one project, or
  `~/.ddev/global_config.yaml` for one developer and all projects. Confirm that
  DDEV gitignores `config.local.yaml`.
- They take effect after `ddev restart`.
- Document every setting in the README.

---

## Steps

### Step 1: read the right `.gitlab-ci.yml`, with a proper YAML reader

**What.**
- Add to `module-developer/lib/init.sh`:
  - a lookup function that walks up from a starting path to the first
    `.gitlab-ci.yml`, stopping at `${DDEV_APPROOT}`; a file argument starts from
    its directory
  - `yq`-based readers for top-level `variables:` (scalar form and the
    `NAME: {value: …}` form, quoted values, trailing comments) and for job-level
    keys (a job's `allow_failure`, a job's `variables`)
- Switch `checks` (start from `TARGET`) and the grep copies in `cspell`,
  `eslint`, `parallel-lint` and `stylelint` (start from their path argument or
  the current directory) to the shared functions.
- Keep the existing `SKIP_*` and `_*_EXTRA` behaviour otherwise unchanged.

**Files.** `module-developer/lib/init.sh`,
`commands/web/{checks,cspell,eslint,parallel-lint,stylelint}`, README (note the
behaviour change), AGENTS.md (replace the "reads from the project root"
paragraph in the `checks` section).

**Ships.** A module's own CI settings are respected, including when
`ddev checks` runs from the project root.

**Verify first.**
- The image's `yq` is mikefarah v4.
- It parses files containing GitLab's `!reference [...]` tags and `include:`
  blocks without erroring.

**Tests.** New `tests/ci-yml-lookup.bats`:
- the module file beats the root file
- only the root file exists
- a subdirectory or a single-file target walks up to the module
- the walk stops at `${DDEV_APPROOT}`
- the `value:` form
- trailing comments
- a job-scoped variable doesn't win over a top-level one
- a file with `!reference` tags parses

Existing tests must still pass.

### Step 2: match CI's allow-failure defaults; add `--strict`

**What.** In `checks`:
- **Template defaults:** phpcs, phpstan, eslint, stylelint and cspell default to
  allow-failure. composer-lint (PHP Lint) stays a hard failure.
- **Precedence:** the per-tool variable; then `_ALL_VALIDATE_ALLOW_FAILURE`;
  then the job-level `allow_failure:` in the active `.gitlab-ci.yml`; then the
  template default.
- **phpunit:** job-level `allow_failure:` on `phpunit:`. `_PHPUNIT_ALLOW_FAILURE`
  still works and prints a deprecation notice pointing to the job-level form.
- **`--strict` / `--no-strict` / `MODULE_DEVELOPER_STRICT`:** only the template
  default becomes ✗.
- **Flag parser:** replace the "ignore any `--*`" branch with a small flag
  parser that later steps extend. Unknown flags should still be ignored, to
  stay compatible.

**Files.** `commands/web/checks`, README ("Warnings and allow_failure", plus a
changelog-style note that default exit codes change), AGENTS.md (the `checks`
section).

**Ships.** Exit codes match CI by default; `MODULE_DEVELOPER_STRICT=1` keeps
the old behaviour.

**Tests.** New `tests/checks-allow-failure.bats`. Shim tools exit 1; assert
⚠ or ✗ and the exit code for each precedence case:
- the template default
- the variable `"1"` and `"0"`
- the global variable
- a job-level key
- strict with and without explicit settings
- the deprecated alias

### Step 3: resolve upstream versions; builds volume; read-only `ddev variants list`

**What.**
- **Resolver:** new `module-developer/lib/ci-versions.sh`.
  - Resolve the templates ref as a push/MR pipeline does: a pinned
    `include: ref:`, else `default-ref`. `_GITLAB_TEMPLATES_REF` in the file is
    ignored, with a note (changed with the maintainer after implementation:
    upstream documents it as ignored outside manual/scheduled/triggered
    pipelines).
  - Download `hidden-variables.yml` and `variables.yml` for that ref.
  - Apply the project's overrides: top-level `CORE_*`, `_TARGET_PHP`,
    `_TARGET_DB_*`, `OPT_IN_*`, and job-level `DRUPAL_CORE` / `PHP_VERSION`
    under `composer (…)`.
  - Produce one row per variant: name, opted in, core constraint, PHP version,
    stability, and skip reason (blank `CORE_*`, max = min PHP, `php${V}`
    missing).
- **Cache:** downloads are cached in the volume with a TTL. When offline, use
  the cache and say so. With no cache either, show the variant as "unknown".
  `MODULE_DEVELOPER_TEMPLATES_BASE_URL` (test-only, may be `file://`) overrides
  the download base.
- **Volume:** add `.ddev/docker-compose.module-developer.yaml` declaring a
  project-scoped named volume mounted into web. In `web-build/Dockerfile`,
  create the mount point with ownership and permissions usable by the web user.
  Add a `removal_actions` entry in `install.yaml` that removes the volume.
- **`commands/web/variants`:** only `list` for now, printing the table with
  status "not built".

**Files.** New `module-developer/lib/ci-versions.sh`,
`commands/web/variants`, `.ddev/docker-compose.module-developer.yaml`
(installed as a project file), `web-build/Dockerfile`, `install.yaml`, README,
AGENTS.md (new commands and lib file, the volume, test-only URL override).

**Ships.** Developers can see what CI would run, against which versions.

**Verify first.**
- The variable DDEV gives compose files for the project name, for a
  project-scoped volume name.
- Ownership of a new named volume when the web user isn't root.
- Whether `ddev delete` leaves an add-on volume in place.

**Tests.** New `tests/ci-versions.bats` with fixture
`tests/testdata/upstream/{hidden-variables,variables}.yml`, covering:
- each opt-in
- `OPT_IN_TEST_CURRENT=0`
- a blank `CORE_*`
- max = min PHP
- job-level overrides
- a missing `php${V}` (PATH shim)
- offline with a cache
- offline without a cache
- a pinned `include: ref:`

### Step 4: `checks` reports opted-in variants; honours `OPT_IN_TEST_CURRENT=0`

**What.**
- For each opted-in variant, add `-` summary lines per job that exists for that
  variant, e.g. `- PHPStan (next minor · 11.5.x-dev · PHP 8.3) — not built`.
  Previous minor gets phpunit only. Show suppressed variants with their reason.
- `OPT_IN_TEST_CURRENT=0` skips the site phpstan and phpunit (`-`, "opted out
  of current"). Lint keeps running.
- None of this changes the exit code.

**Files.** `commands/web/checks`, README.

**Ships.** Report-only variant support.

**Tests.** New `tests/checks-variants.bats` using the step-3 fixtures: the
summary lines per variant, the opt-out, and an unchanged exit code.

### Step 5: environment-version warnings

**What.**
- **Comparisons:** compare local PHP (`php -r`), Drupal (`\Drupal::VERSION` via
  `${DDEV_APPROOT}/vendor/autoload.php`) and the database (`DDEV_DATABASE`, with
  a server-query fallback) against CI's `_TARGET_PHP`, `CORE_STABLE` and
  `_TARGET_DB_TYPE` / `_TARGET_DB_VERSION`.
  - **Core:** compare against the latest release matching the constraint where
    that is available offline; otherwise compare the major and minor version
    and say so.
  - **Database:** compare engine and major version. MariaDB and MySQL are a
    mismatch.
- **Output:** ⚠ lines printed after the last check, before the summary.
  `--env-warnings` / `--no-env-warnings` / `MODULE_DEVELOPER_ENV_WARNINGS`
  control them. The exit code is unchanged.
- **phpcompat:** take `testVersion` from the resolved minimum PHP, not `8.2-`.
- **Missing core tests:** `phpunit` and `checks` explain when
  `web/core/tests` is missing because core was installed from dist (Drupal 12+),
  instead of the generic "bootstrap not installed".

**Files.** `commands/web/{checks,phpcompat,phpunit}`,
`module-developer/lib/ci-versions.sh`, README.

**Ships.** Developers know when local results may differ from CI.

**Verify first.** The `DDEV_DATABASE` format inside the web container.

**Tests.** New `tests/env-warnings.bats` with a shim `php` and a fake
`DDEV_DATABASE`:
- match and mismatch for each of the three comparisons
- both flags and the variable, with the flag winning
- warnings positioned before the summary
- the phpcompat `testVersion`
- the missing-core-tests message

### Step 6: build machinery: `ddev variants build | clean | shell | copy`

**What.** New `module-developer/lib/variants.sh`, building into
`<volume>/<module>/<variant>/`:
1. Copy the module's `composer.json` (or `{}` when there is none), plus its
   `_COMPOSER_PATCHES_FILE` when set.
2. Download `expand_composer_json.php` and `symlink_project.php` from the
   resolved ref.
3. Run them with `DRUPAL_CORE`, `IGNORE_PROJECT_DRUPAL_CORE_VERSION=1`,
   `MINIMUM_STABILITY_OVERRIDE`, `_LENIENT_ALLOW_LIST` and `_WEB_ROOT=web`.
4. When the lenient list is set, add the Lenient plugin the way CI does.
5. Run `php${V} /usr/local/bin/composer install`. Override
   `preferred-install` to dist for the install step only.
6. Shallow-fetch the locked `drupal/core` commit and
   `rsync --ignore-existing` it into `web/core`.
7. Create **relative** symlinks from `web/modules/custom/<name>/<entry>` back to
   the live module source.
8. Write a stamp: input hash (module `composer.json`, patches file, resolved
   core, PHP, stability, lenient list, templates ref, hash of
   `expand_composer_json.php`), build time, installed core version, status.

Subcommands:
- **`build <variant> [--force]`:** failure exits non-zero and records the
  status `failed`.
- **`clean <variant> | --all | --everywhere | --everywhere --everything`:**
  `--all` removes this module's builds, `--everywhere` every module's builds,
  and `--everything` empties the whole volume, including the upstream cache.
- **`shell <variant>`:** opens a shell in the build.
- **`copy <variant> <path>`:** copies into a gitignored folder in the project,
  e.g. `.ddev/module-developer/variant-copies/`, which the command creates with
  its own `.gitignore`.
- **`list`:** shows status (fresh, stale with the reason, failed), size, age and
  installed core.

Builds are always explicit. Nothing else calls `build` yet.

**Files.** New `module-developer/lib/variants.sh`, `commands/web/variants`,
`install.yaml`, README (a new "Variants" section), AGENTS.md (document that
building on explicit request is the intended exception to "No per-start
installation", like `core-js-install`).

**Ships.** A variant codebase can be built and inspected by hand.

**Verify first.**
- `git fetch --depth 1 origin <sha>` works against `github.com/drupal/core`.
  The fallback for released versions is `--branch <tag>`.
- Composer inside the build uses DDEV's global Composer cache.

**Tests.** New `tests/variants-build.bats`. Use a shim `composer` that writes a
fake `vendor/`, `web/core` and `composer.lock`, and a shim `git`. Cover:
- the environment and arguments passed
- the PHP binary chosen
- stamp contents
- going stale when `composer.json` changes
- a failed build
- each clean scope
- `copy` output and its `.gitignore`
- relative symlinks

Add a nightly real build of `current` (tag `release`).

### Step 7: point parallel-lint, phpstan and phpunit at a build; `ddev variants run`

**What.**
- `MODULE_DEVELOPER_DRUPAL_ROOT` (default `${DDEV_APPROOT}`) and
  `MODULE_DEVELOPER_PHP` are read by `parallel-lint`, `phpstan` and `phpunit`.
- With the root set to a build, a command:
  - runs from the module's folder inside the build
  - uses the build's `vendor/bin` tool, run with the given PHP
  - passes `--autoload-file=<build>/vendor/autoload.php` (phpstan)
  - skips the project-root config shortcut, the global mglaman injection and
    the site-extension neutralising
  - uses the build's bootstrap and phpunit config logic (phpunit)
- Translate the target path into the build's symlinked module folder (in
  `init.sh`).
- **`ddev variants run <variant> <tool> [args]`:** sets these for you.

**Files.** `commands/web/{parallel-lint,phpstan,phpunit,variants}`,
`module-developer/lib/init.sh`, README.

**Ships.** Any of the three tools can be run against a build by hand.

**Tests.** Extend `tests/binary-precedence.bats` and
`tests/host-path-args.bats` with shims inside a fake build root. Assert the
working directory, binary, autoload path, PHP binary and translated path.

### Step 8: `--fresh-current`

**What.**
- With `--fresh-current` (or `MODULE_DEVELOPER_FRESH_CURRENT=1`; undo it with
  `--no-fresh-current`), `checks` builds `current` if it's missing or stale,
  without prompting.
- parallel-lint (on CI's PHP), phpstan and phpunit then run against the build.
  The other checks stay on the site.
- A failed build gives ✗ for those three.
- Environment warnings for those three are left out, because they now match CI.

**Files.** `commands/web/checks`, README.

**Ships.** A run that matches CI's current pipeline for the version-sensitive
checks.

**Tests.** Extend `tests/checks-variants.bats` with the build shim: the build is
triggered when needed, results are routed to the build, a failed build gives ✗,
and flag/variable precedence.

**Manual check before merging.** Compare one real module's
`ddev checks --fresh-current` against its actual pipeline.

### Step 9: variant phpstan in `checks`; `--variants[=list]`

**What.**
- Run phpstan for opted-in variants that are built and fresh: max PHP, next
  minor, next major, and previous major when its PHP binary exists. Use the
  step-2 phpstan allow-failure precedence.
- **Next major:** apply CI's core-requirement rewrite at run time. In the build,
  replace each `*.info.yml` symlink with a patched copy, run, then restore the
  symlinks in a trap on every exit path. Never modify the developer's source.
- **Flags:** `--variants` / `--no-variants` / `MODULE_DEVELOPER_VARIANTS`.
  `--variants=a,b` runs named built variants even if they aren't opted in.

**Files.** `commands/web/checks`, `module-developer/lib/variants.sh`, README.

**Ships.** CI's variant phpstan jobs run locally.

**Tests.** Extend `tests/checks-variants.bats`:
- which variants run
- the flags and their list form
- allow-failure mapping
- next major: info.yml copies are patched, the source is unchanged, and
  symlinks are restored even when phpstan fails

### Step 10: stale-build and missing-build prompt; age limit

**What.**
- **Prompt:** one prompt before any checks, listing stale and never-built
  opted-in variants with reasons: `[R]ebuild and run (default) / [u]se stale /
  [s]kip`. Never-built variants default to No.
- **Timing:** rebuilds run after the site checks.
- **Labelling:** stale results are labelled `(stale build)`.
- **Settings:** `--stale-builds=` and `MODULE_DEVELOPER_STALE_BUILDS`. Without a
  TTY, `prompt` acts as `skip`.
- **Age limit:** `-dev` builds older than `MODULE_DEVELOPER_DEV_BUILD_MAX_AGE`
  days are stale.

**Files.** `commands/web/checks`, `module-developer/lib/variants.sh`, README.

**Ships.** Nobody silently checks against an outdated build.

**Verify first.** Whether DDEV custom web commands get a TTY when run from an
interactive terminal. If they don't, report back before choosing a workaround.

**Tests.** Use a pseudo-TTY via `script -q` for each answer, plus:
- the non-TTY default
- a backdated stamp past the age limit
- age limit `0`
- flag/variable precedence

### Step 11: variant phpunit (Unit and Kernel)

**What.**
- Run phpunit for opted-in built variants, including previous minor. Use CI's
  per-job allow-failure, including job-level overrides.
- **Database:** create a per-variant database
  (`CREATE DATABASE IF NOT EXISTS variant_<name>` as root on the `db` host).
  `variants clean` drops it. Use SQLite when `_TARGET_DB_TYPE: sqlite`. Ignore
  the developer's `SIMPLETEST_DB` for variants.
- **Next major:** add the dependency rewrite for `_LENIENT_ALLOW_LIST` modules
  inside the build when `_PHPUNIT_LENIENT_COMPATIBILITY == "1"`.
- **Functional suites:** excluded and reported. Done early, after the
  Smart Date comparison (2026-12-09): phpunit's build branch runs only
  `tests/src/Unit` and `tests/src/Kernel` and prints how many other test
  classes it left out; `checks --fresh-current` records them as one `-`
  line. This step reuses that for the variant phpunit lines.

**Files.** `commands/web/{checks,phpunit}`, `module-developer/lib/variants.sh`,
README.

**Ships.** CI's variant test jobs run locally, apart from browser tests.

**Verify first.** Root database access from the web container in DDEV.

**Tests.**
- Shim-level: the database URL per variant, SQLite selection, `clean` dropping
  the database, the allow-failure table, the dependency rewrite scope.
- Nightly: real Unit and Kernel runs on the clean and dirty fixtures.

### Step 12: variant Functional tests

**What.**
- Serve the build's docroot from the web container for the length of a
  phpunit run: `php${V} -S 0.0.0.0:<free port>` through `.ht.router.php`,
  with `PHP_CLI_SERVER_WORKERS`, so it runs on the variant's PHP. Bind to
  `0.0.0.0`, not `127.0.0.1`, so other containers can reach it.
- Set `SIMPLETEST_BASE_URL=http://web:<port>` (the web container's name on
  DDEV's network, which the Selenium container can resolve) and
  `BROWSERTEST_OUTPUT_DIRECTORY` for the run.
- Kill the server in a trap on every exit path.
- **FunctionalJavascript, through Selenium.** When the project has DDEV's
  Selenium add-on (`ddev/ddev-selenium-standalone-chrome`: a
  `selenium-chrome` service, and `MINK_DRIVER_ARGS_WEBDRIVER` pointing at
  `http://selenium-chrome:4444/wd/hub` in the web container), keep its
  `MINK_DRIVER_ARGS_WEBDRIVER` and run FunctionalJavascript too. The browser
  then loads `http://web:<port>`. Without the add-on, they stay excluded,
  and the not-run line says how to add it.
- Stop excluding Functional (and, with Selenium, FunctionalJavascript)
  directories in `_md_build_tests`, and change the not-run line to name only
  what still can't run.
- **Documentation.** TROUBLESHOOTING.md's "Functional tests don't run
  against a build" becomes how to add Selenium for FunctionalJavascript, with
  what the run sets and how to check that the container can reach the
  server (`curl http://web:<port>` from `ddev exec`).

**Files.** `commands/web/{phpunit,checks}`, `module-developer/lib/variants.sh`,
README, TROUBLESHOOTING.md.

**Ships.** Unit, Kernel and Functional coverage for variants, and
FunctionalJavascript where Selenium is installed.

**Verify first.**
- Drupal Functional tests are stable on the built-in server with workers.
- The Selenium container reaches `http://web:<port>` (DDEV puts both on the
  project's network; check the container name and any firewalling).
- Which `MINK_DRIVER_ARGS_WEBDRIVER` CI uses, so local runs match its
  browser options.

**Tests.** Shim tests that the server starts on the right PHP and port, that
the variables are set, that FunctionalJavascript is included only with the
Selenium service, and that the server is always cleaned up. Nightly: one
Functional fixture against a real build; FunctionalJavascript manually, with
Selenium (e.g. Smart Date in `drupal_cms_dev`).

### Step 13: the Drupal CMS job

**What.**
- A separate build type, `ddev variants build drupal-cms`, mirroring
  `site-templates.ci.yml`.
- Read the drupal_cms ref from the remote include in the resolved `main.yml`,
  so it tracks upstream.
- Honour `_DCMS_SITE_TEMPLATE_NAME` / `_DCMS_SITE_TEMPLATE_VERSION`.
- Use the default (`_TARGET_PHP`) PHP.
- Show it in `checks` as one `Drupal CMS` line when `OPT_IN_TEST_DRUPAL_CMS=1`.

**Files.** `module-developer/lib/variants.sh`, `commands/web/{variants,checks}`,
README.

**Ships.** The remaining practical opt-in.

**Tests.** A shim test for the command sequence. Nightly: one real run.

**Verified (2026-12-09).** `default-ref` is the tag at 36d594cc. main.yml
includes `drupal_cms/-/raw/2.2.10/site-templates.ci.yml`. Its `Drupal CMS:`
job: `stage: build`, no `needs`, no `image` (the default
`php-$PHP_VERSION`, so `_TARGET_PHP`), no `allow_failure:` key, rules
`OPT_IN_TEST_DRUPAL_CMS != "1"` → never, `.autorun-drupal-cms-rule`
(`_AUTORUN_DRUPAL_CMS`, default `none`; `REGEX_ALL /^all$/`, `REGEX_PUSH
/^push/`, `REGEX_MR /mr$/`, `REGEX_SCHEDULE /schedule$/`) → `when: always`,
else `.make-job-manual` (`when: manual, allow_failure: true`); variables
`SITE_TEMPLATE: $_DCMS_SITE_TEMPLATE_NAME` (default
`drupal/drupal_cms_starter`) and `SITE_TEMPLATE_VERSION:
$_DCMS_SITE_TEMPLATE_VERSION` (default `@stable`); no `SKIP_*`, no `CORE_*`
check. site-templates.ci.yml @ 2.2.10 (sha256 `7938a168…`): `test -f
composer.json`; `mv ./* $PACKAGE_DIR` (dotfiles stay); `composer
create-project drupal/recommended-project drupal --no-install`;
`PACKAGE_NAME` from `composer config name`, `EXTENSION_NAME` its basename;
`composer repository add $EXTENSION_NAME path $PACKAGE_DIR`; `composer require
--no-install "$PACKAGE_NAME:@dev" "$SITE_TEMPLATE:${SITE_TEMPLATE_VERSION:-@stable}"
drush/drush`; `composer remove --no-update drupal/core-recipe-unpack`;
`composer install`; `drush site:install --db-url=sqlite://localhost/db.sqlite
--yes ../recipes/<template basename>`; `pm:enable` / `theme:install` /
`recipe ../recipes/<name>` by `composer config type`; `drush serve 8888 &`,
`sleep 2`, `curl --silent --output /dev/null --location --fail` for each of
`${PAGES:-"/" "/user/login"}`. The image's Composer (2.11.4) has `repository
add`. `drush serve` runs `<config php, default "php"> -S` as a child, and
plain `php` in the web container is the project's, not CI's. MR 254's
pipelines have no `Drupal CMS` job (Smart Date doesn't opt in).

**Decisions (maintainer, 2026-12-09).**
- The build is the composer steps; each run (checks line, `ddev variants
  run drupal-cms`) resets `sites/default`, installs on SQLite, enables the
  live module (linked, as in other builds), serves and curls. A lock
  serialises runs on one build.
- The steps are mirrored as read at 2.2.10. main.yml is downloaded for the
  drupal_cms ref, and that site-templates.ci.yml is fetched (cached, offline
  fallback); a sha256 other than 2.2.10's adds a note to the build and the
  checks line, and doesn't make the build stale.
- A failure in a composer step counts as the job's result (⚠/✗ by its
  allow_failure); preflight refusals stay `-`. (A change to "A variant
  can't be built or run", for drupal-cms only.)
- allow_failure as a merge-request pipeline sees it: `_AUTORUN_DRUPAL_CMS`
  `none`, `push`, `push-and-schedule` → manual → ⚠; `push-and-mr`, `all` →
  the `Drupal CMS:` job's `allow_failure:`, else ✗. `--strict` doesn't
  apply.
- A drupal-cms build always ages by `MODULE_DEVELOPER_DEV_BUILD_MAX_AGE`
  (CI resolves the latest recommended-project and template every time).
- `drush serve 127.0.0.1:<random port>` with `php${V}` first on PATH, curled
  once it answers (up to 30s), in its own process group killed on every
  exit path, with a watchdog for SIGKILL.
- In `checks`: last, after the variant PHPUnit lines, gated like variant
  PHPUnit, in the Step 10 prompt, and a variant for `--variants=`,
  `--no-variants` and `MODULE_DEVELOPER_VARIANTS`.
- Every `ddev variants` subcommand takes `drupal-cms` (`run drupal-cms`
  without a tool).
- Manual check: compared with the job script, not a pipeline; opted in with
  `--variants=drupal-cms`.
- A failed drupal-cms build (in a composer step) keeps counting while its
  inputs are unchanged; once they change, or it ages, it reads as stale
  (`the last build failed; …`) and the prompt offers it: rebuild rebuilds,
  use reports the recorded failure, skip gives `-`, and
  `--stale-builds=rebuild` rebuilds it.

---

## Testing tiers

1. **Every push, no network:** resolver and `checks` logic against fixture
   upstream files (`MODULE_DEVELOPER_TEMPLATES_BASE_URL=file://…`). Tools,
   `composer` and `git` are replaced with PATH shims via the `make_shim` helper
   in `tests/helpers.bash`.
2. **Every push:** build logic and cleanup using shims, checked through stamp
   files and volume contents.
3. **Nightly only:** real builds and real phpstan/phpunit runs, tagged
   `release`. `.github/workflows/tests.yml` already runs `release`-tagged tests
   only on the schedule. Cache Composer's directory between runs.

Run tests with:

```bash
git submodule update --init
./tests/bats/bin/bats ./tests
```

## Later: investigate, not scheduled


- `run-tests.sh` (CI's default) versus the plain phpunit binary. Builds run run-tests.sh since 2026-12-11 (Progress); what follows still applies to the site. Since the
  Smart Date comparison (2026-12-09), phpunit uses core's `phpunit.xml.dist`
  and `run-tests.sh`'s deprecation flags, which made the local results
  match CI's for current, max PHP, previous minor, next minor and next
  major. Still different: `run-tests.sh` discovers tests itself, and on
  Drupal 10 refuses a class without an `@group` annotation
  (`MissingGroupException`, which stops the whole run); it runs one process
  per class and reports per class; its exit codes differ (2 for errors).
- A MySQL 8 sidecar for exact database parity. Decided 2026-12-11 (Progress): docs only.
- **Browser tests need memory.** On a 4 GB Docker VM with three DDEV
  projects up, two FunctionalJavascript runs at once got the Selenium
  container OOM-killed (`tab crashed`, then `Could not open connection`), and
  three at once took 27 minutes instead of 70 seconds. Functional runs were
  unaffected, and the runs never conflicted otherwise (separate table
  prefixes, ports and `sites/simpletest/<id>`). `checks` runs builds one
  after another; `checks` and `ddev variants run` at once don't. A
  TROUBLESHOOTING entry, or a hint when Selenium stops answering mid-run,
  could help. Found in Step 12. A TROUBLESHOOTING entry exists since
  2026-12-10, and the hint since 2026-12-11 (Progress).
- **Test sites left in a build's database.** A browser test that errors
  doesn't drop its site: Smart Date's next major run left 11 sets of ~34
  `test<id>` tables (its 11 errored FunctionalJavascript tests), and a
  killed run leaves its tables and `sites/simpletest/<id>` directories too.
  CI throws its database container away; here they accumulate until
  `ddev variants clean` drops the database. They don't affect later runs
  (each test has a random prefix; verified). run-tests.sh has `--clean` for
  this; dropping them at the start of a run would be unsafe while another
  run uses the build. A run that is SIGKILLed also leaves
  `.module-developer/php-server-XXXXXX.log` (the server itself is stopped by
  `--pdeathsig`). Found in Step 12. Documented in docs/ci-differences.md
  (2026-12-10).
- Two runs against the same build at once share
  `sites/simpletest/browser_output`, which each run empties when it starts.
  Found in Step 12. Documented in docs/variants.md (2026-12-10).
- CI's phpunit job runs as `www-data` through `sudo -u www-data -H -E`, with
  the project `chown`ed to it; local runs and the build's server run as the
  web user. Found in Step 12. Kept, documented (2026-12-11, Progress).
- Previous major's PHP 8.1, expected to resolve itself when upstream moves to
  Drupal 12.
- Nightwatch variants. Documented in docs/ci-differences.md (2026-12-10).
- `ddev parallel-lint` lints `php,module,install,theme,inc,profile`; CI's
  `DRUPAL_PHP_FILE_TYPES` (`hidden-variables.yml`) is
  `engine,inc,info,install,module,php,profile,test,theme`, so `.engine`,
  `.info` and `.test` files are skipped locally. Found in Step 7 and kept
  as is, for site and build runs alike, at the maintainer's choice. CI also
  passes `--exclude $_WEB_ROOT` and `--no-progress`.
- The "preceding checks failed" gate before PHPUnit has no CI
  counterpart: CI's `phpunit` job has `needs: [composer]`, so it runs
  whatever the validate jobs do. Kept for site and `--fresh-current` runs
  alike, at the maintainer's choice (Step 8). The Drupal CMS line takes it
  too (Step 13); CI's `Drupal CMS` job (`stage: build`) needs nothing.
- Drupal CMS: `PAGES` is split on whitespace, as CI's unquoted
  `for page in ${PAGES:-…}` splits it; CI's shell would also glob-expand
  each word (a page such as `/*` would match files in its working
  directory), which isn't done here. Found in Step 13.
- Drupal CMS: Composer's `repository add … path` links the package with an
  absolute path to the package directory in the build, as CI's does; the
  build can't be copied elsewhere. Found in Step 13. Documented in
  docs/variants.md (2026-12-10).
- Drupal CMS: the run waits until `drush serve` answers (up to 30s) where CI
  sleeps 2 seconds; a slow server fails in CI and passes here. Found in
  Step 13.
- `checks` reads `SKIP_*` and allow_failure from the target's
  `.gitlab-ci.yml`, while `--fresh-current` builds from the module root's
  (as `ddev variants build` and the tools do). They differ only when a
  subdirectory of the module has its own `.gitlab-ci.yml`. Found in Step 8.
  Documented in docs/ci-differences.md (2026-12-10).
