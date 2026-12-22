#!/usr/bin/env bash
# End-to-end test: back up a small Arch system, restore it into scratch roots for
# two kinds of hardware, then damage the repository and expect that to be caught.
#
# Run it only in a disposable Arch container or VM, as root. It creates a user,
# writes to /etc and /usr and deletes files:
#
#   podman run --rm --tmpfs /mnt/data -v "$PWD:/src:ro" \
#     docker.io/library/archlinux:latest bash /src/tests/e2e.sh
#
# The tmpfs stands in for a second drive.
set -Eeuo pipefail

[[ $EUID == 0 ]] || { echo "run as root in a disposable container" >&2; exit 2; }
[[ -f /run/.containerenv || -f /.dockerenv || "${CI:-}" == true ]] || {
  echo "this does not look like a container; refusing to run" >&2; exit 2; }

SRC="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
U=demo
KIT="/home/$U/linux-backup-recovery"
export TEST_BASE=/var/tmp/restore-test
export SUDO_USER="$U"

section() { printf '\n##### %s\n' "$*"; }
fail() { printf 'E2E FAIL: %s\n' "$*" >&2; exit 1; }

mountpoint -q /mnt/data || { echo "mount a tmpfs at /mnt/data (see the header)" >&2; exit 2; }

section "prepare a small system"
pacman -Syu --noconfirm --needed restic rsync jq sudo procps-ng diffutils >/dev/null
id "$U" >/dev/null 2>&1 || useradd -m "$U"
mkdir -p /mnt/data "$KIT"
cp -a "$SRC"/{backup-now,restore-now,bin,config,systemd} "$KIT/"

# User data, a cache that must be left out, and a marked folder on the "data drive".
install -d -m 700 "/home/$U/.ssh" "/home/$U/.config/app" \
  "/home/$U/.config/autostart" "/home/$U/.cache/app"
echo 'fake key for the test' >"/home/$U/.ssh/id_example"
echo 'theme=dark' >"/home/$U/.config/app/settings.conf"
echo '[Desktop Entry]' >"/home/$U/.config/autostart/app.desktop"
echo junk >"/home/$U/.cache/app/blob"
mkdir -p /mnt/data/projects /mnt/data/downloads
touch /mnt/data/projects/.backup
echo report >/mnt/data/projects/report.txt
echo bulk >/mnt/data/downloads/big.iso
# System state: hardware-specific, hand-installed and machine-identity files.
mkdir -p /etc/modprobe.d /etc/tlp.d /etc/thermald /usr/local/bin /usr/lib/systemd/system-sleep
echo 'options nvidia NVreg_DynamicPowerManagement=0x02' >/etc/modprobe.d/nvidia-power.conf
echo 'CPU_BOOST_ON_BAT=0' >/etc/tlp.d/10-battery.conf
echo '<ThermalConfiguration/>' >/etc/thermald/thermal-conf.xml
echo '#!/bin/sh' >/usr/local/bin/site-tool
echo '#!/bin/sh' >/usr/lib/systemd/system-sleep/50-example
echo '# UUID=old-disk / ext4 defaults 0 1' >>/etc/fstab
cat >>"$KIT/config/coverage.txt" <<'ROWS'
keep ~/.ssh/id_example
keep ~/.config/app/settings.conf
keep /usr/local/bin/site-tool
keep /mnt/data/projects/report.txt
drop /mnt/data/downloads
usr /usr/lib/systemd/system-sleep/50-example
hw nvidia /etc/modprobe.d/nvidia-power.conf
hw laptop /etc/tlp.d/10-battery.conf
hw intel_cpu /etc/thermald
ROWS
chown -R "$U:$U" "/home/$U"

section "first backup"
"$KIT/backup-now" --live --no-mirror
section "second backup after a change"
echo 'theme=light' >"/home/$U/.config/app/settings.conf"
"$KIT/backup-now" --live --no-mirror
[[ "$(grep -cP '\tbackup\tok\t' "$KIT/state/history.tsv")" == 2 ]] || fail "expected two good backups in the history"

section "verify the repository and coverage"
"$KIT/bin/verify-backup" --full

section "restore for two other machines"
"$KIT/bin/test-restore" amd-desktop intel-laptop
for p in amd-desktop intel-laptop; do
  grep -qx 'theme=light' "$TEST_BASE/$p/home/$U/.config/app/settings.conf" || fail "$p: not the newest version"
done

section "a missing coverage row must fail"
echo 'keep ~/.config/never-existed' >>"$KIT/config/coverage.txt"
if "$KIT/bin/verify-backup" >/tmp/verify.log 2>&1; then fail "verify-backup missed an absent path"; fi
grep -q 'missing /home/demo/.config/never-existed' /tmp/verify.log || { tail -5 /tmp/verify.log; fail "failed for another reason"; }
sed -i '$d' "$KIT/config/coverage.txt"

section "a damaged repository must fail"
pack="$(find "$KIT/restic-repo/data" -type f -size +4k | head -n 1)"
chmod u+w "$pack"
printf 'damage' | dd of="$pack" bs=1 seek=100 conv=notrunc status=none
if "$KIT/bin/verify-backup" --full >/tmp/verify.log 2>&1; then fail "verify-backup missed a damaged pack"; fi
grep -qiE 'hash|damaged|corrupt|ciphertext|does not match' /tmp/verify.log || { tail -5 /tmp/verify.log; fail "failed for another reason"; }

section "a kit that lost its repository must not start an empty one"
mv "$KIT/restic-repo" /tmp/lost-repo
if "$KIT/backup-now" --live --no-mirror >/tmp/lost.log 2>&1; then fail "backup-now silently started a new repository"; fi
grep -q 'has backed up before' /tmp/lost.log || { tail -5 /tmp/lost.log; fail "failed for another reason"; }

printf '\nE2E PASS\n'
