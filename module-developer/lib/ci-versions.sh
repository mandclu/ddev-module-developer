#!/usr/bin/env bash
#ddev-generated
# shellcheck disable=SC2034  # DDEV_MODULE_DEVELOPER_* state is read by the commands that source this file.

# Resolve the Drupal GitLab Templates variants for a module: which variants the
# active .gitlab-ci.yml opts into, and the Drupal core constraint, PHP version
# and stability CI would use for each.
#
# Sourced by commands after init.sh. It reads .gitlab-ci.yml (and the upstream
# variable files, which have the same `variables:` shape) only through
# init.sh's readers:
#
#   # shellcheck source=../../module-developer/lib/ci-versions.sh
#   source /mnt/ddev_config/module-developer/lib/ci-versions.sh
#
# Usage:
#
#   ddev_module_developer_ci_versions_load "${CI_YML}"   # once; CI_YML may be empty
#   ddev_module_developer_ci_versions_rows               # one TSV row per variant
#
# The CORE_* and PHP labels are literals in upstream's
# includes/include.drupalci.hidden-variables.yml, edited by hand by the
# maintainers, so nothing here hard-codes a version: both upstream variable
# files are downloaded for the resolved templates ref and cached in the builds
# volume. What *is* written down here is the shape of the composer variant
# jobs in includes/include.drupalci.main.yml (job names, which variable each
# job sets, the rules that suppress a variant, and which variants have a
# phpstan and a phpunit job), as read at the default-ref
# tag, commit 36d594cc8b6f87c47685cbcdd5e5629b07c795ab (December 2026).

# Mount point of the project-scoped builds volume
# (docker-compose.module-developer.yaml). Overridable for testing.
: "${DDEV_MODULE_DEVELOPER_DATA_DIR:=/var/lib/module-developer}"

# ---------------------------------------------------------------------------
# Upstream job shapes (includes/include.drupalci.main.yml @ 36d594cc)
# ---------------------------------------------------------------------------

# Variant names, in the order main.yml defines the composer jobs.
DDEV_MODULE_DEVELOPER_VARIANTS=(current max-php previous-minor previous-major next-minor next-major)

declare -A _MD_VARIANT_JOB=(
  [current]="composer"
  [max-php]="composer (max PHP version)"
  [previous-minor]="composer (previous minor)"
  [previous-major]="composer (previous major)"
  [next-minor]="composer (next minor)"
  [next-major]="composer (next major)"
)

# The opt-in variable each job's `.opt-in-*-rule` tests.
declare -A _MD_VARIANT_OPT_IN=(
  [current]="OPT_IN_TEST_CURRENT"
  [max-php]="OPT_IN_TEST_MAX_PHP"
  [previous-minor]="OPT_IN_TEST_PREVIOUS_MINOR"
  [previous-major]="OPT_IN_TEST_PREVIOUS_MAJOR"
  [next-minor]="OPT_IN_TEST_NEXT_MINOR"
  [next-major]="OPT_IN_TEST_NEXT_MAJOR"
)

# The CORE_* variable whose blank value suppresses the variant (the
# `|| $CORE_… == ""` half of its `.opt-in-*-rule`). current and max PHP have
# none; max PHP has `.check-max-php-version-rule` instead.
declare -A _MD_VARIANT_BLANK_CHECK=(
  [previous-minor]="CORE_PREVIOUS_MINOR"
  [previous-major]="CORE_PREVIOUS_STABLE"
  [next-minor]="CORE_NEXT_MINOR"
  [next-major]="CORE_MAJOR_DEVELOPMENT"
)

# The phpstan and phpunit jobs main.yml defines for each variant (`phpstan
# (next minor)` etc.; plain `phpstan` / `phpunit` for current). Previous minor
# has no phpstan job.
declare -A _MD_VARIANT_TOOLS=(
  [current]="phpstan phpunit"
  [max-php]="phpstan phpunit"
  [previous-minor]="phpunit"
  [previous-major]="phpstan phpunit"
  [next-minor]="phpstan phpunit"
  [next-major]="phpstan phpunit"
)

