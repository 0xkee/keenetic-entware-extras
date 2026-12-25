# Changelog

All notable changes to `sys-tune` are documented here.

Format: [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/)
Versioning: [Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html)

## [Unreleased]

## [0.1.1] - 2026-12-26

### Fixed
- Status explains why zram is off when there is nothing to turn on (enough RAM, or size `0` in settings) — the WebUI toggle flipped back without a reason

## [0.1.0] - 2026-12-25

### Added
- zram compressed swap from the firmware `zram.ko`: auto-enabled on routers with
  <256 MB RAM (size = RAM/4), `ZRAM_SIZE` / `ZRAM_ALGO` / `ZRAM_PRIORITY` options.
- `S01sys-tune` init script (early boot), autostart enabled on first install;
  upgrade keeps the enable/disable state.
- `scripts/status.sh [--json]`: zram size, swapped/compressed data, ratio,
  MemAvailable (for WebUI).
