# entware-care

> 📖 **[User Manual (RU)](docs/user-manual.ru.md)** — step-by-step installation, configuration, troubleshooting.

Looks after Entware on a Keenetic router: package updates with automatic
rollback, and health checks. Works from the command line; the WebUI card
**Entware Care** shows the same data and runs the same commands.

**Why:**
- **`opkg upgrade` has no way back.** If a new version breaks a service or DNS,
  you have to find and install the old one by hand, often without Internet.
- **Updates are easy to miss.** Here they are checked by themselves and counted in the WebUI.
- **Changed settings.** opkg silently leaves the new defaults in `*-opkg` files;
  here you can compare them with yours.

## Requirements

- Keenetic with Entware, KeeneticOS 5.0+
- `cron`, `curl`, `ca-certificates` (installed automatically as dependencies)
- [`webui`](../webui) is optional: it adds the card and the update counters

## Installation

Requires [opkg repository](../releases/README.md) configured.

```sh
opkg install entware-care
```

`postinst` automatically:
- creates the `entware-care` command,
- adds the automatic run to `/opt/etc/crontab`,
- checks for updates for the first time half a minute later.

Updates are checked daily by default and counted in the WebUI. Nothing is installed by
itself until you choose what to install: `AUTO_GROUPS`, or **Install
Automatically** in the settings of the card.

## Commands

```sh
entware-care status              # updates, last result, health (--json)
entware-care check               # refresh the list of updates and check health
entware-care update              # Keenetic Extras packages
entware-care update entware      # Entware packages
entware-care update core         # libc, busybox, opkg
entware-care update geo-split    # only this package
entware-care channel             # stable or dev; `channel dev` changes it
entware-care downgrade           # return to the stable versions: all, or only the named packages
entware-care enable | disable    # automatic check and updates
entware-care rollback            # restore versions after an interrupted update
entware-care dismiss             # hide the results of updates
entware-care log
```

`check`, `update`, `channel` and `downgrade` accept `--background`. `kee-status` includes entware-care.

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
- A repository that does not answer is given up after about a minute and does
  not block updates from the others.
- Packages pinned with `opkg flag hold` are not offered.
- An update that would remove a package is refused: it could not be rolled back.

## Channels

Keenetic Extras packages come from **stable** (tested) or **dev** (first to get
new versions). Entware packages have no channels.

```sh
entware-care channel stable
```

The channel is kept only in `/opt/etc/opkg.conf` (`kee` and `aggr6`), so
`install.sh` and entware-care always agree. If `kee` is not our standard
repository, the channel is not shown and cannot be changed here. If the new
channel does not answer, nothing changes.

**From dev to stable**, installed versions may be newer than in stable. opkg does
not install older ones, so by default they stay and updates continue when stable
catches up. `entware-care status` and the card list such packages.

`entware-care downgrade` (**Return to stable** on the card) installs the stable
versions at once, with the same saved copies, checks and rollback as an update.
These packages stay:

- not in stable yet,
- needed in the newer version by a package that stays,
- pinned with `opkg flag hold`.

`entware-care downgrade webui` returns only this package; the same button is on
the card of its service. If a package that is not named needs the newer version,
nothing is changed.

Settings are not converted: an older version ignores options it does not know.
Automatic updates never install older versions.

## Automatic updates

There is one schedule: every `CHECK_EVERY_DAYS` days (daily by default) at
`UPDATE_HOUR` the router checks for updates, then installs `AUTO_GROUPS`. By
default that is nothing, it only checks. `entware-care status` shows the next date.

- If the router was off, or the check or installation failed, it is tried again
  the next night.
- Nothing is installed if a service or DNS is already not working before the
  update: a broken update could not be told from a good one.
- A version that was rolled back is skipped until a newer one appears. You can
  still install it manually.

## Health checks

Run after every check, update and router restart. Shown in `entware-care status`
and on the card:

- free space on `/opt`: a warning below 10%, but not before 20 MB are left,
- services: `status.sh` of these packages and Entware daemons that should be running,
- DNS,
- the opkg database: damaged, or with packages that are not fully installed,
- programs that still use libraries replaced by an update (restart the router),
- the automatic check itself: `cron` is running and has the job.

What you turned off yourself is not reported. `HEALTH_SKIP` excludes more, for
example `HEALTH_SKIP="net-check transmission-daemon"`. By default it has
`net-check`: it tests tunnels, and a tunnel failure must not stop or roll back an
update. If an update breaks something from this list, it is not noticed.

## New default settings

When you have changed a settings file, opkg keeps yours and saves the new
default next to it as `*-opkg`. Files left by other versions are not shown. To go through them (like `etc-update` in Gentoo):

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

The update channel is not here, see [Channels](#channels).

`/opt/keenetic-entware-extras/entware-care/config/config.conf` (or WebUI → edit button):

| Key | Default | Meaning |
|-----|---------|---------|
| `UPDATE_HOUR` | `4` | hour of the automatic run, router local time (cron itself runs in UTC, the script compares the hour) |
| `CHECK_EVERY_DAYS` | `1` | days between automatic runs (check and installation), 1–365; after a failure it is tried again the next night |
| `AUTO_GROUPS` | `""` | what is installed automatically, separated by spaces; empty = only check. `kee` (Keenetic Extras), `entware`, `core` (`CORE_PKGS`) |
| `HANG_MIN` | `60` | minutes before a running update counts as hung |
| `VERIFY_TIMEOUT` | `180` | seconds to wait for services after an update |
| `HEALTH_SKIP` | `"net-check"` | what health checks ignore: these packages and Entware daemons (process names), separated by spaces; empty = check everything |
| `LOG_KEEP_LINES` | `2000` | lines of the log to keep; older ones are removed when the next job starts |

> 📝 In `config.conf` specify only parameters that differ from `defaults.conf`. It is not touched by package updates.

The changes apply from the next run. The space an update needs is calculated
before it starts.

State: `/opt/var/lib/entware-care/`, log: `/opt/var/log/entware-care.log`
(trimmed by entware-care itself, no logrotate needed).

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
│   ├── wget.conf                   # download timeouts for opkg
│   └── config.conf                 # 🔧 user overrides (created by the WebUI or manually)
├── init.d/
│   └── S98entware-care             # restores the previous versions after a reboot midway
├── scripts/
│   ├── entware-care.sh             # the entware-care command
│   └── status.sh                   # status for the terminal, kee-status and WebUI (--json)
└── docs/
    └── user-manual.ru.md

/opt/var/lib/entware-care/          # state
├── mode                            # on / off: the automatic check
├── last_auto                       # date of the last successful automatic run
├── held                            # versions that were rolled back
├── upgradable, ahead               # updates; versions newer than in stable
├── health, results                 # shown by status.sh
├── queue/                          # updates that wait, one file per target
├── config-backup/                  # settings saved by `configs`
└── txn/                            # only during an update: old and new .ipk,
                                    # settings, a copy of the script for rollback
```

## License

MIT — see [LICENSE](../LICENSE).
