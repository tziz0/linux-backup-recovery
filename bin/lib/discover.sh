#!/usr/bin/env bash
# Sourced by backup-now. Finds folders on the data drive that opted in to the
# backup, so the list never goes stale by hand.
#
# Most of a data drive is bulk that can be downloaded again. To back up one
# folder on it, put an empty file called .backup inside. (.nobackup does the
# opposite anywhere: restic skips a folder that holds one.)

# A marked folder bigger than this is more likely a mistake; it is skipped with
# a warning.
MARKED_MAX_MB="${MARKED_MAX_MB:-20480}"

# Drop entries that sit inside another entry; restic would read them twice.
drop_nested() {
  awk '
    { paths[NR] = $0; seen[$0] = 1 }
    END {
      for (i = 1; i <= NR; i++) {
        p = paths[i]; parent = p; nested = 0
        while (sub(/\/[^\/]*$/, "", parent) && parent != "") {
          if (parent in seen) { nested = 1; break }
        }
        if (!nested) print p
      }
    }'
}

discover_marked() {
  [[ -d "$DATA_MOUNT" ]] || return 0
  # A scan that stops on an I/O error still lists what it reached; pass that on
  # and return the failure, so the caller can mark the backup incomplete.
  local found dir mb scan_rc=0
  found="$(find "$DATA_MOUNT" -xdev -type f -name .backup -printf '%h\n')" || scan_rc=$?
  while IFS= read -r dir; do
    [[ -n "$dir" ]] || continue
    mb="$(du -sm -- "$dir" 2>/dev/null | cut -f1)"
    if (( ${mb:-0} > MARKED_MAX_MB )); then
      warn "skipping $dir: ${mb} MB is over MARKED_MAX_MB=$MARKED_MAX_MB"
      scan_rc=1
      continue
    fi
    printf '%s\n' "$dir"
  done < <(sort -u <<<"$found" | drop_nested)
  return "$scan_rc"
}