# Each composer job's own `variables:` (only the ones that affect versions).
# Values are variable *references*, exactly as upstream writes them.
_md_template_job_vars() {
  case "$1" in
    current)        printf '%s\t%s\n' DRUPAL_CORE '$CORE_STABLE' ;;
    max-php)        printf '%s\t%s\n' PHP_VERSION '$CORE_PHP_MAX' DRUPAL_CORE '$CORE_STABLE' ;;
    previous-minor) printf '%s\t%s\n' DRUPAL_CORE '$CORE_PREVIOUS_MINOR' ;;
    previous-major) printf '%s\t%s\n' PHP_VERSION '$CORE_PREVIOUS_PHP_MIN' DRUPAL_CORE '$CORE_PREVIOUS_STABLE' ;;
    next-minor)     printf '%s\t%s\n' DRUPAL_CORE '$CORE_NEXT_MINOR' MINIMUM_STABILITY_OVERRIDE 'dev' ;;
    next-major)     printf '%s\t%s\n' PHP_VERSION '$CORE_NEXT_PHP_MIN' DRUPAL_CORE '$CORE_MAJOR_DEVELOPMENT' MINIMUM_STABILITY_OVERRIDE 'dev' ;;
  esac
}

# main.yml's own global `variables:` that the composer jobs inherit.
_md_template_global_vars() {
  printf '%s\t%s\n' PHP_VERSION '$_TARGET_PHP' DRUPAL_CORE '$CORE_STABLE'
}

# Upstream files downloaded per ref, and where they live in the repository.
_MD_UPSTREAM_FILES=(hidden-variables variables)
_md_upstream_path() { printf 'includes/include.drupalci.%s.yml' "$1"; }

# ---------------------------------------------------------------------------
# State filled in by ddev_module_developer_ci_versions_load
# ---------------------------------------------------------------------------

DDEV_MODULE_DEVELOPER_TEMPLATES_REPO=""
DDEV_MODULE_DEVELOPER_TEMPLATES_REF=""
# Where the ref came from: "include: ref:" or "default".
DDEV_MODULE_DEVELOPER_TEMPLATES_REF_SOURCE=""
# "_GITLAB_TEMPLATES_REF: main" (etc.) when the file sets variables CI ignores
# in push and merge-request pipelines; blank otherwise.
DDEV_MODULE_DEVELOPER_TEMPLATES_IGNORED=""
# downloaded | cached | offline-cache | unavailable
DDEV_MODULE_DEVELOPER_UPSTREAM_STATUS=""
# Epoch seconds the upstream files were fetched (blank when unavailable).
DDEV_MODULE_DEVELOPER_UPSTREAM_FETCHED_AT=""
# Why a download failed, or why the cache couldn't be used/written.
DDEV_MODULE_DEVELOPER_UPSTREAM_NOTE=""

declare -A _MD_UPSTREAM_VARS=()
declare -A _MD_PROJECT_VARS=()

# ---------------------------------------------------------------------------
# Templates repo and ref
# ---------------------------------------------------------------------------

# Expand a value that is a single variable reference ($NAME or ${NAME}) using
# the active file's top-level variables; print other values unchanged.
_md_deref_ci_var() {
  local file="$1" value="$2" name
  if [[ "${value}" =~ ^\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?$ ]]; then
    name="${BASH_REMATCH[1]}"
    ddev_module_developer_ci_var "${file}" "${name}"
  else
    printf '%s' "${value}"
  fi
}

