# Linsec

> [!IMPORTANT]
>
> Remember to use your own judgement and
> apply steps as needed in accordance with your scenario.

## Requirements

`main.sh` runs these checks on startup and offers to proceed anyway if any of them fail:

- Running w/ Bash interpreter (and not sourced)
- Root/UID 0 (`sudo`)
- SystemD or SysV `init` as PID 1
- An interactive terminal
- A supported package manager: `apt-get`, `dnf`, `yum`, `pacman` or `pkg`

Linsec reads UID and GID ranges from `/etc/login.defs` and uses built-in defaults
for missing, commented or malformed entries.

The startup audit lists shared libraries used by core tools and asks the package
manager which package owns each file. Review unknown owners before proceeding.

## Usage

1. [Clone](https://docs.github.com/en/repositories/creating-and-managing-repositories/cloning-a-repository?tool=desktop) the repository **with the `--recurse-submodules` flag** to pull dependencies.

1. Read the [wiki](#full-documentation) in order to effectively understand your needs.

1. Run `sudo ./main.sh`
  You will be presented with a list of scripts; select the scripts you have decided on from the previous step.

Note-worthy findings that don't fit on a terminal are written to `logs/<date>/` inside the repository directory.

## Regression tests

Run these from the repository root with the submodule initialized. The tests
use temporary files and substitute commands for system changes. Run them as a
regular user.

```bash
bash tests/linux-regression.sh
bash tests/history-regression.sh
bash tests/service-regression.sh
bash tests/audit-regression.sh
```

## Security audit reports

- `scripts/software/certificates.sh` checks local TLS trust in NSS and Chromium
  databases, managed Chromium policies and local system anchors. It requires
  Python 3.9+ with SQLite. Compare the SHA-256 fingerprints in `certificates.txt`
  with your approved certificates. For a pending journal, close the browser and
  rerun the check. Review other `Incomplete` entries manually.
- On Debian-based systems, `scripts/software/package-audit.sh` lists selected
  installed games and utilities in `package-inventory.txt`. Inventory matches
  alone never add a package to the removal menu.
- `scripts/filesystem.sh` reports possible media under `/home` and `/root` in
  `prohibited-media.txt`. Its scan reports use NUL-separated paths. To review
  them from the log directory, run `xargs -0 -r printf '%q\n' <prohibited-media.txt`.

These findings are for manual review. The filesystem script also applies its
existing permission changes.

## Full Documentation

Please see the [wiki](https://ass-suite.vercel.app/docs?q=toc/linsec.md) for the full documentation.

## To-Do

- [ ]: Harden websites defined outside of `nginx.conf` for the Nginx script.
- [ ]: Nginx script falls apart if more than one web server is defined, fix it.
- [ ]: `http2 on;` needs nginx 1.25.1 or newer. Add a version check.
- [ ]: `service-baselining.sh`'s "init" init system branch needs testing and general improvements.
- [ ]: `users.sh` needs FreeBSD compat.
- [ ]: `nginx.sh` needs compat testing.
- [ ]: `auth.sh`'s **FreeBSD** branch needs compat testing.
