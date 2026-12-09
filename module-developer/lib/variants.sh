#!/usr/bin/env bash
#ddev-generated
# shellcheck disable=SC2034  # MDV_* state is read by the commands that source this file.

# Build Drupal GitLab CI variant codebases in the module-developer volume, the
# way the templates' `composer` jobs build them, and report on them.
#
# Sourced by commands after init.sh and ci-versions.sh, and after
# ddev_module_developer_ci_versions_load:
#
#   # shellcheck source=../../module-developer/lib/variants.sh
#   source "${DDEV_MODULE_DEVELOPER_DIR}/lib/variants.sh"
#
# Layout of the volume (DDEV_MODULE_DEVELOPER_DATA_DIR):
#
#   cache/upstream/<repo>@<ref>/        upstream files (ci-versions.sh)
#   <module>/<variant>/                 one build: CI's $CI_PROJECT_DIR
#   <module>/<variant>/.module-developer/
#       stamp.json                      inputs, status, installed core
#       build.log                       output of the last build
#       composer-home/                  the build's own COMPOSER_HOME
#   <module>/.<variant>.lock            held while building
#
# `clean <variant>` and `clean --all` touch only the current module's
# builds; `clean --everywhere` every module's; `--everything` the whole
# volume.
#
# <module> is the PROJECT_NAME CI derives. A module named "cache" is safe:
# its builds are cache/<variant>/, beside cache/upstream/.
#
# What a build does mirrors `.composer-base` in includes/include.drupalci.main.yml
# at the default-ref tag, commit 36d594cc8b6f87c47685cbcdd5e5629b07c795ab
# (December 2026), with these local differences:
#   - The module's files aren't copied into the build root. Each top-level
#     entry is a relative symlink back to the live source, except the paths
#     Composer writes to there (_MDV_ROOT_COPIES), which are copied, and
#     vendor/, which is never brought over. So composer.json's autoload,
#     patch and path-repository paths resolve as they do in CI, and Composer
#     never writes into the developer's source.
#   - symlink_project.php runs from the live module directory (it links from
#     its working directory), then its absolute links are made relative.
#   - Composer gets its own COMPOSER_HOME per build, so CI's
#     `composer global require mglaman/composer-drupal-lenient` neither needs
#     a writable global home nor affects the site's Composer.
#   - `composer install` runs with --prefer-dist, then the drupal/core commit
#     in composer.lock is shallow-fetched and added with
#     `rsync --ignore-existing` (patched files are kept; the test files dist
#     packages leave out are added).

: "${DDEV_MODULE_DEVELOPER_DATA_DIR:=/var/lib/module-developer}"

# Top-level module entries that are copied into the build root instead of
# linked, because Composer writes to them there: composer.json (expanded) and
# composer.lock, the core scaffold's [project-root] files, and the
# installer-paths roots outside the web root that expand_composer_json.php
# sets up (recipes/{$name}, drush/{$name}).
_MDV_ROOT_COPIES=(composer.lock .editorconfig .gitattributes recipes drush)

# Entries symlink_project.php never links (upstream's own list), plus vendor/.
_MDV_ROOT_SKIP=(.git .idea build.env get-file-via-curl.sh vendor)

# ---------------------------------------------------------------------------
# The module
# ---------------------------------------------------------------------------

# Print the module root for a path: its git repository's top level when that
# is below ${DDEV_APPROOT} (CI builds the repository), else the outermost
# directory between the path and ${DDEV_APPROOT} with a top-level *.info.yml or
# recipe.yml. Returns 1 when there is none.
#
# Usage: ddev_module_developer_variants_module_root [<path>]
ddev_module_developer_variants_module_root() {
  local start="${1:-.}" dir root top d found=""
  [ -d "${start}" ] || start="$(dirname "${start}")"
  dir="$(cd "${start}" 2>/dev/null && pwd -P)" || return 1
  root="$(cd "${DDEV_APPROOT}" 2>/dev/null && pwd -P)" || return 1
  case "${dir}/" in
    "${root}/"?*) ;;
    *) return 1 ;;
  esac

  top="$(git -C "${dir}" rev-parse --show-toplevel 2>/dev/null)"
  case "${top}/" in
    "${root}/"?*) printf '%s\n' "${top}"; return 0 ;;
  esac

  d="${dir}"
  while [ "${d}" != "${root}" ]; do
    if [ -f "${d}/recipe.yml" ] || compgen -G "${d}/*.info.yml" >/dev/null; then
      found="${d}"
    fi
    d="${d%/*}"
  done
  [ -n "${found}" ] || return 1
  printf '%s\n' "${found}"
}

# Set MDV_PROJECT_NAME, MDV_PROJECT_TYPE, MDV_WEB_ROOT and MDV_PROJECT_FOLDER
# (relative to the build root) for a module root, as
# `.create-environment-variables` does: PROJECT_NAME / PROJECT_TYPE from the
# CI variables, else recipe.yml, else the only top-level *.info.yml, else the
# shortest *.info.yml name; the type from that info file; the directory name
# (less a fork's "-<number>") as CI_PROJECT_NAME.
#
# Usage: ddev_module_developer_variants_project <module root>
ddev_module_developer_variants_project() {
  local root="$1" name type web info base projects recipes
  local -a files
  name="$(ddev_module_developer_ci_versions_var "" PROJECT_NAME)"
  type="$(ddev_module_developer_ci_versions_var "" PROJECT_TYPE)"
  web="$(ddev_module_developer_ci_versions_var "" _WEB_ROOT)"
  [ -n "${web}" ] || web="web"

  if [ -z "${type}" ] && [ -f "${root}/recipe.yml" ]; then
    type="recipe"
  elif [ -z "${name}" ] && [ "${type}" != "recipe" ]; then
    mapfile -t files < <(cd "${root}" && compgen -G '*.info.yml')
    if [ "${#files[@]}" -eq 1 ]; then
      name="${files[0]%%.*}"
    else
      name="$(cd "${root}" && find . -name '*.info.yml' -not -path './vendor/*' -not -path "./${web}/*" 2>/dev/null \
        | rev | cut -d/ -f1 | rev | awk '{print length($0)"."$0}' | sort -g -k1,1 | head -1 | cut -d. -f2)"
    fi
  fi
  if [ -z "${name}" ]; then
    base="${root##*/}"
    [[ "${base}" =~ ^(.+)-[0-9]+$ ]] && base="${BASH_REMATCH[1]}"
    name="${base}"
  elif [ -z "${type}" ]; then
    info="$(cd "${root}" && find . -name "${name}.info.yml" 2>/dev/null | head -1)"
    if [ -n "${info}" ]; then
      type="$(sed -n -e 's/^[[:space:]]*type[[:space:]]*:[[:space:]]*//ip' "${root}/${info}" | head -1 \
        | tr '[:upper:]' '[:lower:]' | tr -d "'\"\r\n" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
    fi
  fi
  [ -n "${type}" ] || type="module"

  if [ "${type}" = "recipe" ]; then
    recipes="$(ddev_module_developer_ci_versions_var "" DRUPAL_RECIPES_PATH)"
    MDV_PROJECT_FOLDER="${recipes:-recipes}/${name}"
  else
    projects="$(ddev_module_developer_ci_versions_var "" DRUPAL_PROJECTS_PATH)"
    MDV_PROJECT_FOLDER="${web}/${projects:-${type}s/custom}/${name}"
  fi
  MDV_PROJECT_NAME="${name}"
  MDV_PROJECT_TYPE="${type}"
  MDV_WEB_ROOT="${web}"
}

# Print the build directory for a variant of the module last passed to
# ddev_module_developer_variants_project.
ddev_module_developer_variant_dir() {
  printf '%s/%s/%s' "${DDEV_MODULE_DEVELOPER_DATA_DIR}" "${MDV_PROJECT_NAME}" "$1"
}