# Resolve the templates repo and ref for the active file the way a push or
# merge-request pipeline on git.drupalcode.org does:
#   1. a literal `ref:` on the gitlab_templates `include:` entry (a `project:`
#      include, or a `remote:` URL of the form …/<repo>/-/raw/<ref>/includes/…)
#   2. default-ref
# The repo resolves the same way (the include's `project:` or remote URL, then
# project/gitlab_templates), so an issue-fork include is downloaded from the
# fork.
#
# _GITLAB_TEMPLATES_REF / _GITLAB_TEMPLATES_REPO set in .gitlab-ci.yml are
# ignored, as upstream's include.drupalci.variables.yml documents: "Only to be
# used in manual, triggered, downstream or scheduled pipelines, otherwise
# ignored due to the priority of global variables". The template's
# `ref: $_GITLAB_TEMPLATES_REF` therefore means default-ref. When the file
# sets either variable, DDEV_MODULE_DEVELOPER_TEMPLATES_IGNORED says so.
# Another `$VAR` in the include is expanded from the file's top-level
# variables.
_md_resolve_templates_ref() {
  local file="$1" ref="" repo="" source="" project inc_ref remote value name ignored=""

  for name in _GITLAB_TEMPLATES_REF _GITLAB_TEMPLATES_REPO; do
    value="$(ddev_module_developer_ci_var "${file}" "${name}")"
    [ -z "${value}" ] || ignored+="${ignored:+, }${name}: ${value}"
  done

  while IFS='|' read -r project inc_ref remote; do
    if [ -n "${project}" ]; then
      case "${project}" in
        '$_GITLAB_TEMPLATES_REPO' | '${_GITLAB_TEMPLATES_REPO}') project="" ;;
        */gitlab_templates*) ;;
        *) continue ;;
      esac
      case "${inc_ref}" in
        '$_GITLAB_TEMPLATES_REF' | '${_GITLAB_TEMPLATES_REF}') inc_ref="" ;;
        *) inc_ref="$(_md_deref_ci_var "${file}" "${inc_ref}")" ;;
      esac
    elif [[ "${remote}" =~ /([^/]+/gitlab_templates[^/]*)/-/raw/([^/]+)/includes/ ]]; then
      project="${BASH_REMATCH[1]}"
      inc_ref="${BASH_REMATCH[2]}"
    else
      continue
    fi
    if [ -n "${project}" ] && [ "${project#\$}" = "${project}" ]; then
      repo="${project}"
    fi
    if [ -n "${inc_ref}" ] && [ "${inc_ref#\$}" = "${inc_ref}" ]; then
      ref="${inc_ref}"
      source="include: ref:"
    fi
    break
  done < <(ddev_module_developer_ci_includes "${file}")

  DDEV_MODULE_DEVELOPER_TEMPLATES_REPO="${repo:-project/gitlab_templates}"
  DDEV_MODULE_DEVELOPER_TEMPLATES_REF="${ref:-default-ref}"
  DDEV_MODULE_DEVELOPER_TEMPLATES_REF_SOURCE="${source:-default}"
  DDEV_MODULE_DEVELOPER_TEMPLATES_IGNORED="${ignored}"
}

# ---------------------------------------------------------------------------
# Download and cache
# ---------------------------------------------------------------------------

# Cache TTL in hours (MODULE_DEVELOPER_UPSTREAM_CACHE_TTL, default 24). 0 means
# download on every run (the cache is then only an offline fallback).
_md_cache_ttl_seconds() {
  local hours="${MODULE_DEVELOPER_UPSTREAM_CACHE_TTL:-24}"
  [[ "${hours}" =~ ^[0-9]+$ ]] || hours=24
  echo $(( hours * 3600 ))
}

_md_cache_dir() {
  # One directory per repo and ref; "/" in either becomes "--".
  local key="${DDEV_MODULE_DEVELOPER_TEMPLATES_REPO//\//--}@${DDEV_MODULE_DEVELOPER_TEMPLATES_REF//\//--}"
  printf '%s/cache/upstream/%s' "${DDEV_MODULE_DEVELOPER_DATA_DIR}" "${key}"
}

_md_cache_complete() {
  local dir="$1" name
  [ -f "${dir}/fetched-at" ] || return 1
  for name in "${_MD_UPSTREAM_FILES[@]}"; do
    [ -f "${dir}/${name}.yml" ] || return 1
  done
}

