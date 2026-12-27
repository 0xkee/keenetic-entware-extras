# sys-tune

System improvements for Keenetic/Entware routers.

## zram swap

Compressed swap in RAM, built from the `zram.ko` module that ships with the
firmware. Enabled automatically on routers with less than 256 MB RAM.

Without swap, the kernel cannot evict cold anonymous memory. Under memory
pressure it drops code pages instead and keeps re-reading them from squashfs.
The result is thrashing: 70–90% sys CPU, OOM kills, and RCI/WebUI timeouts.
With zram, the kernel compresses cold memory (~2.5:1) and keeps code resident.

Measured on a 128 MB router (KeeneticOS 5.2):

| Metric | without zram | zram 16 MB |
|--------|--------------|------------|
| sys CPU | 70% | 8% |
| load average | 8.5 | 1.6 |
| MemAvailable | 7 MB | 18 MB |
| OOM kills / hour | ~17 | 0 |
| WebUI status endpoints | 15–31 s | 0.3–0.7 s |

## Install

```sh
opkg install sys-tune
```

Autostart is turned on at install. zram comes up at boot (`S01sys-tune`).

## Configuration

`/opt/keenetic-entware-extras/sys-tune/config/config.conf` (or WebUI → Settings → System Tune):

| Key | Default | Meaning |
|-----|---------|---------|
| `ZRAM_SIZE` | `""` | MB; empty = auto (RAM/4 if RAM < 256 MB, otherwise off), `0` = off |
| `ZRAM_ALGO` | `lzo` | compression algorithm (`lzo`, `deflate`, `zstd` on 4.9-ndm) |
| `ZRAM_PRIORITY` | `100` | swap priority |
| `ZRAM_STOP_RESERVE` | `16` | MB of RAM that must stay available after zram is turned off; otherwise it goes off at the next reboot. The same rule is for a new size or algorithm |

A new size or algorithm applies at once: swap is turned off for a moment and the
device is reset. If the swapped data does not fit in free RAM, the old settings
keep working and status shows, for example, `On, 128 MB after reboot`.

Never unload the module: on 4.9-ndm kernels `rmmod zram` reboots the router.

## Commands

```sh
/opt/etc/init.d/S01sys-tune start|stop|restart|enable|disable|status
/opt/keenetic-entware-extras/sys-tune/scripts/status.sh [--json]
```

`stop`/`disable` only run `swapoff`. The module stays loaded.