# Return 0 when <name> is a variant name.
ddev_module_developer_is_variant() {
  local v
  for v in "${DDEV_MODULE_DEVELOPER_VARIANTS[@]}"; do
    [ "${v}" = "$1" ] && return 0
  done
  return 1
}

# Set MDV_ROW_OPTED / _CORE / _PHP / _STABILITY / _REASON for <variant> from
# ddev_module_developer_ci_versions_rows.
_mdv_row() {
  local name job opted core php stability reason
  while IFS=$'\t' read -r name job opted core php stability reason; do
    if [ "${name}" = "$1" ]; then
      MDV_ROW_OPTED="${opted}"
      MDV_ROW_CORE="${core}"
      MDV_ROW_PHP="${php}"
      MDV_ROW_STABILITY="${stability}"
      MDV_ROW_REASON="${reason}"
      return 0
    fi
  done < <(ddev_module_developer_ci_versions_rows)
  return 1
}

# Print a path relative to a directory, without resolving symlinks.
_mdv_relpath() {
  realpath -s -m --relative-to="$2" "$1"
}

_mdv_sha() {
  if [ -f "$1" ]; then sha256sum "$1" | cut -d' ' -f1; else printf 'none'; fi
}

# _LENIENT_ALLOW_LIST / _COMPOSER_PATCHES_FILE for <variant>, falling back to
# the deprecated names as `.create-environment-variables` does.
_mdv_lenient() {
  local v
  v="$(ddev_module_developer_ci_versions_var "$1" _LENIENT_ALLOW_LIST)"
  [ -n "${v}" ] || v="$(ddev_module_developer_ci_versions_var "$1" LENIENT_ALLOW_LIST)"
  printf '%s' "${v}"
}
_mdv_patches_file() {
  local v
  v="$(ddev_module_developer_ci_versions_var "$1" _COMPOSER_PATCHES_FILE)"
  [ -n "${v}" ] || v="$(ddev_module_developer_ci_versions_var "$1" COMPOSER_PATCHES_FILE)"
  printf '%s' "${v}"
}

# Print the hash input for the patches file as expand_composer_json.php finds
# it: <file>, else .gitlab-ci/<file>, else a URL as given.
_mdv_patches_input() {
  local root="$1" file="$2"
  if [ -z "${file}" ]; then printf ''
  elif [ -f "${root}/${file}" ]; then _mdv_sha "${root}/${file}"
  elif [ -f "${root}/.gitlab-ci/${file}" ]; then _mdv_sha "${root}/.gitlab-ci/${file}"
  else printf 'url-or-missing:%s' "${file}"
  fi
}

# ---------------------------------------------------------------------------
# Inputs and status
# ---------------------------------------------------------------------------

# Print the build inputs for <variant> of the module at <root> as a JSON
# object. A build whose stamp has different inputs is stale. The script
# hashes come from DDEV_MODULE_DEVELOPER_SCRIPTS_DIR (blank when unknown, and
# then not compared).
#
# Usage: _mdv_inputs <root> <variant>
_mdv_inputs() {
  local root="$1" variant="$2" scripts="${DDEV_MODULE_DEVELOPER_SCRIPTS_DIR:-}" expand="" symlink=""
  if [ -n "${scripts}" ]; then
    expand="$(_mdv_sha "${scripts}/expand_composer_json.php")"
    symlink="$(_mdv_sha "${scripts}/symlink_project.php")"
  fi
  jq -n -c \
    --arg source "${root#"${DDEV_APPROOT}"/}" \
    --arg composer_json "$(_mdv_sha "${root}/composer.json")" \
    --arg composer_lock "$(_mdv_sha "${root}/composer.lock")" \
    --arg patches "$(_mdv_patches_input "${root}" "$(_mdv_patches_file "${variant}")")" \
    --arg core "$(ddev_module_developer_ci_versions_var "${variant}" DRUPAL_CORE)" \
    --arg php "$(ddev_module_developer_ci_versions_var "${variant}" PHP_VERSION)" \
    --arg stability "$(ddev_module_developer_ci_versions_var "${variant}" MINIMUM_STABILITY_OVERRIDE)" \
    --arg lenient "$(_mdv_lenient "${variant}")" \
    --arg composer_extra "$(ddev_module_developer_ci_versions_var "${variant}" COMPOSER_EXTRA)" \
    --arg web_root "${MDV_WEB_ROOT}" \
    --arg project_folder "${MDV_PROJECT_FOLDER}" \
    --arg templates "${DDEV_MODULE_DEVELOPER_TEMPLATES_REPO}@${DDEV_MODULE_DEVELOPER_TEMPLATES_REF}" \
    --arg expand_script "${expand}" \
    --arg symlink_script "${symlink}" \
    '$ARGS.named'
}

# Print why a build with <old> inputs is stale against <new> inputs, as a
# "; "-separated list, or nothing when it isn't.
_mdv_stale_reasons() {
  local old="$1" new="$2"
  jq -n -r --argjson old "${old}" --argjson new "${new}" '
    def show: if . == "" or . == null then "-" else . end;
    [
      (if $old.source != $new.source then "built from " + ($old.source | show) else empty end),
      (if $old.composer_json != $new.composer_json then "composer.json changed" else empty end),
      (if $old.composer_lock != $new.composer_lock then "composer.lock changed" else empty end),
      (if $old.patches != $new.patches then "patches file changed" else empty end),
      (if $old.core != $new.core then "core " + ($old.core | show) + " → " + ($new.core | show) else empty end),
      (if $old.php != $new.php then "PHP " + ($old.php | show) + " → " + ($new.php | show) else empty end),
      (if $old.stability != $new.stability then "stability " + ($old.stability | show) + " → " + ($new.stability | show) else empty end),
      (if $old.lenient != $new.lenient then "_LENIENT_ALLOW_LIST changed" else empty end),
      (if $old.composer_extra != $new.composer_extra then "COMPOSER_EXTRA changed" else empty end),
      (if $old.web_root != $new.web_root or $old.project_folder != $new.project_folder then "project folder changed" else empty end),
      (if $old.templates != $new.templates then "templates " + ($old.templates | show) + " → " + ($new.templates | show) else empty end),
      (if $new.expand_script != "" and $old.expand_script != $new.expand_script then "expand_composer_json.php changed upstream" else empty end),
      (if $new.symlink_script != "" and $old.symlink_script != $new.symlink_script then "symlink_project.php changed upstream" else empty end)
    ] | join("; ")'
}

