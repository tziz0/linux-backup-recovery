# How it works

## Backup: `backup-now`

1. **Lock.** `flock` on `.backup-now.lock` keeps two runs apart. The timer waits
   up to ten minutes for it, and gives up if the laptop has left AC power.
2. **Manifests.** Package lists, repositories, signing keys, enabled units,
   groups and hardware traits are written as text files. They are inside the
   snapshot, so a restore knows what to install. Programs themselves are not
   backed up, because the package manager can fetch them again.
3. **Unowned files.** A file under `/usr` that no package owns would be lost by
   that rule. `backup-now` compares `/usr` with the package file list and packs
   the difference into one archive.
4. **Read-only snapshots.** With Btrfs, `/`, `/home` and `/var/log` are
   snapshotted first and restic reads the snapshots, so a file cannot change
   while it is being read. This is *crash-consistent*: the same state a power cut
   would leave. A busy database would still need its own dump. The snapshots are
   mounted at their normal paths in a private mount namespace, so the backup
   records `/home/...` and not a temporary path.
5. **restic backup.** Data is split into chunks, deduplicated and encrypted
   (AES-256 in counter mode, authenticated with Poly1305). Only new chunks are
   written.
6. **Retention.** Keep the last 3 snapshots, 14 daily, 4 weekly and 6 monthly.
   `forget` drops snapshot records every run; `prune`, which rewrites data, runs
   weekly.
7. **Check and mirror.** Once a week restic reads a sample of the data back.
   Then the repository is copied to the second drive.

Each run adds a line to `state/history.tsv`.

### When it fails

| Failure | What happens |
|---|---|
| Snapshot backup fails | Retried on live files; the history shows the fallback |
| A file cannot be read (restic exit 3) | Snapshot kept, run marked failed, alert sent |
| The script dies | systemd `OnFailure=` starts a unit that sends the alert |
| Repository folder is missing | Refuses to start a new one if this kit has backed up before |
| Less than 5 GiB free | Refuses to run |

## Mirror: `bin/mirror-backup`

It refuses if the destination is not mounted, is on the same filesystem, or holds
a different repository. Data is copied before the index and snapshot records, so
an interrupted copy never lists a snapshot whose data is missing. Lock files are
skipped: a copied lock would make the mirror look busy during a recovery.

## Restore: `restore-now`

1. It runs as a transient systemd service, so a closed terminal or a crashed
   desktop does not stop it halfway.
2. The snapshot is extracted to a staging folder and verified.
3. `bin/lib/hardware.sh` reads the CPU vendor and instruction level from `/proc`
   and the dynamic loader, GPU vendors from PCI IDs, and the battery from `/sys`.
4. Files whose hardware rule fails move from the staging copy to
   `/var/lib/restore-now/reference`. Later steps can then copy whole folders.
5. Repositories and packages are installed, then `/etc`, home, group memberships
   and boot settings are merged. The new disk identifiers stay.
6. A failed step is recorded and the rest carries on. The summary lists every
   problem, and a second run reuses the extracted snapshot.

With `--root DIR` nothing touches the running system. Commands that need a live
machine are written to `plan.txt`, which is how the drills work.

## Security

- `restic-password.txt` opens everything. It is mode 600, ignored by git, and
  left out of the mirror.
- The USB copy and the exported kit do contain the password, so that they can
  restore on their own. Anyone holding one can read the backup. Keep it somewhere
  safe, or delete the file from it and rely on a password manager.
- Backups contain secrets such as SSH keys and Wi-Fi passwords. The encryption
  protects them only while the password stays secret.