# Download the upstream files for the resolved ref into <dir>. Prints the
# first error on failure. MODULE_DEVELOPER_TEMPLATES_BASE_URL (test-only; may
# be file://) replaces https://git.drupalcode.org.
_md_download_upstream() {
  local dir="$1" base name url err
  base="${MODULE_DEVELOPER_TEMPLATES_BASE_URL:-https://git.drupalcode.org}"
  base="${base%/}"
  for name in "${_MD_UPSTREAM_FILES[@]}"; do
    url="${base}/${DDEV_MODULE_DEVELOPER_TEMPLATES_REPO}/-/raw/${DDEV_MODULE_DEVELOPER_TEMPLATES_REF}/$(_md_upstream_path "${name}")"
    if ! err="$(curl -fsSL --connect-timeout "${DDEV_MODULE_DEVELOPER_CONNECT_TIMEOUT:-5}" \
        --max-time "${DDEV_MODULE_DEVELOPER_MAX_TIME:-30}" -o "${dir}/${name}.yml" "${url}" 2>&1)"; then
      printf 'could not download %s: %s' "${url}" "${err##*curl: }"
      return 1
    fi
    if ! yq 'true' "${dir}/${name}.yml" >/dev/null 2>&1; then
      printf '%s is not valid YAML' "${url}"
      return 1
    fi
  done
}

# Read the upstream files in <dir> into _MD_UPSTREAM_VARS. hidden-variables.yml
# first, then variables.yml, as upstream's include order has it.
_md_read_upstream() {
  local dir="$1" name key value
  for name in "${_MD_UPSTREAM_FILES[@]}"; do
    while IFS=$'\t' read -r key value; do
      _MD_UPSTREAM_VARS["${key}"]="${value}"
    done < <(ddev_module_developer_ci_vars "${dir}/${name}.yml")
  done
}

