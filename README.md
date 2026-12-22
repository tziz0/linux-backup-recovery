# Linux backup and recovery

[![CI](https://github.com/tziz0/linux-backup-recovery/actions/workflows/ci.yml/badge.svg)](https://github.com/tziz0/linux-backup-recovery/actions/workflows/ci.yml)

Encrypted, scheduled backups of a whole Arch-based Linux system, and a restore
that rebuilds it on the same machine or on different hardware. Bash, systemd,
[restic](https://restic.net), Btrfs and rsync.

I wrote it for my own laptop, where it runs every day. A snapshot tool such as
snapper undoes a bad change on a working machine. This covers the other case:
the disk is dead or the laptop is gone.

## How it fits together

```mermaid
flowchart LR
  T[systemd timer<br/>daily, AC power only] --> B[backup-now]
  B --> S[read-only Btrfs snapshots<br/>of /, /home, /var/log]
  B --> M[manifests: packages,<br/>repos, hardware, groups]
  S --> R[(restic repository<br/>encrypted, deduplicated)]
  M --> R
  R -->|rsync, repository ID checked| D[(second drive)]
  R -->|backup-usb, full read-back| U[(USB stick)]
  B -. any failure .-> N[desktop alert<br/>+ history.tsv]
  R --> X[restore-now]
  D --> X
  U --> X
  X --> Y[rebuilt system]
  X --> Z[reference folder:<br/>files that don't fit<br/>this hardware]
```

## Results so far

From the private copy on my laptop, 18 August to 21 December 2026:

| | |
|---|---|
| Successful backups / mirrors | 300 / 303 |
| Latest snapshot, restored size | 77.9 GiB |
| Restore drill (November 2026) | 239,815 files and folders restored to a scratch folder |
| Byte comparison after that drill | 120,037 files unchanged since the snapshot, 0 differences |

**What I have not done:** a full restore onto a real replacement machine. The
drills restore into scratch folders, for this machine and for simulated
hardware profiles.

## Commands

| Command | What it does |
|---|---|
| `backup-now` | Snapshot, retention, prune, integrity check, mirror |
| `restore-now` | Rebuild a fresh install from the newest snapshot |
| `bin/verify-backup [--full]` | Check the repository and every row of `config/coverage.txt` |
| `bin/test-restore` | Restore into scratch folders for several hardware profiles and check each |
| `bin/check-restore` | Check a restored system against `config/coverage.txt` |
| `bin/mirror-backup` | Copy the repository to a second drive |
| `bin/backup-usb` | Copy the kit to a USB stick and read every byte back |
| `bin/export-kit` | Copy the kit to a folder or one archive |
| `bin/backup-status` | When each job last ran; exits 1 if a backup or mirror is stale |
| `bin/install-timer` | Install the systemd timer and the commands |

## Quick start

Needs an Arch-based system. Btrfs is optional; without it the backup reads live
files.

```bash
git clone https://github.com/tziz0/linux-backup-recovery ~/linux-backup-recovery
cd ~/linux-backup-recovery
$EDITOR config/backup-paths.txt config/coverage.txt config/kit.conf
./backup-now --dry-run        # creates the password and an empty repository
./backup-now
bin/verify-backup
bin/install-timer
```

Keep a copy of `restic-password.txt` in a password manager. Without it, the
backup cannot be opened.

## Decisions worth explaining

- **A backup that skipped something is a failure.** An unreadable file, an
  unmounted drive or a failed package inventory keeps the snapshot but exits
  non-zero and sends an alert.
- **Coverage is tested, not assumed.** `config/coverage.txt` lists what must and
  must not be in a backup. The restore check deletes one kept file and confirms
  that it notices.
- **Hardware rules.** `config/hardware-rules.txt` ties files and packages to
  traits such as `nvidia` or `laptop`. On a machine without the trait they go to
  a reference folder. `fstab`, accounts and SSH host keys are never applied.
- **The mirror cannot erase the last good copy.** Before `rsync --delete` it
  compares repository IDs and refuses if they differ.
- **Root never runs user-writable code on a schedule.** `install-timer` copies
  the scripts to a root-owned folder, and the timer runs that copy.

[How it works](docs/how-it-works.md) goes through each step, and the
[recovery runbook](docs/recovery-runbook.md) is the page to follow when a
machine has died.

## Tests

CI runs ShellCheck, a secret scan and [`tests/e2e.sh`](tests/e2e.sh) in a
disposable Arch container. The end-to-end test backs up a small system twice,
restores it for an AMD desktop and an Intel laptop, and then breaks things on
purpose: a missing path, a damaged repository and a deleted repository must each
be caught.

Not covered by CI: Btrfs snapshots (checked by hand on a real system), the
mirror, the USB copy, and package installation, which a scratch restore only
plans.

## About this version

This is the kit from my laptop with personal paths, app-specific rules and
desktop-specific steps taken out. On a second drive, my copy finds data with
rules specific to my apps; this one uses a `.backup` marker file instead.

Built with the help of AI coding assistants.

MIT license.
