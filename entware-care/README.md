# entware-care

> 📖 **[User Manual (RU)](docs/user-manual.ru.md)** — step-by-step installation, configuration, troubleshooting.

Looks after Entware on a Keenetic router: package updates with automatic
rollback, and health checks. Works from the command line; the WebUI card
**Entware Care** shows the same data and runs the same commands.

## Requirements

- Keenetic with Entware
- `cron`, `curl`, `ca-certificates` (installed automatically as dependencies)
- [`webui`](../webui) is optional: it adds the card and the update counters

## Installation

Requires [opkg repository](../releases/README.md) configured.

```sh
opkg install entware-care
```

`postinst` automatically:
- creates the `entware-care` command,
- adds the daily run to `/opt/etc/crontab`,
- checks for updates for the first time half a minute later.

Updates are checked daily. Nothing is installed by itself until automatic
updates are turned on.

## Commands

```sh
entware-care status              # updates, last result, health (--json)
entware-care check               # refresh the list of updates and check health
entware-care update              # Keenetic Extras packages
entware-care update entware      # Entware packages
entware-care update core         # libc, busybox, opkg
entware-care update geo-split    # only this package
entware-care enable | disable    # automatic updates
entware-care rollback            # restore versions after an interrupted update
entware-care dismiss             # hide the results of updates
entware-care log
```

`check` and `update` accept `--background`. `kee-status` includes entware-care.

## How an update works

1. Asks opkg for the plan, including new dependencies. Checks free space.
2. Downloads **both** the current and the new versions. Copies `/opt/etc` and
   the package settings. No Internet is needed after this step.
3. Remembers what works now: services, DNS.
4. Sets the rollback timer, then installs.
5. Waits until everything that worked before works again.
6. If it does, the timer is removed. If not, the previous versions and settings
   are restored, and the failed version is skipped by automatic updates.

The previous versions also come back if the router restarts midway (`S98entware-care`)
or the update stops halfway (a temporary crontab line, checked every minute).

If a current version cannot be downloaded, the update does not start.

Good to know:

- An update started from the command line runs in the background and only shows
  its log: a lost SSH session or Ctrl+C does not break it halfway.
- Updates started during another one wait for their turn. `dismiss PACKAGE` or
  the close button cancels a waiting one.
- A repository that does not answer does not block updates from the others.
- Packages pinned with `opkg flag hold` are not offered.
- An update that would remove a package is refused: it could not be rolled back.

## New default settings

When you have changed a settings file, opkg keeps yours and saves the new
default next to it as `*-opkg`. To go through them (like `etc-update` in Gentoo):

```sh
entware-care configs                       # one by one, with questions
entware-care configs list
entware-care configs diff FILE             # numbered changes
entware-care configs keep|use FILE         # keep yours / take the new file
entware-care configs merge FILE 1,3        # take only changes 1 and 3
```

Watch the lines marked `-`: they are yours and disappear if you take the change.
Both versions are first saved in `/opt/var/lib/entware-care/config-backup/`.
The last 10 copies are kept.

## Limits

- **Entware core** (`CORE_PKGS`) is updated manually unless `AUTO_GROUPS`
  has `core`: if libc, busybox or opkg break, there is nothing to run the rollback with.
- Data that programs keep outside `/opt/etc` is not restored.
- The previous versions come from the Entware archive and GitHub releases.
  Packages from other feeds usually cannot be saved, so they are not updated.

## Configuration

`/opt/keenetic-entware-extras/entware-care/config/config.conf` (or WebUI → edit button):

| Key | Default | Meaning |
|-----|---------|---------|
| `UPDATE_HOUR` | `4` | hour of the daily run, router local time (cron itself runs in UTC, the script compares the hour) |
| `AUTO_EVERY_DAYS` | `7` | days between automatic installations; the check is always daily, a failed installation is tried again the next night |
| `AUTO_GROUPS` | `"kee entware"` | what automatic updates install: `kee` (Keenetic Extras), `entware`, `core` (`CORE_PKGS`) |
| `HANG_MIN` | `60` | minutes before a running update counts as hung |
| `VERIFY_TIMEOUT` | `180` | seconds to wait for services after an update |

The changes apply from the next run.

Low space is reported when less than 10% of `/opt` is free, but not before
20 MB are left. The exact need is checked before every update.

State: `/opt/var/lib/entware-care/`, log: `/opt/var/log/entware-care.log`.

## Removal

```sh
opkg remove entware-care
```

`prerm` / `postrm` remove the command, the crontab lines, the init script and
the state directory with the saved copies of settings. Updated packages stay.

## Architecture

```
entware-care/
├── config/
│   ├── defaults.conf               # default values
│   └── config.conf                 # 🔧 user overrides (created by the WebUI or manually)
├── init.d/
│   └── S98entware-care             # restores the previous versions after a reboot midway
├── scripts/
│   ├── entware-care.sh             # the entware-care command
│   └── status.sh                   # status for the terminal, kee-status and WebUI (--json)
└── docs/
    └── user-manual.ru.md

/opt/var/lib/entware-care/          # state
├── auto                            # exists = automatic updates are on
├── upgradable, health, results     # shown by status.sh
├── queue/                          # updates that wait, one file per target
├── config-backup/                  # settings saved by `configs`
└── txn/                            # only during an update: old and new .ipk,
                                    # settings, a copy of the script for rollback
```

## License

MIT — see [LICENSE](../LICENSE).
