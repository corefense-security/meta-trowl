#!/usr/bin/env bash
# Writes the trowl class settings for action.yml. It runs outside GitHub too, so the action can
# be tested locally: set the TROWL_GHA_* variables and run it from the workspace.
#
#   TROWL_GHA_BUILD_DIR=build TROWL_GHA_ALWAYS=1 scripts/gha-configure.sh
#
# The settings sit between two marker lines. A second run replaces that block instead of
# adding another, so a build dir kept between CI runs doesn't pile up copies.
set -euo pipefail

begin="# >>> meta-trowl GitHub action"
end="# <<< meta-trowl GitHub action"

die() { echo "::error title=meta-trowl::$*" >&2; exit 1; }

# The values end up inside double quotes in BitBake configuration, so a quote, backslash or
# newline could break out of them.
check_flag() {
  case "$2" in ""|0|1) ;; *) die "$1 must be 0 or 1, got \"$2\"" ;; esac
}
check_path() {
  case "$2" in *'"'*|*\\*|*$'\n'*) die "$1 has a quote, backslash or newline: $2" ;; esac
}

check_flag scan "${TROWL_GHA_SCAN:-}"
check_flag always "${TROWL_GHA_ALWAYS:-}"
check_flag llm "${TROWL_GHA_LLM:-}"
check_path kernel_tree "${TROWL_GHA_KERNEL_TREE:-}"
check_path kernel_config "${TROWL_GHA_KERNEL_CONFIG:-}"
check_path report_dir "${TROWL_GHA_REPORT_DIR:-}"
check_path layer_dir "${TROWL_GHA_LAYER_DIR:-}"

# The settings, one per line. An empty input writes nothing, so the class's ??= default, or a
# value the build's own configuration sets, stays.
settings() {
  echo 'INHERIT:append = " trowl"'
  local var val
  for var in SCAN ALWAYS KERNEL_TREE KERNEL_CONFIG LLM REPORT_DIR; do
    val="TROWL_GHA_$var"
    [ -z "${!val:-}" ] || printf 'TROWL_%s = "%s"\n' "$var" "${!val}"
  done
}

# remove_block <file>: drop an earlier run's block.
remove_block() {
  [ -f "$1" ] || return 0
  local tmp
  tmp="$(mktemp)"
  awk -v b="$begin" -v e="$end" '$0 == b {skip = 1} !skip {print} $0 == e {skip = 0}' "$1" > "$tmp"
  cat "$tmp" > "$1"
  rm -f "$tmp"
}

# has_trowl_layer <bblayers.conf>: a listed layer already defines the trowl collection.
# Layers named through variables such as ${TOPDIR} aren't expanded, so they aren't seen.
has_trowl_layer() {
  local dir
  while read -r dir; do
    if [ -f "$dir/conf/layer.conf" ] && grep -qE '^BBFILE_COLLECTIONS.*"trowl"' "$dir/conf/layer.conf"; then
      return 0
    fi
  done < <(grep -oE '/[^" ]+' "$1")
  return 1
}

out="${GITHUB_OUTPUT:-/dev/null}"

if [ -n "${TROWL_GHA_KAS_FILE:-}" ]; then
  # kas sorts local_conf_header entries by key, so "trowl-gha" lands after a "trowl" entry
  # (AGL's) and wins over it.
  mkdir -p "$(dirname "$TROWL_GHA_KAS_FILE")"
  {
    echo "# Written by the meta-trowl GitHub action. Append it to the kas chain after meta-trowl."
    echo "header:"
    echo "  version: 14"
    echo "local_conf_header:"
    echo "  trowl-gha: |"
    settings | sed 's/^/    /'
  } > "$TROWL_GHA_KAS_FILE"
  echo "meta-trowl: wrote $TROWL_GHA_KAS_FILE"
  cat "$TROWL_GHA_KAS_FILE"
  echo "conf_file=$(realpath "$TROWL_GHA_KAS_FILE")" >> "$out"
  exit 0
fi

conf="${TROWL_GHA_BUILD_DIR:-build}/conf"
[ -f "$conf/local.conf" ] || die "$conf/local.conf isn't there. Set up the build dir before this step, or use kas_file"
[ -f "$conf/bblayers.conf" ] || die "$conf/bblayers.conf isn't there. Set up the build dir before this step"

remove_block "$conf/bblayers.conf"
if has_trowl_layer "$conf/bblayers.conf"; then
  echo "meta-trowl: the layer is already in $conf/bblayers.conf"
else
  # Default to the meta-trowl checkout this script is in.
  layer="$(realpath "${TROWL_GHA_LAYER_DIR:-$(dirname "$0")/..}")"
  [ -f "$layer/conf/layer.conf" ] || die "layer_dir $layer isn't a layer"
  printf '%s\nBBLAYERS += "%s"\n%s\n' "$begin" "$layer" "$end" >> "$conf/bblayers.conf"
  echo "meta-trowl: added $layer to $conf/bblayers.conf"
fi

remove_block "$conf/local.conf"
{ echo "$begin"; settings; echo "$end"; } >> "$conf/local.conf"
echo "meta-trowl: settings in $conf/local.conf"
settings
echo "conf_file=$(realpath "$conf/local.conf")" >> "$out"