# Fill _MD_UPSTREAM_VARS from the cache or a fresh download, and set
# DDEV_MODULE_DEVELOPER_UPSTREAM_STATUS / _FETCHED_AT / _NOTE.
_md_load_upstream() {
  local cache now ttl fetched tmp err
  cache="$(_md_cache_dir)"
  now="$(date +%s)"
  ttl="$(_md_cache_ttl_seconds)"

  if _md_cache_complete "${cache}"; then
    fetched="$(cat "${cache}/fetched-at" 2>/dev/null)"
    [[ "${fetched}" =~ ^[0-9]+$ ]] || fetched=0
    if [ "${ttl}" -gt 0 ] && [ $(( now - fetched )) -lt "${ttl}" ]; then
      _md_read_upstream "${cache}"
      DDEV_MODULE_DEVELOPER_UPSTREAM_STATUS="cached"
      DDEV_MODULE_DEVELOPER_UPSTREAM_FETCHED_AT="${fetched}"
      return 0
    fi
  fi

  tmp="$(mktemp -d)"
  if err="$(_md_download_upstream "${tmp}")"; then
    _md_read_upstream "${tmp}"
    DDEV_MODULE_DEVELOPER_UPSTREAM_STATUS="downloaded"
    DDEV_MODULE_DEVELOPER_UPSTREAM_FETCHED_AT="${now}"
    if [ ! -d "${DDEV_MODULE_DEVELOPER_DATA_DIR}" ]; then
      DDEV_MODULE_DEVELOPER_UPSTREAM_NOTE="not cached: the builds volume isn't mounted at ${DDEV_MODULE_DEVELOPER_DATA_DIR} (run 'ddev restart')"
    elif mkdir -p "${cache}" 2>/dev/null \
        && cp "${tmp}"/*.yml "${cache}/" 2>/dev/null \
        && echo "${now}" > "${cache}/fetched-at" 2>/dev/null; then
      :
    else
      DDEV_MODULE_DEVELOPER_UPSTREAM_NOTE="not cached: ${DDEV_MODULE_DEVELOPER_DATA_DIR} isn't writable"
    fi
    rm -rf "${tmp}"
    return 0
  fi
  rm -rf "${tmp}"

  DDEV_MODULE_DEVELOPER_UPSTREAM_NOTE="${err}"
  if _md_cache_complete "${cache}"; then
    fetched="$(cat "${cache}/fetched-at" 2>/dev/null)"
    [[ "${fetched}" =~ ^[0-9]+$ ]] || fetched=0
    _md_read_upstream "${cache}"
    DDEV_MODULE_DEVELOPER_UPSTREAM_STATUS="offline-cache"
    DDEV_MODULE_DEVELOPER_UPSTREAM_FETCHED_AT="${fetched}"
  else
    DDEV_MODULE_DEVELOPER_UPSTREAM_STATUS="unavailable"
    DDEV_MODULE_DEVELOPER_UPSTREAM_FETCHED_AT=""
  fi
}

# ---------------------------------------------------------------------------
# Variable resolution, GitLab-style
# ---------------------------------------------------------------------------

# Look up a variable as a composer job sees it, unexpanded. Precedence, lowest
# first: upstream files, main.yml's globals, the project's top-level
# variables, the template job's variables, the project's variables for the
# same job. (In GitLab a job's variables beat every global one, so a project's
# top-level DRUPAL_CORE doesn't reach the composer jobs, which all set their
# own; a job-level override in the project's file does.)
#
# Usage: _md_raw_var <variant> <NAME>     (variant may be empty: globals only)
_md_raw_var() {
  local variant="$1" name="$2" key value found=""

  if [ -n "${variant}" ]; then
    value="${_MD_PROJECT_VARS["${variant}|${name}"]+x}"
    if [ -n "${value}" ]; then printf '%s' "${_MD_PROJECT_VARS["${variant}|${name}"]}"; return 0; fi
    while IFS=$'\t' read -r key value; do
      if [ "${key}" = "${name}" ]; then printf '%s' "${value}"; return 0; fi
    done < <(_md_template_job_vars "${variant}")
  fi
  if [ -n "${_MD_PROJECT_VARS["|${name}"]+x}" ]; then
    printf '%s' "${_MD_PROJECT_VARS["|${name}"]}"; return 0
  fi
  while IFS=$'\t' read -r key value; do
    if [ "${key}" = "${name}" ]; then printf '%s' "${value}"; found=1; break; fi
  done < <(_md_template_global_vars)
  [ -n "${found}" ] && return 0
  if [ -n "${_MD_UPSTREAM_VARS["${name}"]+x}" ]; then
    printf '%s' "${_MD_UPSTREAM_VARS["${name}"]}"; return 0
  fi
  return 1
}

# Expand $NAME / ${NAME} references recursively (as GitLab does for
# variables), "$$" being a literal "$". Unknown variables expand to nothing.
# Usage: _md_expand <variant> <value> [<depth>]
_md_expand() {
  local variant="$1" value="$2" depth="${3:-0}" out="" name ref
  if [ "${depth}" -gt 10 ]; then printf '%s' "${value}"; return 0; fi
  while [ -n "${value}" ]; do
    if [[ "${value}" =~ ^([^\$]*)\$\$(.*)$ ]]; then
      out+="${BASH_REMATCH[1]}\$"
      value="${BASH_REMATCH[2]}"
    elif [[ "${value}" =~ ^([^\$]*)\$\{([A-Za-z_][A-Za-z0-9_]*)\}(.*)$ ]] \
      || [[ "${value}" =~ ^([^\$]*)\$([A-Za-z_][A-Za-z0-9_]*)(.*)$ ]]; then
      out+="${BASH_REMATCH[1]}"
      name="${BASH_REMATCH[2]}"
      value="${BASH_REMATCH[3]}"
      if ref="$(_md_raw_var "${variant}" "${name}")"; then
        out+="$(_md_expand "${variant}" "${ref}" $(( depth + 1 )))"
      fi
    else
      out+="${value}"
      value=""
    fi
  done
  printf '%s' "${out}"
}

# Print a variable's expanded value as a variant's composer job sees it, or as
# the pipeline's globals have it when <variant> is empty. Returns 1 when the
# variable is defined nowhere.
#
# Usage: ddev_module_developer_ci_versions_var <variant|""> <NAME>
ddev_module_developer_ci_versions_var() {
  local raw
  raw="$(_md_raw_var "$1" "$2")" || return 1
  _md_expand "$1" "${raw}"
}

# ---------------------------------------------------------------------------
# Public entry points
# ---------------------------------------------------------------------------

# Resolve the templates ref, load upstream (cache or download) and the active
# file's overrides. <ci_yml> may be empty (no active file: upstream defaults).
#
# Usage: ddev_module_developer_ci_versions_load <ci_yml>
ddev_module_developer_ci_versions_load() {
  local file="$1" variant key value

  _MD_UPSTREAM_VARS=()
  _MD_PROJECT_VARS=()
  DDEV_MODULE_DEVELOPER_UPSTREAM_NOTE=""

  _md_resolve_templates_ref "${file}"
  _md_load_upstream

  while IFS=$'\t' read -r key value; do
    _MD_PROJECT_VARS["|${key}"]="${value}"
  done < <(ddev_module_developer_ci_vars "${file}")
  for variant in "${DDEV_MODULE_DEVELOPER_VARIANTS[@]}"; do
    while IFS=$'\t' read -r key value; do
      _MD_PROJECT_VARS["${variant}|${key}"]="${value}"
    done < <(ddev_module_developer_ci_job_vars "${file}" "${_MD_VARIANT_JOB[${variant}]}")
  done
}

# Print one row per variant, tab-separated:
#
#   name  job  opted_in  core  php  stability  skip_reason
#
# - opted_in: 1, 0, or "?" when neither the project nor upstream says.
# - core / php: "?" when upstream is unavailable and the project doesn't set
#   them itself.
# - stability: MINIMUM_STABILITY_OVERRIDE, or "-" when the job doesn't set one.
# - skip_reason: why CI wouldn't run the variant even when opted in, or why it
#   can't run here; blank when nothing stops it. "upstream versions
#   unavailable" when nothing could be downloaded or read from the cache.
ddev_module_developer_ci_versions_rows() {
  local variant job opt core php stability reason check min max raw_php
  for variant in "${DDEV_MODULE_DEVELOPER_VARIANTS[@]}"; do
    job="${_MD_VARIANT_JOB[${variant}]}"
    opt="$(ddev_module_developer_ci_versions_var "${variant}" "${_MD_VARIANT_OPT_IN[${variant}]}")" || opt="?"
    [ "${opt}" = "1" ] || [ "${opt}" = "?" ] || opt=0
    core="$(ddev_module_developer_ci_versions_var "${variant}" DRUPAL_CORE)"
    php="$(ddev_module_developer_ci_versions_var "${variant}" PHP_VERSION)"
    stability="$(ddev_module_developer_ci_versions_var "${variant}" MINIMUM_STABILITY_OVERRIDE)"
    [ -n "${stability}" ] || stability="-"
    reason=""

    if [ "${DDEV_MODULE_DEVELOPER_UPSTREAM_STATUS}" = "unavailable" ]; then
      # Without upstream every CORE_*/PHP reference expands to nothing; only
      # literal values the project set itself are known.
      [ -n "${core}" ] || core="?"
      [ -n "${php}" ] || php="?"
      reason="upstream versions unavailable"
    else
      check="${_MD_VARIANT_BLANK_CHECK[${variant}]:-}"
      if [ -n "${check}" ] && [ -z "$(ddev_module_developer_ci_versions_var "${variant}" "${check}")" ]; then
        reason="${check} is blank"
      elif [ "${variant}" = "max-php" ]; then
        # .check-max-php-version-rule: suppressed when CORE_PHP_MIN equals
        # CORE_PHP_MAX and the job's PHP_VERSION is still one of the
        # template's references (not a project override).
        min="$(ddev_module_developer_ci_versions_var "${variant}" CORE_PHP_MIN)"
        max="$(ddev_module_developer_ci_versions_var "${variant}" CORE_PHP_MAX)"
        raw_php="$(_md_raw_var "${variant}" PHP_VERSION)"
        if [ "${min}" = "${max}" ] && { [ "${raw_php}" = '$_TARGET_PHP' ] || [ "${raw_php}" = '$CORE_PHP_MAX' ]; }; then
          reason="CORE_PHP_MAX equals CORE_PHP_MIN (${min})"
        fi
      fi
      if [ -z "${reason}" ] && [ -z "${core}" ]; then
        reason="DRUPAL_CORE is blank"
      fi
      if [ -z "${reason}" ]; then
        if [ -z "${php}" ]; then
          reason="PHP_VERSION is blank"
        elif ! command -v "php${php}" >/dev/null 2>&1; then
          reason="PHP ${php} not in image"
        fi
      fi
      [ -n "${core}" ] || core="-"
      [ -n "${php}" ] || php="-"
    fi

    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
      "${variant}" "${job}" "${opt}" "${core}" "${php}" "${stability}" "${reason}"
  done
}