# Print why the build whose stamp is <stamp> is too old, or nothing. Only a
# build of a -dev core goes stale with age: its branch moves, while a build
# pinned to a release changes only when its inputs do. A build is -dev when
# its core constraint (inputs.core) or the core it installed is one
# (`11.5.x-dev`, `dev-main`, `^11@dev`). The limit is
# MODULE_DEVELOPER_DEV_BUILD_MAX_AGE days (default 7; 0 turns it off; any
# value that isn't a whole number counts as the default).
_mdv_dev_age_reason() {
  local stamp="$1" max="${MODULE_DEVELOPER_DEV_BUILD_MAX_AGE:-7}"
  [[ "${max}" =~ ^[0-9]+$ ]] || max=7
  max=$((10#${max}))
  [ "${max}" -gt 0 ] || return 0
  jq -r --argjson now "$(date +%s)" --argjson max "${max}" '
    if (((.inputs.core // "") + " " + (.installed_core // "")) | test("-dev|dev-|@dev"))
       and (.built_at | type) == "number" and ($now - .built_at) > ($max * 86400)
    then "-dev build is \((($now - .built_at) / 86400) | floor) days old (limit \($max), MODULE_DEVELOPER_DEV_BUILD_MAX_AGE)"
    else empty end' "${stamp}" 2>/dev/null
}

# Set the status of <variant>'s build of the module at <root> (after
# ddev_module_developer_variants_project):
#   MDV_STATUS       not-built | fresh | stale | failed | building
#   MDV_REASON       why stale / failed
#   MDV_INSTALLED    installed drupal/core version, or blank
#   MDV_TIME         epoch of the build (or of the failed attempt), or blank
#
# <dir> defaults to the variant's build directory for the current module.
#
# Usage: ddev_module_developer_variant_status <root> <variant> [<dir>]
ddev_module_developer_variant_status() {
  local root="$1" variant="$2" dir="${3:-}" stamp status inputs lock age
  [ -n "${dir}" ] || dir="$(ddev_module_developer_variant_dir "${variant}")"
  stamp="${dir}/.module-developer/stamp.json"
  MDV_STATUS="not-built"
  MDV_REASON=""
  MDV_INSTALLED=""
  MDV_TIME=""
  [ -f "${stamp}" ] || return 0

  status="$(jq -r '.status // ""' "${stamp}" 2>/dev/null)"
  MDV_INSTALLED="$(jq -r '.installed_core // ""' "${stamp}" 2>/dev/null)"
  MDV_TIME="$(jq -r '.built_at // .started_at // ""' "${stamp}" 2>/dev/null)"
  case "${status}" in
    built)
      inputs="$(jq -c '.inputs' "${stamp}" 2>/dev/null)"
      MDV_REASON="$(_mdv_stale_reasons "${inputs}" "$(_mdv_inputs "${root}" "${variant}")" 2>/dev/null)"
      age="$(_mdv_dev_age_reason "${stamp}")"
      [ -z "${age}" ] || MDV_REASON="${MDV_REASON:+${MDV_REASON}; }${age}"
      if [ -n "${MDV_REASON}" ]; then MDV_STATUS="stale"; else MDV_STATUS="fresh"; fi
      ;;
    building)
      lock="${dir%/*}/.${variant}.lock"
      if [ -f "${lock}" ] && ! flock -n "${lock}" true 2>/dev/null; then
        MDV_STATUS="building"
      else
        MDV_STATUS="failed"
        MDV_REASON="interrupted"
      fi
      ;;
    *)
      MDV_STATUS="failed"
      MDV_REASON="$(jq -r '.error // ""' "${stamp}" 2>/dev/null)"
      ;;
  esac
}

# Write <dir>/.module-developer/stamp.json. <fields> is a JSON object merged
# over the common fields.
_mdv_write_stamp() {
  local dir="$1" status="$2" fields="${3:-}" hash
  [ -n "${fields}" ] || fields='{}'
  hash="$(printf '%s' "${MDV_INPUTS}" | sha256sum | cut -d' ' -f1)"
  mkdir -p "${dir}/.module-developer" 2>/dev/null || return 1
  jq -n \
    --arg status "${status}" \
    --arg variant "${MDV_VARIANT}" \
    --arg module "${MDV_PROJECT_NAME}" \
    --arg project_type "${MDV_PROJECT_TYPE}" \
    --argjson inputs "${MDV_INPUTS}" \
    --arg started_at "${MDV_STARTED_AT}" \
    --arg input_hash "${hash}" \
    --argjson fields "${fields}" \
    '{format: 1, status: $status, variant: $variant, module: $module, project_type: $project_type,
      inputs: $inputs, input_hash: $input_hash, started_at: ($started_at | tonumber)} + $fields' \
    > "${dir}/.module-developer/stamp.json.tmp" \
    && mv "${dir}/.module-developer/stamp.json.tmp" "${dir}/.module-developer/stamp.json"
}

# ---------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------

# Composer, the PHP binary and the environment the build's commands run with.
_mdv_composer() {
  (cd "${MDV_DIR}" && env -u COMPOSER "${MDV_ENV[@]}" "${MDV_PHP_BIN}" "${MDV_COMPOSER}" "$@")
}

# Print and record the current build step.
_mdv_step() {
  printf '%s' "$1" > "${MDV_META}/step"
  printf '\n==> %s\n' "$1"
}

_mdv_fail() {
  printf '\nERROR: %s\n' "$1" >&2
  printf '%s' "$1" > "${MDV_META}/error"
  exit 1
}

# Print the environment Composer gets: every COMPOSER_* CI variable as the
# variant's job sees it (COMPOSER_NO_INTERACTION, COMPOSER_NO_BLOCKING, …),
# its own COMPOSER_HOME, and COMPOSER_AUTH from the container's auth.json
# when it isn't set already. One NAME=value per line (NUL-free values).
_mdv_composer_env() {
  local variant="$1" home="$2" name auth=""
  while IFS= read -r name; do
    case "${name}" in
      COMPOSER_HOME | COMPOSER_CACHE_DIR | COMPOSER_EXTRA | COMPOSER_PLUGIN_CONSTRAINT) continue ;;
      COMPOSER_*) printf '%s=%s\n' "${name}" "$(ddev_module_developer_ci_versions_var "${variant}" "${name}")" ;;
    esac
  done < <(ddev_module_developer_ci_versions_names "${variant}" | sort -u)
  printf 'COMPOSER_HOME=%s\n' "${home}"
  if [ -z "${COMPOSER_AUTH:-}" ]; then
    for name in "${COMPOSER_HOME:-}/auth.json" "${HOME}/.composer/auth.json" "${HOME}/.config/composer/auth.json"; do
      if [ -f "${name}" ]; then auth="$(jq -c . "${name}" 2>/dev/null)"; break; fi
    done
    [ -z "${auth}" ] || printf 'COMPOSER_AUTH=%s\n' "${auth}"
  fi
}

# Print the module's top-level entries CI's clone would have (`ls -A` there):
# when the module root is its own git repository's top level, gitignored
# entries are left out; otherwise all of them.
_mdv_project_files() {
  local root="$1" top
  top="$(git -C "${root}" rev-parse --show-toplevel 2>/dev/null)"
  if [ -n "${top}" ] && [ "${top}" = "$(cd "${root}" && pwd -P)" ]; then
    (cd "${root}" && ls -A | grep -vxF -f <(ls -A | git check-ignore --stdin 2>/dev/null; echo '/') )
  else
    (cd "${root}" && ls -A)
  fi
}

