# Changelog

All notable changes to `entware-care` are documented here.

Format: [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/)
Versioning: [Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html)

## [Unreleased]

## [0.5.1] - 2026-12-28

### Fixed
- New default settings: a `*-opkg` file left by an older version of the package was offered as new, and choosing it could break the service. Now only the default of the installed version is offered

## [0.5.0] - 2026-12-27

### Added
- `entware-care downgrade PACKAGE...`: return only these packages to the stable versions. If another package needs the newer version, nothing is changed and the reason is shown
- `status`: which packages need a version that is newer than in stable; field `needed_by` in `--json`

## [0.4.0] - 2026-12-26

### Changed
- One schedule instead of two: `CHECK_EVERY_DAYS` (1 by default) sets how often updates are checked for, and those chosen in `AUTO_GROUPS` are installed right after the check. A failed check or installation is tried again the next night
- `status` shows the next run also when updates are only checked. Clearer texts: "2 packages" instead of "(2)" after the last update, "Off, no automatic check" when the switch is off

### Removed
- `AUTO_EVERY_DAYS`: a value in `config.conf` is ignored, set `CHECK_EVERY_DAYS` instead

## [0.3.0] - 2026-12-26

### Changed
- By default updates are only checked and counted, nothing is installed: `AUTO_GROUPS=""`
- `enable` / `disable` (the switch on the card) is now for the whole daily run, on by default. What it installs is set by `AUTO_GROUPS`. Before, the switch was only for the installation
- After an update from 0.2.0 everything works as before: if automatic updates were on, `AUTO_GROUPS="kee entware"` is written to `config.conf`; if they were off, updates are only checked

## [0.2.0] - 2026-12-26

### Added
- `entware-care channel [stable|dev]`: shows or changes the update channel of Keenetic Extras packages. Nothing is installed by the change itself. If the new channel does not answer, the old one stays
- Installed versions that are newer than in stable are listed in `status`. By default they stay until stable catches up
- `entware-care downgrade`: return to the stable versions, with the same saved copies, checks and automatic rollback as an update. Packages that are not in stable, are pinned, or are needed by the remaining ones stay
- `status.sh --json`: fields `channel` and `ahead`
- `HEALTH_SKIP` in `config.conf`: packages and Entware daemons, separated by spaces, that health checks ignore
- `LOG_KEEP_LINES` in `config.conf`: how many lines of the log to keep, 2000 by default. Before, a log over 256 KB was cut to 500 lines

### Changed
- `net-check` is not a part of health checks by default: a tunnel failure stopped automatic updates and could roll back a good one

## [0.1.0] - 2026-12-26

### Added
- New package: daily check for updates, manual updates from the WebUI or the command line, automatic updates on schedule (off by default). `AUTO_EVERY_DAYS` sets how often they are installed: weekly by default. `AUTO_GROUPS` chooses what is installed automatically: Keenetic Extras, Entware, Entware core
- Automatic rollback of packages and settings if anything that worked stops working, the update hangs, or the router restarts midway
- `entware-care configs`: review of new default settings (`*-opkg` files) after updates, like `etc-update` in Gentoo: compare, keep yours, take the new file or only some changes. Both versions are saved first
- Health checks: free space, services, DNS, package database, programs running on old libraries
