# Changelog

All notable changes to `entware-care` are documented here.

Format: [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/)
Versioning: [Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html)

## [Unreleased]

## [0.1.0] - 2026-12-26

### Added
- New package: daily check for updates, manual updates from the WebUI or the command line, automatic updates on schedule (off by default). `AUTO_EVERY_DAYS` sets how often they are installed: weekly by default. `AUTO_GROUPS` chooses what is installed automatically: Keenetic Extras, Entware, Entware core
- Automatic rollback of packages and settings if anything that worked stops working, the update hangs, or the router restarts midway
- `entware-care configs`: review of new default settings (`*-opkg` files) after updates, like `etc-update` in Gentoo: compare, keep yours, take the new file or only some changes. Both versions are saved first
- Health checks: free space, services, DNS, package database, programs running on old libraries
