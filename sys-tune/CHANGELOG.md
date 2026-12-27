# Changelog

All notable changes to `sys-tune` are documented here.

Format: [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/)
Versioning: [Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html)

## [Unreleased]

## [0.4.0] - 2026-12-28

### Changed
- A new zram size or algorithm applies at once, without a reboot, if the swapped data fits in free RAM

### Fixed
- Status did not say that new zram settings were waiting for a reboot. Now it shows, for example, `On, 128 MB after reboot`

## [0.3.1] - 2026-12-26

### Changed
- No uptime in status: there is no process behind it, it was just the time since boot
- The rule for the automatic zram size is in one place, `scripts/zram-size.sh`

## [0.3.0] - 2026-12-26

### Added
- Turning zram off checks free RAM first: swapped data returns to RAM, and on a loaded 128 MB router it might not fit. If less than `ZRAM_STOP_RESERVE` MB (default 16) would remain, swap stays on until the next reboot and status shows `Off after reboot`

### Fixed
- A failed `swapoff` was reported as "off"

## [0.2.0] - 2026-12-26

### Changed
- The WebUI toggle and `enabled` in status now mean "tweaks are on", regardless of zram. The service is running when its conditions are met: zram is on, or this router does not need it (enough RAM, or size `0`). Before, the toggle could not be turned on with 256 MB RAM or more
- Status shows zram as one word, `On` or `Off`, instead of the explanation added in 0.1.1; size and memory figures appear only when zram is on

### Fixed
- Zero amounts of swapped data were highlighted as errors in the WebUI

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
