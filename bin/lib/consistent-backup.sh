#!/usr/bin/env bash
# Sourced by backup-now. Not executable.

consistent_backup_supported() {
  local btrfs_dev home_dev
  command -v btrfs >/dev/null 2>&1 || return 1
  command -v unshare >/dev/null 2>&1 || return 1
  command -v pivot_root >/dev/null 2>&1 || return 1
  [[ "$(findmnt -no FSTYPE /)" == btrfs ]] || return 1
  btrfs_dev="$(findmnt -no SOURCE / | sed 's/\[.*\]//')"
  home_dev="$(findmnt -no SOURCE /home | sed 's/\[.*\]//')"
  [[ -n "$btrfs_dev" && "$home_dev" == "$btrfs_dev" ]] || return 1
  return 0
}

run_consistent_backup() {
  local btrfs_dev top rc=0 s
  consistent_backup_supported || return 1
  btrfs_dev="$(findmnt -no SOURCE / | sed 's/\[.*\]//')"
  top=/run/lbr-backup-top
  mkdir -p "$top"
  mount -o subvolid=5 "$btrfs_dev" "$top" || return $?

  cleanup_backup_subvols() {
    btrfs subvolume delete "$top/@lbr-root" 2>/dev/null || true
    btrfs subvolume delete "$top/@lbr-home" 2>/dev/null || true
    btrfs subvolume delete "$top/@lbr-log"  2>/dev/null || true
    umount "$top" 2>/dev/null || true
    rmdir "$top" /run/lbr-backup-ns 2>/dev/null || true
  }

  for s in root home log; do
    if [[ -e "$top/@lbr-$s" ]]; then
      btrfs subvolume delete "$top/@lbr-$s" || { rc=$?; cleanup_backup_subvols; return "$rc"; }
    fi
  done
  btrfs subvolume snapshot -r "$top/@"     "$top/@lbr-root" || { rc=$?; cleanup_backup_subvols; return "$rc"; }
  btrfs subvolume snapshot -r "$top/@home" "$top/@lbr-home" || { rc=$?; cleanup_backup_subvols; return "$rc"; }
  btrfs subvolume snapshot -r "$top/@log"  "$top/@lbr-log" || { rc=$?; cleanup_backup_subvols; return "$rc"; }

  unshare --mount --propagation private -- \
    bash -s -- "$btrfs_dev" "$KIT_DIR" "$DATA_MOUNT" "$@" <<'NS' || rc=$?
set -Eeuo pipefail
btrfs_dev="$1"; shift
kit_dir="$1"; shift
data_mount="$1"; shift

mount --make-rprivate /
root=/run/lbr-backup-ns
mkdir -p "$root"
mount -o subvol=@lbr-root,ro "$btrfs_dev" "$root"

mount -t tmpfs tmpfs "$root/run"
mkdir -p "$root/run/kit"
mount --bind "$kit_dir" "$root/run/kit"

mount -o subvol=@lbr-home,ro "$btrfs_dev" "$root/home"
mount -o subvol=@lbr-log,ro  "$btrfs_dev" "$root/var/log"
mount --bind /boot "$root/boot"
# $root is a read-only snapshot: the data mount must already exist there as the
# mountpoint directory. Bound whether it is a mounted drive or (on a machine
# restored without the data drive) a btrfs subvolume, which the snapshot of
# @ shows as empty.
# Do not mkdir — it cannot succeed and would mask this.
if [[ -d "$root$data_mount" && -d "$data_mount" ]]; then
  mount --bind "$data_mount" "$root$data_mount"
fi
mount --bind /proc "$root/proc"
mount --bind /dev  "$root/dev"
mount --bind /sys  "$root/sys"
mount -t tmpfs tmpfs "$root/tmp"

pivot_root "$root" "$root/srv"
cd /
umount -l /srv

export RESTIC_REPOSITORY=/run/kit/restic-repo
export RESTIC_PASSWORD_FILE=/run/kit/restic-password.txt
export RESTIC_CACHE_DIR=/run/kit/restic-cache
exec restic backup "$@"
NS

  cleanup_backup_subvols
  return "$rc"
}
