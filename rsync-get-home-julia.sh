#!/usr/bin/env bash
# ==============================================================================
# Script:      sync-julia-home.sh
# Description: Synchronizes Julia's home directory from remote host `keira` to
#              local destination `/mnt/data/julia` using helper libraries.
# Usage:       sync-julia-home.sh [--dry-run] [-h|--help]
# Dependencies:
#   - bash (v4+ for mapfile and process substitution)
#   - rsync
#   - ~/bin/rsync-lib-core.sh (io_log_info, io_abort, io_safe_rsync)
#   - ~/bin/rsync-lib-exclude.sh (pure_exclude_from_file)
#   - ~/bin/rsync-exclude/julia-home.txt
# Exit Codes:
#   0  Success or --help displayed
#   1  Runtime, validation, argument, or rsync failure
# ==============================================================================

# Fail fast on bad pipelines, unassigned variables, or failed commands
set -euo pipefail

#
# NOTE:
#   sudo rsync -vazPAX --progress --exclude=.cache --exclude=.snapshots --delete $SRC $DES
#   #rm -Rf /home/julia/.cache /home/julia/.snapshots
#
# To run locally on the current machine as user 'julia':
#   sudo -u julia ~julia/bin/sync-julia-home.sh
#   sudo runuser -u julia -w HOME -- /home/julia/bin/sync-julia-home.sh
#
# Example run:
#   [najib@nyxora:~]% sudo su - julia
#   [sudo] password for najib:
#   [julia@nyxora:~]$ ~/bin/rsync-get-home-julia.sh
#

readonly SRC='julia@keira:/home/julia/'
readonly DES='/mnt/data/julia'
#readonly EXCLUDE_FILE="${HOME}/bin/rsync-exclude/julia-home.txt"
#readonly CORE_LIB="${HOME}/bin/rsync-lib-core.sh"
#readonly EXCLUDE_LIB="${HOME}/bin/rsync-lib-exclude.sh"

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"

resolve_asset() {
  local rel_name="$1"
  local fallback_path="$2"

  if [[ -r "${SCRIPT_DIR}/${rel_name}" ]]; then
    printf '%s\n' "${SCRIPT_DIR}/${rel_name}"
  else
    printf '%s\n' "$fallback_path"
  fi
}

readonly CORE_LIB="$(resolve_asset "rsync-lib-core.sh" "${HOME}/bin/rsync-lib-core.sh")"
readonly EXCLUDE_LIB="$(resolve_asset "rsync-lib-exclude.sh" "${HOME}/bin/rsync-lib-exclude.sh")"
readonly EXCLUDE_FILE="$(resolve_asset "rsync-exclude/julia-home.txt" "${HOME}/bin/rsync-exclude/julia-home.txt")"

usage() {
  cat <<'EOF'
Usage: sync-julia-home.sh [OPTIONS]

Synchronize Julia's home directory from remote host `keira` to `/mnt/data/julia`.

Options:
  --dry-run   Perform a trial run with no changes made to the destination.
  -h, --help  Show this help message and exit.

Examples:
  sync-julia-home.sh
  sync-julia-home.sh --dry-run
EOF
}

# --- Import libraries ---------------------------------------------------------
[[ -r "$CORE_LIB" ]] || {
  printf 'ERROR: Core library not readable: %s\n' "$CORE_LIB" >&2
  exit 1
}
[[ -r "$EXCLUDE_LIB" ]] || {
  printf 'ERROR: Exclude library not readable: %s\n' "$EXCLUDE_LIB" >&2
  exit 1
}

# shellcheck source=/dev/null
source "$CORE_LIB"
# shellcheck source=/dev/null
source "$EXCLUDE_LIB"

# --- Pure logic ---------------------------------------------------------------
pure_build_rsync_flags() {
  local exclude_file="$1"
  local common_flags=(-vazPAX --progress --delete)
  local exclude_flags=()

  # Read exclude rules line-by-line; propagate failure if pure_exclude_from_file errors
  if ! mapfile -t exclude_flags < <(pure_exclude_from_file "$exclude_file"); then
    return 1
  fi

  printf '%s\n' "${common_flags[@]}" "${exclude_flags[@]}"
}

# --- Main ---------------------------------------------------------------------
main() {
  local dry_run=false

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --dry-run)
        dry_run=true
        shift
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        io_abort "Unknown option: $1 (run with --help for usage)"
        ;;
    esac
  done

  # Structural and dependency pre-checks before logging active run state
  [[ -n "$SRC" ]] || io_abort "Source path (SRC) is empty"
  [[ -n "$DES" ]] || io_abort "Destination path (DES) is empty"
  [[ -f "$EXCLUDE_FILE" && -r "$EXCLUDE_FILE" ]] || io_abort "Exclude file missing or unreadable: $EXCLUDE_FILE"
  [[ -d "$DES" && -w "$DES" ]] || io_abort "Destination directory missing or not writable: $DES"
  command -v rsync >/dev/null 2>&1 || io_abort "rsync not found in PATH"
  declare -F io_safe_rsync >/dev/null 2>&1 || io_abort "Required function io_safe_rsync not defined in $CORE_LIB"
  declare -F pure_exclude_from_file >/dev/null 2>&1 || io_abort "Required function pure_exclude_from_file not defined in $EXCLUDE_LIB"

  io_log_info "Starting rsync job for Julia's home directory (${SRC} -> ${DES})"
  io_log_info "Using exclude file: $EXCLUDE_FILE"

  local flags=()
  if ! mapfile -t flags < <(pure_build_rsync_flags "$EXCLUDE_FILE"); then
    io_abort "Failed to build rsync flags from exclude file: $EXCLUDE_FILE"
  fi

  if [[ "$dry_run" == true ]]; then
    io_log_info "Running in dry-run mode"
    flags+=("--dry-run")
  fi

  io_log_info "rsync command: rsync ${flags[*]} $SRC $DES"

  if ! io_safe_rsync "${flags[@]}" "$SRC" "$DES"; then
    io_abort "rsync failed for ${SRC} -> ${DES}"
  fi

  io_log_info "rsync completed successfully"
}

main "$@"
