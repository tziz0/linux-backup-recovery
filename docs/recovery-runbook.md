# Recovery runbook

For when the machine is lost, dead or wiped.

## Before you start

You need one copy of the repository (USB stick, second drive or exported kit) and
the restic password. The USB copy carries the password; the second drive does not.

| What you have | Go to |
|---|---|
| USB stick made by `backup-usb` | A |
| The second drive | B |
| An exported folder or archive | C |

## 1. Install the base system

Install an Arch-based system **with the same username** and get online. Disk
layout and hostname can differ, because the restore keeps the new ones. Leave
free space of about twice the snapshot size.

## 2. Start the restore

**A. USB stick**

```bash
bash /run/media/$USER/<stick>/backup-kit/restore-from-usb
```

**B. Second drive**

```bash
sudo mkdir -p /mnt/data && sudo mount /dev/disk/by-uuid/<uuid> /mnt/data
bash /mnt/data/backup-kit/restore-now
```

**C. Exported kit.** Unpack the archive if it is one, then:

```bash
bash <kit>/restore-now
```

The restore runs as a service. To watch it again after closing the terminal:

```bash
sudo tail -f /var/lib/restore-now/restore-*.log
```

## 3. Read the summary, then reboot

| Line | What to do |
|---|---|
| `step failed: ...` | Fix the cause and run `restore-now` again |
| `packages-unavailable` | Renamed or dropped packages; install a replacement |
| `packages-skipped` | Meant for other hardware; usually nothing |
| `withheld for this machine` | Look through `/var/lib/restore-now/reference` |

## 4. Check it

```bash
bin/check-restore      # every row should say ok
systemctl --failed
backup-now             # the new machine needs a backup of its own
bin/backup-status
```

Pair Bluetooth devices again, and write a new USBGuard policy before enabling it.

## If it does not work

| Symptom | Likely cause |
|---|---|
| `could not open the repository` | Wrong password, or the copy is incomplete |
| `snapshot ... has no /home/<user>` | Different username from the backup |
| `need N GiB free` | Use `--stage DIR` on a larger disk |
| Repository check reports damage | Use another copy. For a USB stick, run `backup-usb --full` from the old machine if it still works |

An older snapshot can be restored with `restore-now --snapshot ID`. Single files
do not need a restore: `restic mount` or `restic restore --include` is enough.