# Print the phpstan / phpunit jobs main.yml defines for <variant>, one per
# line as `tool<TAB>job name`, e.g. `phpstan<TAB>phpstan (next minor)`. The job
# name is the tool plus the composer job's suffix.
#
# Usage: ddev_module_developer_ci_versions_jobs <variant>
ddev_module_developer_ci_versions_jobs() {
  local variant="$1" composer_job tool suffix=""
  composer_job="${_MD_VARIANT_JOB[${variant}]:-}"
  [ -n "${composer_job}" ] || return 1
  case "${composer_job}" in
    *" ("*) suffix=" (${composer_job#* (}" ;;
  esac
  for tool in ${_MD_VARIANT_TOOLS[${variant}]}; do
    printf '%s\t%s%s\n' "${tool}" "${tool}" "${suffix}"
  done
}

# Print a one-line description of where the upstream versions came from.
ddev_module_developer_ci_versions_source() {
  local when="" age failure="OFFLINE"
  # An HTTP error (e.g. 404 for a ref that doesn't exist) isn't "offline".
  case "${DDEV_MODULE_DEVELOPER_UPSTREAM_NOTE}" in
    *"returned error"*) failure="DOWNLOAD FAILED" ;;
  esac
  if [ -n "${DDEV_MODULE_DEVELOPER_UPSTREAM_FETCHED_AT}" ]; then
    when="$(date -u -d "@${DDEV_MODULE_DEVELOPER_UPSTREAM_FETCHED_AT}" '+%Y-%m-%d %H:%M UTC' 2>/dev/null)"
    age=$(( $(date +%s) - DDEV_MODULE_DEVELOPER_UPSTREAM_FETCHED_AT ))
  fi
  case "${DDEV_MODULE_DEVELOPER_UPSTREAM_STATUS}" in
    downloaded)
      printf 'downloaded just now'
      [ -z "${DDEV_MODULE_DEVELOPER_UPSTREAM_NOTE}" ] || printf ' (%s)' "${DDEV_MODULE_DEVELOPER_UPSTREAM_NOTE}"
      ;;
    cached)
      printf 'cached, downloaded %s (%s ago)' "${when}" "$(_md_human_age "${age}")"
      ;;
    offline-cache)
      printf '%s, using the cache from %s (%s ago); %s' "${failure}" "${when}" "$(_md_human_age "${age}")" "${DDEV_MODULE_DEVELOPER_UPSTREAM_NOTE}"
      ;;
    unavailable)
      printf '%s and nothing cached, so versions are unknown; %s' "${failure}" "${DDEV_MODULE_DEVELOPER_UPSTREAM_NOTE}"
      ;;
  esac
}

_md_human_age() {
  local s="$1"
  if [ "${s}" -lt 60 ]; then printf '%ss' "${s}"
  elif [ "${s}" -lt 3600 ]; then printf '%sm' $(( s / 60 ))
  elif [ "${s}" -lt 172800 ]; then printf '%sh' $(( s / 3600 ))
  else printf '%sd' $(( s / 86400 ))
  fi
}