# The build steps, run in a subshell with output to the build log. Exits
# non-zero at the first failure, having written the reason to
# ${MDV_META}/error. Writes installed_core, core_ref and drush to
# ${MDV_META}/result.
_mdv_build_steps() {
  local root="$1" variant="$2" e pfiles lenient patches extra_raw verbose="" core_rel
  local lock cver curl_ cref inst tmpd fetched installed copy_option="" target
  local -a extra=()
  set -o pipefail

  _mdv_step "Bringing the module's top-level files into the build root"
  pfiles="$(_mdv_project_files "${root}")"
  while IFS= read -r e; do
    [ -n "${e}" ] || continue
    if [ "${e}" = "${MDV_WEB_ROOT}" ] && [ -d "${root}/${e}" ]; then
      _mdv_fail "This project contains a top-level directory named '${MDV_WEB_ROOT}' which is the same as the variable _WEB_ROOT. This variable defines the location for installing Drupal core and the clash may cause some jobs to fail or give misleading results. To resolve this, you can either rename the directory within your project or set a different custom value for the _WEB_ROOT variable."
    fi
    case " ${_MDV_ROOT_SKIP[*]} composer.json " in *" ${e} "*) continue ;; esac
    case " ${_MDV_ROOT_COPIES[*]} " in
      *" ${e} "*) cp -a "${root}/${e}" "${MDV_DIR}/${e}" || _mdv_fail "could not copy ${e}" ;;
      *) ln -s "$(_mdv_relpath "${root}/${e}" "${MDV_DIR}")" "${MDV_DIR}/${e}" || _mdv_fail "could not link ${e}" ;;
    esac
  done <<< "${pfiles}"
  if [ -f "${root}/composer.json" ]; then
    cp "${root}/composer.json" "${MDV_DIR}/composer.json" || _mdv_fail "could not copy composer.json"
    echo "composer.json copied from the module"
  else
    echo "{}" > "${MDV_DIR}/composer.json"
    echo "Project has no composer.json so creating an empty one"
  fi

  [ "$(ddev_module_developer_ci_versions_var "${variant}" SCRIPT_VERBOSE)" = "1" ] && verbose="--verbose"
  lenient="$(_mdv_lenient "${variant}")"
  patches="$(_mdv_patches_file "${variant}")"

  if [ -n "${lenient}" ]; then
    _mdv_step "Installing the Lenient plugin (_LENIENT_ALLOW_LIST is set)"
    _mdv_composer global config --no-plugins allow-plugins.mglaman/composer-drupal-lenient true \
      || _mdv_fail "composer global config for the Lenient plugin failed"
    _mdv_composer global require mglaman/composer-drupal-lenient \
      || _mdv_fail "composer global require mglaman/composer-drupal-lenient failed"
  fi

  _mdv_step "expand_composer_json.php"
  cp "${DDEV_MODULE_DEVELOPER_SCRIPTS_DIR}/expand_composer_json.php" "${MDV_DIR}/" \
    || _mdv_fail "could not copy expand_composer_json.php"
  # shellcheck disable=SC2086  # $verbose is empty or one flag, as in CI.
  (cd "${MDV_DIR}" && env -u COMPOSER "${MDV_ENV[@]}" \
    PROJECT_NAME="${MDV_PROJECT_NAME}" \
    DRUPAL_CORE="$(ddev_module_developer_ci_versions_var "${variant}" DRUPAL_CORE)" \
    IGNORE_PROJECT_DRUPAL_CORE_VERSION="$(ddev_module_developer_ci_versions_var "${variant}" IGNORE_PROJECT_DRUPAL_CORE_VERSION)" \
    MINIMUM_STABILITY_OVERRIDE="$(ddev_module_developer_ci_versions_var "${variant}" MINIMUM_STABILITY_OVERRIDE)" \
    _LENIENT_ALLOW_LIST="${lenient}" \
    _COMPOSER_PATCHES_FILE="${patches}" \
    _WEB_ROOT="${MDV_WEB_ROOT}" \
    "${MDV_PHP_BIN}" expand_composer_json.php ${verbose}) \
    || _mdv_fail "expand_composer_json.php failed, check the log above"
  rm -f "${MDV_DIR}/expand_composer_json.php"

  extra_raw="$(ddev_module_developer_ci_versions_var "${variant}" COMPOSER_EXTRA)"
  read -r -a extra <<< "${extra_raw}"
  _mdv_step "composer install --prefer-dist${extra_raw:+ ${extra_raw}}"
  _mdv_composer install --prefer-dist "${extra[@]}" || _mdv_fail "composer install failed"

  _mdv_step "Requiring drush (if not present)"
  if _mdv_composer show -- drush/drush >/dev/null 2>&1; then
    echo "Drush is already installed"
    echo "drush=present" >> "${MDV_META}/result"
  else
    cp "${MDV_DIR}/composer.json" "${MDV_META}/tmp/composer.json.backup-require-drush"
    cp "${MDV_DIR}/composer.lock" "${MDV_META}/tmp/composer.lock.backup-require-drush" 2>/dev/null
    if _mdv_composer require --dev --update-with-all-dependencies --prefer-dist drush/drush; then
      echo "drush=installed" >> "${MDV_META}/result"
    else
      echo "WARNING: Drush could NOT be installed. This is not a hard dependency for the default jobs, so this is just a warning."
      echo "drush=failed" >> "${MDV_META}/result"
      cp "${MDV_META}/tmp/composer.json.backup-require-drush" "${MDV_DIR}/composer.json"
      cp "${MDV_META}/tmp/composer.lock.backup-require-drush" "${MDV_DIR}/composer.lock" 2>/dev/null
      _mdv_composer install --prefer-dist "${extra[@]}" || _mdv_fail "composer install (after reverting drush) failed"
    fi
  fi

  _mdv_step "Adding drupal/core's test files from source"
  core_rel="${MDV_WEB_ROOT}/core"
  lock="${MDV_DIR}/composer.lock"
  [ -d "${MDV_DIR}/${core_rel}" ] || _mdv_fail "${core_rel} doesn't exist after composer install"
  IFS=$'\t' read -r cver curl_ cref < <(jq -r '(.packages + (.["packages-dev"] // []))[]
    | select(.name == "drupal/core") | [.version, (.source.url // ""), (.source.reference // "")] | @tsv' "${lock}" 2>/dev/null)
  inst="$(jq -r '(.packages? // .)[]? | select(.name? == "drupal/core") | .["installation-source"] // empty' \
    "${MDV_DIR}/vendor/composer/installed.json" 2>/dev/null)"
  if [ "${inst}" = "source" ]; then
    echo "drupal/core was installed from source; nothing to add"
  else
    [ -n "${cref}" ] && [ -n "${curl_}" ] || _mdv_fail "composer.lock has no source reference for drupal/core"
    tmpd="${MDV_META}/tmp/core-source"
    rm -rf "${tmpd}"
    git init -q "${tmpd}" && git -C "${tmpd}" remote add origin "${curl_}" \
      || _mdv_fail "git init failed"
    echo "git fetch --depth 1 origin ${cref}  (${curl_}, drupal/core ${cver})"
    fetched=""
    if git -C "${tmpd}" fetch -q --depth 1 origin "${cref}"; then
      fetched="${cref}"
    elif [[ "${cver}" != *dev* ]]; then
      echo "Fetching the commit failed; trying the tag ${cver}"
      git -C "${tmpd}" fetch -q --depth 1 origin "refs/tags/${cver}" && fetched="refs/tags/${cver}"
    fi
    [ -n "${fetched}" ] || _mdv_fail "could not fetch drupal/core ${cref} from ${curl_}"
    git -C "${tmpd}" -c advice.detachedHead=false checkout -q FETCH_HEAD \
      || _mdv_fail "git checkout of drupal/core ${fetched} failed"
    rsync -a --ignore-existing --exclude=/.git "${tmpd}/" "${MDV_DIR}/${core_rel}/" \
      || _mdv_fail "rsync of drupal/core's source into ${core_rel} failed"
    rm -rf "${tmpd}"
    echo "Added the files missing from ${core_rel} (existing and patched files kept)"
  fi
  echo "core_ref=${cref}" >> "${MDV_META}/result"

  installed="$("${MDV_PHP_BIN}" -r 'include $argv[1]; echo \Drupal::VERSION;' "${MDV_DIR}/vendor/autoload.php" 2>/dev/null | tail -n 1)"
  echo "INSTALLED_DRUPAL_VERSION=${installed}"
  echo "installed_core=${installed}" >> "${MDV_META}/result"

  _mdv_step "symlink_project.php (into ${MDV_PROJECT_FOLDER})"
  [ "$(ddev_module_developer_ci_versions_var "${variant}" _COMPOSER_SYMLINK)" = "0" ] && copy_option="--copy"
  cp "${DDEV_MODULE_DEVELOPER_SCRIPTS_DIR}/symlink_project.php" "${MDV_DIR}/" \
    || _mdv_fail "could not copy symlink_project.php"
  # It links (or copies) from its working directory, so run it from the live
  # module, with the build's vendor/autoload.php beside the script.
  # shellcheck disable=SC2086
  (cd "${root}" && env -u COMPOSER "${MDV_ENV[@]}" \
    DRUPAL_PROJECT_FOLDER="${MDV_DIR}/${MDV_PROJECT_FOLDER}" \
    PROJECT_FILES="${pfiles}" \
    _WEB_ROOT="${MDV_WEB_ROOT}" \
    "${MDV_PHP_BIN}" "${MDV_DIR}/symlink_project.php" ${verbose} ${copy_option}) \
    || _mdv_fail "Error during symlink process, check the log above"
  rm -f "${MDV_DIR}/symlink_project.php"
  while IFS= read -r -d '' e; do
    target="$(readlink "${e}")"
    case "${target}" in
      /*) ln -sfn "$(_mdv_relpath "${target}" "${e%/*}")" "${e}" || _mdv_fail "could not make ${e} relative" ;;
    esac
  done < <(find "${MDV_DIR}/${MDV_PROJECT_FOLDER}" -mindepth 1 -maxdepth 1 -type l -print0)
  echo "Files and folders in ${MDV_PROJECT_FOLDER}:"
  ls -la "${MDV_DIR}/${MDV_PROJECT_FOLDER}" | tail -n +2

  touch "${MDV_DIR}/${core_rel}/.env"
}

# Remove what a build leaves behind on any exit path.
_mdv_cleanup() {
  [ -n "${MDV_DIR:-}" ] && rm -rf "${MDV_META}/tmp" "${MDV_DIR}/expand_composer_json.php" "${MDV_DIR}/symlink_project.php" \
    "${MDV_META}/step" "${MDV_META}/error" "${MDV_META}/result" "${MDV_META}/stamp.json.tmp" 2>/dev/null
  [ -z "${DDEV_MODULE_DEVELOPER_SCRIPTS_TMP:-}" ] || rm -rf "${DDEV_MODULE_DEVELOPER_SCRIPTS_TMP}"
}

# Build <variant> for the module at <root> (after
# ddev_module_developer_ci_versions_load for its .gitlab-ci.yml). Skips a
# fresh build unless <force> is 1. Returns 0 on success, 1 on failure (and
# records the status "failed").
#
# Usage: ddev_module_developer_variant_build <root> <variant> [<force>]
ddev_module_developer_variant_build() {
  local root="$1" variant="$2" force="${3:-0}" block="" note="" rc fd step err line
  MDV_VARIANT="${variant}"
  MDV_STARTED_AT="$(date +%s)"
  ddev_module_developer_variants_project "${root}"
  MDV_DIR="$(ddev_module_developer_variant_dir "${variant}")"
  MDV_META="${MDV_DIR}/.module-developer"

  if [ ! -d "${DDEV_MODULE_DEVELOPER_DATA_DIR}" ]; then
    echo "The module-developer volume isn't mounted at ${DDEV_MODULE_DEVELOPER_DATA_DIR}. Run 'ddev restart'." >&2
    return 1
  fi
  if ! mkdir -p "${MDV_DIR%/*}" 2>/dev/null; then
    ddev_module_developer_volume_not_writable >&2
    return 1
  fi
  exec {fd}>"${MDV_DIR%/*}/.${variant}.lock"
  if ! flock -n "${fd}"; then
    echo "A build of ${variant} for ${MDV_PROJECT_NAME} is already running." >&2
    exec {fd}>&-
    return 1
  fi

  _mdv_row "${variant}"
  case "${MDV_ROW_REASON}" in
    "upstream versions unavailable") block="the CI versions are unknown: $(ddev_module_developer_ci_versions_source)" ;;
    CORE_*" is blank" | "DRUPAL_CORE is blank" | "PHP_VERSION is blank") block="${MDV_ROW_REASON}, so CI has nothing to build" ;;
    "PHP "*" not in image") block="${MDV_ROW_REASON}: the web container has no php${MDV_ROW_PHP}" ;;
    "CORE_PHP_MAX equals"*) note="CI doesn't run this variant: ${MDV_ROW_REASON}" ;;
  esac
  if [ -z "${block}" ] && ! ddev_module_developer_ci_versions_scripts; then
    block="the upstream build scripts are unavailable: ${DDEV_MODULE_DEVELOPER_SCRIPTS_NOTE}"
  fi
  MDV_INPUTS="$(_mdv_inputs "${root}" "${variant}")"

  if [ -n "${block}" ]; then
    echo "Can't build ${variant} for ${MDV_PROJECT_NAME}: ${block}" >&2
    # Record the failure, unless that would hide an existing build.
    if [ ! -f "${MDV_META}/stamp.json" ] || [ "$(jq -r '.status' "${MDV_META}/stamp.json" 2>/dev/null)" != "built" ]; then
      rm -rf "${MDV_DIR}"
      _mdv_write_stamp "${MDV_DIR}" failed "$(jq -n --arg e "${block}" '{error: $e, failed_step: "preflight"}')"
    else
      echo "The existing build is left as it was." >&2
    fi
    _mdv_cleanup
    exec {fd}>&-
    return 1
  fi

  if [ "${force}" != "1" ]; then
    ddev_module_developer_variant_status "${root}" "${variant}"
    if [ "${MDV_STATUS}" = "fresh" ]; then
      echo "${variant} for ${MDV_PROJECT_NAME} is already built and up to date (Drupal ${MDV_INSTALLED}, $(_md_human_age $(( $(date +%s) - MDV_TIME ))) ago). Use --force to rebuild."
      _mdv_cleanup
      exec {fd}>&-
      return 0
    fi
    [ "${MDV_STATUS}" != "stale" ] || echo "Rebuilding: the build is stale (${MDV_REASON})."
  fi

  MDV_PHP_BIN="php${MDV_ROW_PHP}"
  MDV_COMPOSER="$(command -v composer)"
  if [ -z "${MDV_COMPOSER}" ]; then
    echo "composer isn't on PATH in the web container." >&2
    exec {fd}>&-
    return 1
  fi
  mapfile -t MDV_ENV < <(_mdv_composer_env "${variant}" "${MDV_META}/composer-home")

  echo "Building ${variant} for ${MDV_PROJECT_NAME}"
  echo "  Drupal core ${MDV_ROW_CORE}, PHP ${MDV_ROW_PHP} ($(command -v "${MDV_PHP_BIN}")), stability ${MDV_ROW_STABILITY}"
  echo "  Templates ${DDEV_MODULE_DEVELOPER_TEMPLATES_REPO} @ ${DDEV_MODULE_DEVELOPER_TEMPLATES_REF} (scripts ${DDEV_MODULE_DEVELOPER_SCRIPTS_STATUS})"
  echo "  Into ${MDV_DIR}"
  [ -z "${note}" ] || echo "  Note: ${note}"

  rm -rf "${MDV_DIR}"
  mkdir -p "${MDV_META}/tmp" "${MDV_META}/composer-home"
  _mdv_write_stamp "${MDV_DIR}" building '{}'
  : > "${MDV_META}/result"

  trap '_mdv_write_stamp "${MDV_DIR}" failed "{\"error\": \"interrupted\", \"failed_step\": \"interrupted\"}"; _mdv_cleanup; exit 130' INT TERM
  ( _mdv_build_steps "${root}" "${variant}" ) 2>&1 | tee "${MDV_META}/build.log"
  rc="${PIPESTATUS[0]}"
  trap - INT TERM

  if [ "${rc}" -eq 0 ]; then
    local installed core_ref drush
    installed="$(sed -n 's/^installed_core=//p' "${MDV_META}/result")"
    core_ref="$(sed -n 's/^core_ref=//p' "${MDV_META}/result")"
    drush="$(sed -n 's/^drush=//p' "${MDV_META}/result")"
    _mdv_write_stamp "${MDV_DIR}" built "$(jq -n --arg i "${installed}" --arg r "${core_ref}" --arg d "${drush}" \
      --arg p "$(command -v "${MDV_PHP_BIN}")" --argjson t "$(date +%s)" \
      '{installed_core: $i, core_ref: $r, drush: $d, php_binary: $p, built_at: $t}')"
    _mdv_cleanup
    exec {fd}>&-
    echo ""
    echo "Built ${variant} for ${MDV_PROJECT_NAME}: Drupal ${installed}, PHP ${MDV_ROW_PHP}."
    echo "Inspect it with 'ddev variants shell ${variant}'."
    return 0
  fi

  step="$(cat "${MDV_META}/step" 2>/dev/null)"
  err="$(cat "${MDV_META}/error" 2>/dev/null)"
  [ -n "${err}" ] || err="failed at: ${step:-unknown step}"
  line="${err}"
  [ "${#line}" -le 200 ] || line="${line:0:197}..."
  _mdv_write_stamp "${MDV_DIR}" failed "$(jq -n --arg e "${line}" --arg s "${step}" '{error: $e, failed_step: $s}')"
  _mdv_cleanup
  exec {fd}>&-
  echo "" >&2
  echo "Building ${variant} for ${MDV_PROJECT_NAME} FAILED (${step:-unknown step})." >&2
  echo "The log is ${MDV_META}/build.log; 'ddev variants shell ${variant}' opens the partial build." >&2
  return 1
}

# ---------------------------------------------------------------------------
# Clean, copy, shell
# ---------------------------------------------------------------------------

_mdv_size() {
  du -sh "$1" 2>/dev/null | cut -f1
}

# Remove <variant>'s build of the current module. Returns 1 while it's being
# built.
ddev_module_developer_variant_clean() {
  local variant="$1" dir lock size
  dir="$(ddev_module_developer_variant_dir "${variant}")"
  lock="${dir%/*}/.${variant}.lock"
  if [ ! -e "${dir}" ]; then
    echo "No ${variant} build for ${MDV_PROJECT_NAME}; nothing to remove."
    return 0
  fi
  if [ -f "${lock}" ] && ! flock -n "${lock}" true 2>/dev/null; then
    echo "A build of ${variant} for ${MDV_PROJECT_NAME} is running; not removing it." >&2
    return 1
  fi
  size="$(_mdv_size "${dir}")"
  rm -rf "${dir}" "${lock}"
  rmdir "${dir%/*}" 2>/dev/null
  echo "Removed the ${variant} build for ${MDV_PROJECT_NAME} (${size})."
}

# Remove every variant's build of the current module. Refuses (returns 1)
# while any of them is being built.
ddev_module_developer_variant_clean_module() {
  local mdir v n=0 size
  mdir="${DDEV_MODULE_DEVELOPER_DATA_DIR}/${MDV_PROJECT_NAME}"
  for v in "${DDEV_MODULE_DEVELOPER_VARIANTS[@]}"; do
    if [ -f "${mdir}/.${v}.lock" ] && ! flock -n "${mdir}/.${v}.lock" true 2>/dev/null; then
      echo "A build of ${v} for ${MDV_PROJECT_NAME} is running; stop it first." >&2
      return 1
    fi
  done
  for v in "${DDEV_MODULE_DEVELOPER_VARIANTS[@]}"; do
    [ -e "${mdir}/${v}" ] && n=$(( n + 1 ))
  done
  if [ "${n}" -eq 0 ]; then
    echo "No builds for ${MDV_PROJECT_NAME}; nothing to remove."
    return 0
  fi
  size="$(_mdv_size "${mdir}")"
  for v in "${DDEV_MODULE_DEVELOPER_VARIANTS[@]}"; do
    rm -rf "${mdir:?}/${v}" "${mdir}/.${v}.lock"
  done
  # A module named "cache" shares its directory with the upstream cache.
  rmdir "${mdir}" 2>/dev/null
  echo "Removed ${n} build(s) for ${MDV_PROJECT_NAME} (${size})."
}

# Remove every build in the volume, for every module. With <everything> 1,
# empty the whole volume, the upstream cache included. Refuses (returns 1)
# while any build is running.
ddev_module_developer_variants_clean_everywhere() {
  local everything="${1:-0}" data="${DDEV_MODULE_DEVELOPER_DATA_DIR}" m v n=0 modules=0 size found
  [ -d "${data}" ] || { echo "The module-developer volume isn't mounted at ${data}." >&2; return 1; }
  for m in "${data}"/*/; do
    m="${m%/}"
    for v in "${DDEV_MODULE_DEVELOPER_VARIANTS[@]}"; do
      if [ -f "${m}/.${v}.lock" ] && ! flock -n "${m}/.${v}.lock" true 2>/dev/null; then
        echo "A build of ${v} for ${m##*/} is running; stop it first." >&2
        return 1
      fi
    done
  done
  size="$(_mdv_size "${data}")"
  if [ "${everything}" = "1" ]; then
    find "${data}" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
    echo "Emptied the module-developer volume: every build of every module and the upstream cache (${size})."
    return 0
  fi
  for m in "${data}"/*/; do
    m="${m%/}"
    found=""
    for v in "${DDEV_MODULE_DEVELOPER_VARIANTS[@]}"; do
      if [ -e "${m}/${v}" ]; then
        rm -rf "${m:?}/${v}"
        n=$(( n + 1 ))
        found=1
      fi
      rm -f "${m}/.${v}.lock"
    done
    [ -z "${found}" ] || modules=$(( modules + 1 ))
    rmdir "${m}" 2>/dev/null
  done
  echo "Removed ${n} build(s) for ${modules} module(s) from the module-developer volume; the upstream cache is kept. (Volume was ${size}.)"
}

# The folder `copy` writes into, created with its own .gitignore.
ddev_module_developer_variant_copies_dir() {
  printf '%s/.ddev/module-developer/variant-copies' "${DDEV_APPROOT}"
}

# Copy <path> (relative to the build root) of <variant>'s build of the current
# module into the project, under variant-copies/<module>/<variant>/<path>.
# Symlinks into the build or the project are rewritten to relative ones that
# resolve from the copy, also on the host. Prints the copy's path relative to
# ${DDEV_APPROOT}.
ddev_module_developer_variant_copy() {
  local variant="$1" path="$2" dir abs rel copies dest_root dest link orig t tabs newabs new
  dir="$(ddev_module_developer_variant_dir "${variant}")"
  if [ ! -d "${dir}" ]; then
    echo "${variant} isn't built for ${MDV_PROJECT_NAME}. Run 'ddev variants build ${variant}' first." >&2
    return 1
  fi
  case "${path}" in
    /*) abs="$(realpath -s -m "${path}")" ;;
    *)  abs="$(realpath -s -m "${dir}/${path}")" ;;
  esac
  case "${abs}/" in
    "${dir}/"*) ;;
    *) echo "${path} isn't inside the ${variant} build (${dir})." >&2; return 1 ;;
  esac
  if [ ! -e "${abs}" ] && [ ! -L "${abs}" ]; then
    echo "${path} doesn't exist in the ${variant} build (${dir})." >&2
    return 1
  fi
  rel="${abs#"${dir}"}"
  rel="${rel#/}"

  copies="$(ddev_module_developer_variant_copies_dir)"
  mkdir -p "${copies}" || return 1
  if [ ! -f "${copies}/.gitignore" ]; then
    printf '%s\n' "# Created by 'ddev variants copy'. Copies of variant builds; never commit them." '*' > "${copies}/.gitignore"
  fi
  dest_root="${copies}/${MDV_PROJECT_NAME}/${variant}"
  if [ -n "${rel}" ]; then dest="${dest_root}/${rel}"; else dest="${dest_root}"; fi
  rm -rf "${dest}"
  mkdir -p "${dest%/*}"
  if [ -n "${rel}" ]; then
    cp -a "${abs}" "${dest}" || return 1
  else
    mkdir -p "${dest}" && cp -a "${dir}/." "${dest}/" || return 1
    rm -rf "${dest}/.module-developer/composer-home"
  fi

  while IFS= read -r -d '' link; do
    orig="${dir}/${link#"${dest_root}"/}"
    t="$(readlink "${link}")"
    case "${t}" in
      /*) tabs="$(realpath -s -m "${t}")" ;;
      *)  tabs="$(realpath -s -m "${orig%/*}/${t}")" ;;
    esac
    case "${tabs}/" in
      "${dir}/"*) newabs="${dest_root}${tabs#"${dir}"}" ;;
      "${DDEV_APPROOT}/"*) newabs="${tabs}" ;;
      *) continue ;;
    esac
    new="$(_mdv_relpath "${newabs}" "${link%/*}")"
    [ "${new}" = "${t}" ] || ln -sfn "${new}" "${link}"
  done < <(find "${dest}" -type l -print0)

  printf '%s\n' "${dest#"${DDEV_APPROOT}"/}"
}

# Open a shell in <variant>'s build of the current module: the build root as
# the working directory, php${V} as `php`, vendor/bin on PATH, and the
# build's COMPOSER_HOME. Interactive when stdin is a terminal; otherwise
# runs the commands read from stdin.
ddev_module_developer_variant_shell() {
  local variant="$1" dir meta php bin
  dir="$(ddev_module_developer_variant_dir "${variant}")"
  meta="${dir}/.module-developer"
  if [ ! -d "${dir}" ]; then
    echo "${variant} isn't built for ${MDV_PROJECT_NAME}. Run 'ddev variants build ${variant}' first." >&2
    return 1
  fi
  php="$(jq -r '.inputs.php // ""' "${meta}/stamp.json" 2>/dev/null)"
  bin="${meta}/bin"
  mkdir -p "${bin}"
  if [ -n "${php}" ] && command -v "php${php}" >/dev/null 2>&1; then
    ln -sfn "$(command -v "php${php}")" "${bin}/php"
  fi
  cd "${dir}" || return 1
  # DDEV's BASH_ENV (non-interactive shells) and ~/.bashrc rebuild PATH, so
  # the build's PATH is set in an rc file read after them, in both modes.
  cat > "${meta}/shellrc" <<RC
if [[ \$- == *i* ]]; then
  [ -f ~/.bashrc ] && . ~/.bashrc
  PS1="(variant ${variant}) \\w\\\$ "
elif [ -n "${BASH_ENV:-}" ] && [ -f "${BASH_ENV:-}" ]; then
  . "${BASH_ENV:-}"
fi
export PATH="${bin}:${dir}/vendor/bin:\${PATH}"
export COMPOSER_HOME="${meta}/composer-home"
export DDEV_MODULE_DEVELOPER_VARIANT="${variant}"
RC
  if [ -t 0 ]; then
    echo "Shell in the ${variant} build of ${MDV_PROJECT_NAME} (${dir})."
    echo "php is php${php:-?}; vendor/bin is on PATH. The module is in ${MDV_PROJECT_FOLDER}. 'exit' to leave."
    exec bash --rcfile "${meta}/shellrc" -i
  fi
  BASH_ENV="${meta}/shellrc" exec bash -s
}

# ---------------------------------------------------------------------------
# Running tools against a build
# ---------------------------------------------------------------------------

# Prepare to run a tool against the build at <dir> (MODULE_DEVELOPER_DRUPAL_ROOT),
# as parallel-lint, phpstan and phpunit do through
# ddev_module_developer_drupal_root in init.sh. Everything about the build
# comes from its stamp; the module's CI settings are loaded only to tell
# whether the build is still fresh. Never builds anything.
#
# A build that is missing, failed or being built is refused (prints why on
# stderr, returns 1). A stale one is used, after a warning on stderr. Sets:
#   DDEV_MODULE_DEVELOPER_BUILD           the build root (CI's $CI_PROJECT_DIR)
#   DDEV_MODULE_DEVELOPER_BUILD_VARIANT   the variant
#   DDEV_MODULE_DEVELOPER_BUILD_SOURCE    the live module root it was built from
#   DDEV_MODULE_DEVELOPER_BUILD_PROJECT   the module's folder in the build
#                                         (CI's $DRUPAL_PROJECT_FOLDER)
#   DDEV_MODULE_DEVELOPER_BUILD_WEB       the build's web root
#   DDEV_MODULE_DEVELOPER_PHP_CMD         MODULE_DEVELOPER_PHP, else the
#                                         build's php${V}, as a full path
#
# Usage: ddev_module_developer_variant_use <dir>
ddev_module_developer_variant_use() {
  local given="$1" dir stamp variant module source folder web php ci_yml scripts reason
  dir="$(realpath -m "${given}")"
  stamp="${dir}/.module-developer/stamp.json"
  if [ ! -d "${dir}" ]; then
    echo "MODULE_DEVELOPER_DRUPAL_ROOT is ${given}, which doesn't exist. Set it to a build ('ddev variants list' shows them), or use 'ddev variants run'." >&2
    return 1
  fi
  if [ ! -f "${stamp}" ]; then
    echo "MODULE_DEVELOPER_DRUPAL_ROOT is ${given}, which isn't a variant build (it has no .module-developer/stamp.json). Set it to a build ('ddev variants list' shows them), or use 'ddev variants run'." >&2
    return 1
  fi
  variant="$(jq -r '.variant // ""' "${stamp}" 2>/dev/null)"
  module="$(jq -r '.module // ""' "${stamp}" 2>/dev/null)"
  source="$(jq -r '.inputs.source // ""' "${stamp}" 2>/dev/null)"
  folder="$(jq -r '.inputs.project_folder // ""' "${stamp}" 2>/dev/null)"
  web="$(jq -r '.inputs.web_root // ""' "${stamp}" 2>/dev/null)"
  php="$(jq -r '.inputs.php // ""' "${stamp}" 2>/dev/null)"
  if [ -z "${variant}" ] || [ -z "${source}" ] || [ -z "${folder}" ]; then
    echo "${stamp} is incomplete. Rebuild with 'ddev variants build <variant> --force'." >&2
    return 1
  fi
  [ -n "${web}" ] || web="web"
  case "${source}" in
    /*) ;;
    *) source="${DDEV_APPROOT}/${source}" ;;
  esac
  if [ ! -d "${source}" ]; then
    echo "The ${variant} build of ${module} was built from ${source#"${DDEV_APPROOT}"/}, which no longer exists. Remove it with 'ddev variants clean --everywhere' or rebuild from the module." >&2
    return 1
  fi

  # Whether it's fresh: the same comparison `ddev variants list` makes. The
  # upstream scripts' hashes come from the cache only (no download here).
  ci_yml="$(ddev_module_developer_find_ci_yml "${source}")"
  : "${DDEV_MODULE_DEVELOPER_CONNECT_TIMEOUT:=2}" "${DDEV_MODULE_DEVELOPER_MAX_TIME:=10}"
  ddev_module_developer_ci_versions_load "${ci_yml}"
  ddev_module_developer_variants_project "${source}"
  scripts="$(ddev_module_developer_ci_versions_scripts_cache_dir)"
  [ -s "${scripts}/expand_composer_json.php" ] && DDEV_MODULE_DEVELOPER_SCRIPTS_DIR="${scripts}"
  ddev_module_developer_variant_status "${source}" "${variant}" "${dir}"
  case "${MDV_STATUS}" in
    fresh) ;;
    stale)
      echo "Warning: the ${variant} build of ${module} is stale (${MDV_REASON}). Results may differ from CI; rebuild it with 'ddev variants build ${variant}'." >&2
      ;;
    building)
      echo "The ${variant} build of ${module} is being built right now. Run this again when 'ddev variants build ${variant}' has finished." >&2
      return 1
      ;;
    *)
      reason="${MDV_REASON:+ (${MDV_REASON})}"
      echo "The ${variant} build of ${module} failed${reason}, so it can't be used. Fix the problem and run 'ddev variants build ${variant}'; the log is ${dir}/.module-developer/build.log." >&2
      return 1
      ;;
  esac

  if [ -n "${MODULE_DEVELOPER_PHP:-}" ]; then
    DDEV_MODULE_DEVELOPER_PHP_CMD="$(ddev_module_developer_php_cmd "${MODULE_DEVELOPER_PHP}")" || return 1
  elif [ -n "${php}" ] && DDEV_MODULE_DEVELOPER_PHP_CMD="$(command -v "php${php}" 2>/dev/null)"; then
    :
  else
    echo "The ${variant} build of ${module} needs PHP ${php:-?}, and php${php} isn't in the web container." >&2
    return 1
  fi

  DDEV_MODULE_DEVELOPER_BUILD="${dir}"
  DDEV_MODULE_DEVELOPER_BUILD_VARIANT="${variant}"
  DDEV_MODULE_DEVELOPER_BUILD_SOURCE="${source}"
  DDEV_MODULE_DEVELOPER_BUILD_PROJECT="${dir}/${folder}"
  DDEV_MODULE_DEVELOPER_BUILD_WEB="${dir}/${web}"
}

# ---------------------------------------------------------------------------
# Next major: CI's core_version_requirement rewrite, on copies in the build
# ---------------------------------------------------------------------------
#
# CI's `phpstan (next major)` and `phpunit (next major)` jobs start with
# `.amend-core-requirements-next-major` (main.yml @ 36d594cc): every
# *.info.yml under $DRUPAL_PROJECT_FOLDER (`find -L`) gets
#   sed -i "/\^$DRUPAL_NEXT_MAJOR/! s/\(core_version_requirement\)\(.*\)/\1: \^$DRUPAL_NEXT_MAJOR/"
# In a build those files are links to the live module, or are reached through
# a linked directory. So each file the expression would change is replaced
# with a patched copy: every linked directory on its path becomes a real
# directory of links to that directory's entries, and the file's own link (or,
# with _COMPOSER_SYMLINK "0", the copied file, after a backup) becomes the
# patched copy. Each change is written to a journal before it is made, and
# ddev_module_developer_variant_amend_restore undoes them in reverse order.
# The live module is never written to. A journal left by a run that was
# killed is undone before the next rewrite. A lock keeps two runs from
# rewriting the same build at once.

_MDV_AMEND_JOURNAL=".module-developer/next-major-amend"
_MDV_AMEND_BACKUP=".module-developer/next-major-backup"
_MDV_AMEND_FD=""

# Replace the directory link <link> (in the build) with a real directory of
# relative links to its target's entries. Journalled first.
_mdv_amend_unfold() {
  local link="$1" journal="$2" target real e
  target="$(readlink "${link}")" || return 1
  real="$(realpath -e "${link}")" && [ -d "${real}" ] || return 1
  printf 'link\t%s\t%s\n' "${link}" "${target}" >> "${journal}" || return 1
  rm -f "${link}" && mkdir "${link}" || return 1
  while IFS= read -r -d '' e; do
    ln -s "$(_mdv_relpath "${e}" "${link}")" "${link}/${e##*/}" || return 1
  done < <(find "${real}" -mindepth 1 -maxdepth 1 -print0)
}

# Apply CI's next-major rewrite to the build set up by
# ddev_module_developer_variant_use. Prints what changed. Returns 1 (having
# said why on stderr) when it can't; the caller then restores. Call
# ddev_module_developer_variant_amend_restore on every exit path afterwards.
#
# Usage: ddev_module_developer_variant_amend_next_major
ddev_module_developer_variant_amend_next_major() {
  local build="${DDEV_MODULE_DEVELOPER_BUILD}" folder="${DDEV_MODULE_DEVELOPER_BUILD_PROJECT}"
  local major journal backup phys rel cur part file tmp n=0 fd
  local -a parts changed=() infos=()
  journal="${build}/${_MDV_AMEND_JOURNAL}"
  backup="${build}/${_MDV_AMEND_BACKUP}"
  major="$(ddev_module_developer_ci_versions_var next-major DRUPAL_NEXT_MAJOR)"
  if [ -z "${major}" ]; then
    echo "DRUPAL_NEXT_MAJOR is unknown ($(ddev_module_developer_ci_versions_source)), so CI's core_version_requirement rewrite for next major can't be made." >&2
    return 1
  fi

  exec {fd}>"${build}/.module-developer/next-major-amend.lock" || return 1
  _MDV_AMEND_FD="${fd}"
  if ! flock -n "${fd}"; then
    echo "Waiting for another next-major run on this build to finish…" >&2
    flock "${fd}" || return 1
  fi
  [ ! -f "${journal}" ] || ddev_module_developer_variant_amend_restore keep-lock || return 1

  phys="$(realpath -e "${build}")" || return 1
  mkdir -p "${build}/.module-developer/tmp" || return 1
  : > "${journal}" || return 1
  # The whole list first: the loop below replaces links find would follow.
  mapfile -d '' -t infos < <(cd "${folder}" && find -L . -name '*.info.yml' -print0 2>/dev/null | sort -z)
  for rel in "${infos[@]}"; do
    rel="${rel#./}"
    file="${folder}/${rel}"
    tmp="${build}/.module-developer/tmp/next-major.info.yml"
    sed "/\^${major}/! s/\(core_version_requirement\)\(.*\)/\1: \^${major}/" "${file}" > "${tmp}" || return 1
    if cmp -s "${file}" "${tmp}"; then
      rm -f "${tmp}"
      continue
    fi
    # Make every directory on the way a real one in the build.
    IFS=/ read -r -a parts <<< "${rel}"
    cur="${folder}"
    for part in "${parts[@]:0:${#parts[@]}-1}"; do
      cur="${cur}/${part}"
      if [ -L "${cur}" ]; then
        _mdv_amend_unfold "${cur}" "${journal}" || { echo "Could not replace the link ${cur} in the build." >&2; return 1; }
      fi
    done
    file="${cur}/${parts[-1]}"
    case "$(realpath -e "${cur}")/" in
      "${phys}/"*) ;;
      *) echo "Refusing to change ${file}: it isn't inside the build." >&2; return 1 ;;
    esac
    if [ -L "${file}" ]; then
      printf 'link\t%s\t%s\n' "${file}" "$(readlink "${file}")" >> "${journal}" || return 1
    else
      mkdir -p "${backup}" || return 1
      n=$(( n + 1 ))
      cp -p "${file}" "${backup}/${n}" || return 1
      printf 'file\t%s\t%s\n' "${file}" "${backup}/${n}" >> "${journal}" || return 1
    fi
    mv -f "${tmp}" "${file}" || return 1
    changed+=("${rel}")
  done

  if [ "${#changed[@]}" -gt 0 ]; then
    printf 'Next major: core_version_requirement set to ^%s, as CI does, in %s (copies in the build; the module is unchanged)\n' \
      "${major}" "$(printf '%s, ' "${changed[@]}" | sed 's/, $//')"
  fi
}

# Undo ddev_module_developer_variant_amend_next_major for the build (default
# DDEV_MODULE_DEVELOPER_BUILD), from its journal, and release the lock
# (unless <keep-lock>). Safe to call more than once. Returns 1 when something
# couldn't be put back.
#
# Usage: ddev_module_developer_variant_amend_restore [keep-lock]
ddev_module_developer_variant_amend_restore() {
  local build="${DDEV_MODULE_DEVELOPER_BUILD}" journal kind path arg rc=0
  journal="${build}/${_MDV_AMEND_JOURNAL}"
  if [ -n "${build}" ] && [ -f "${journal}" ]; then
    while IFS=$'\t' read -r kind path arg; do
      case "${path}" in
        "${build}/"?*) ;;
        *) continue ;;
      esac
      case "${kind}" in
        link) rm -rf -- "${path}" && ln -s -- "${arg}" "${path}" || rc=1 ;;
        file) if [ -f "${arg}" ]; then mv -f -- "${arg}" "${path}" || rc=1; fi ;;
      esac
    done < <(tac "${journal}")
    if [ "${rc}" -eq 0 ]; then
      rm -rf "${journal}" "${build}/${_MDV_AMEND_BACKUP}" "${build}/.module-developer/tmp/next-major.info.yml"
      rmdir "${build}/.module-developer/tmp" 2>/dev/null
    else
      echo "Could not restore every file the next-major rewrite changed in ${build}. Rebuild it with 'ddev variants build next-major --force'." >&2
    fi
  fi
  if [ "${1:-}" != "keep-lock" ] && [ -n "${_MDV_AMEND_FD}" ]; then
    exec {_MDV_AMEND_FD}>&-
    _MDV_AMEND_FD=""
  fi
  return "${rc}"
}
