# AGENTS.md

> Drop this file at the root of `rekordbox-linux-installer/`. It is the canonical task spec for any agent (OpenCode or otherwise) working on this repository.

---

## 1. Project Overview

Build a **cross-distro installer** (`rekordbox-linux-installer`) for running rekordbox on Linux through an isolated, patched Wine prefix—without ever touching system Wine. The installer orchestrates two upstream projects rather than reimplementing Wine patching, and it must work on Arch, Debian/Ubuntu, Fedora, and (as a fallback) any host with Docker.

**Non-goals:**

- Reimplementing Wine patches.
- Modifying or invoking system Wine (`wine` on `$PATH`).
- Supporting controllers beyond what upstream validates, without surfacing whether the report is upstream-measured or user-confirmed.
- Claiming CDJ-verified USB export beyond the one user-confirmed XDJ-AZ
  (firmware 1.30) result.
- DE-specific menu placement, icon themes, or MIME associations.

---

## 2. Upstream Projects

### `MrNorm/rekordbox-wine` — primary source of truth

Bundles a pinned **wine-staging 11.18** inside its own package. Verified against
the `v0.3.0` tree (`aa88b51`). Ships:

- Prebuilt **Arch** package (`rekordbox-wine-*-bundled-wine11.18.pkg.tar.zst`) plus
  `SHA256SUMS`, consumed by `bin/install.sh` (a release installer, not `makepkg`).
- `packaging/build-deb.sh` and `packaging/build-rpm.sh`, both taking an output
  directory argument.
- `packaging/60-pioneer-ddj.rules` — a **vendor-wide** rule (`idVendor=="2b73"`,
  `MODE="0660", GROUP="audio", TAG+="uaccess"`), installed system-wide to
  `/usr/lib/udev/rules.d/60-pioneer-ddj.rules`. It covers every Pioneer/AlphaTheta
  product, not just the DDJ-400.
- `bin/rekordbox-wine` launcher: `--check` (read-only), `--install [exe|--latest]`,
  `--fetch`, `--setup`. It verifies patch markers on every start and repairs drift.
- `bin/rbw-runtime-check` — confirms the bundled Wine still resolves its system
  libraries. Use this for package health; `--check` exits 1 before rekordbox
  itself is installed.
- `bin/pdbcheck.py <export.pdb>` — prints `VERDICT: structurally sound` on success.
- udev handling for `snd_seq_dummy` and the `uaccess` rule ordering.

**Known limitations:**

- One export has been read on hardware: a `NO NAME` FAT32 stick written by
  rekordbox 7.2.18 on Linux (never touched Windows) loaded its full library and
  played with no track failures on an **XDJ-AZ, firmware 1.30** (user-confirmed).
  Upstream has not measured export; other decks and firmware versions are
  untested. `pdbcheck.py` remains the automated structural check.
- Controller and PC MASTER OUT claims are verified on **DDJ-400** upstream. The
  **FLX4** (`2b73:0045`) has since passed a full performance pass on Zorin OS
  18.2 with rekordbox 7.2.18 (detection, PC MASTER OUT, jog, LEDs, pads, FX, hot
  cues) without a per-device rule. Other hardware is untested.
- Desktop integration defaults to KDE; other DEs may need manual `.desktop` handling.

### `lewinfox/rekordbox-linux` — Docker fallback

Docker wrapper around MrNorm's patches, pinned to commit `74dd927`, built on Ubuntu 24.04 with wine-staging 11.16. Confines everything to the container, so system Wine is untouched. Mechanics:

- `make container` builds the image; `make install` is an **interactive six-step
  orchestrator** (`./install.sh`) that also rewrites host `/etc` files and installs
  a desktop entry pointing at its checkout. The installer must not call it.
- `make webview2` installs Edge WebView2 in the prefix (needed for SoundCloud and
  Beatport logins); `make links` registers `rekordboxdj://` handlers. Both are
  optional and not part of the core install.
- `devmirror` mirrors host `/dev/sd*` nodes into the container so USB sticks appear.
- Controller hotplug handled by mirroring Pioneer `/dev/hidraw*` nodes.
- Requires `--network host`, AppArmor unconfined, and `/dev/snd` bind-mounted.
- Plug the controller in **before** `./run.sh`.
- `run.sh --check` is the container health check; `run.sh --install [--latest]`
  installs rekordbox itself.

### Relationship

Lewinfox is a containerized repackaging of MrNorm's work. **MrNorm is the source of truth for patches and build logic; lewinfox is a portability fallback.** Prefer MrNorm's native path where the host distro supports it.

---

## 3. Hard Constraints

These are non-negotiable. The installer must enforce them at runtime.

| Constraint | Reason |
|---|---|
| **Never modify or use system Wine** | Upstream projects isolate Wine deliberately. The installer must not invoke `wine` from `$PATH` at any point. |
| **FAT32 only for USB sticks** | Wine cannot report exFAT as a valid removable drive; rekordbox rejects exFAT as badly formatted. Warn when a non-FAT32 removable drive is present; never format without explicit, separate consent. |
| **Controller VID:PID must be configurable** | Upstream validates on DDJ-400. FLX4 is `2b73:0045` and has passed a user-confirmed full performance pass, but remains upstream-unmeasured. Do not hardcode DDJ-400's PID. |
| **USB export has one user-confirmed hardware pass (XDJ-AZ, firmware 1.30), not an upstream measurement** | Record it precisely; never generalise it to "CDJ-verified". Surface the caveat at install time and in the README. |
| **Do not run the installer as root** | Only package installation and udev writes use `sudo`. |
| **Do not clobber existing udev rules** | MrNorm's package ships `60-pioneer-ddj.rules` for vendor `2b73`. Append a device-specific rule only when no existing rule covers the VID:PID; never overwrite. |
| **udev rules must sort below `73-seat-late.rules`** | systemd consumes `TAG+="uaccess"` at 73. A `99-` rule parses cleanly and grants nothing; upstream shipped exactly that bug. Use the `60-` prefix. |
| **Desktop entry must point to the wrapper** | The `.desktop` `Exec` must resolve to the installer's wrapper, never directly to Wine. |

---

## 4. Architecture: Cross-Distro Dispatch

A single entrypoint detects the host and dispatches to one of four backends. Do not write one universal build path—the upstream projects already fork by packaging system.

| Detected host | Backend | Rationale |
|---|---|---|
| Has `pacman` | MrNorm's release installer (`bin/install.sh`), SHA256-verified prebuilt | Fastest; no Wine compilation. `--from-source` switches to `makepkg -si` |
| Has `apt-get` | MrNorm `packaging/build-deb.sh` → `apt install` the `.deb` | Native package, isolated Wine |
| Has `dnf` | MrNorm `packaging/build-rpm.sh` → `dnf install` the `.rpm` | Native package, isolated Wine |
| Anything else + Docker | Lewinfox Docker wrapper (`make container`) | Container abstracts the host |

**Detection order:** `pacman` → `apt-get` → `dnf` → Docker. Package managers are the reliable signal; distro derivatives (Manjaro, Pop!_OS, Nobara) inherit the right parent.

The installer also tiers the host by how far outside upstream's tested matrix it
is (`verified`, `expected`, `plausible`, `too_old`), and uses that tier to decide
whether to proceed, warn, or offer Docker. `rpm-ostree` hosts are treated as
plausible because layered packages may not survive an image update.

**Docker fallback preconditions** (verify before committing to this path):

- `docker` binary present and `docker info` succeeds as the invoking user. There
  is no sudo fallback: `run.sh` calls the daemon directly.
- `/dev/snd` exists and is readable.
- A graphical session (`DISPLAY` or `WAYLAND_DISPLAY`), warned about but not fatal.

If any precondition fails, exit with a clear message rather than partially configuring a Docker path.

---

## 5. Repository Layout

```
rekordbox-linux-installer/
├── install.sh                    # entrypoint: detect + dispatch
├── lib/
│   ├── common.sh                 # state, paths, run/sudo_run/run_long, upstream refs
│   ├── detect.sh                 # distro detection, host tiering
│   ├── preflight.sh              # Docker, host tier, FAT32, controller, PipeWire, kernel
│   ├── backend-arch.sh
│   ├── backend-debian.sh
│   ├── backend-fedora.sh
│   ├── backend-docker.sh
│   ├── udev.sh                   # rule coverage check + VID:PID templating
│   ├── desktop.sh                # support tree, wrapper, icon, entries, shortcut
│   ├── rekordbox-version.sh      # measured versions, vendor archive index
│   ├── verify.sh                 # post-install verification
│   └── uninstall.sh              # managed-file removal
├── assets/
│   └── icons/                    # rekordbox-{16..256}.png, shipped, committed
├── templates/
│   ├── 60-rekordbox-controller.rules.in
│   ├── 60-rekordbox-vendor.rules.in
│   ├── 60-rekordbox-usb-access.rules.in
│   ├── rekordbox.desktop.in
│   ├── rekordbox-wine.hidden.desktop.in
│   └── rekordbox.wrapper.in
├── tests/
│   ├── all.sh                    # runs every suite
│   ├── shellcheck.sh
│   ├── detect.sh                 # host tiering, synthetic os-release
│   ├── version.sh                # measured list, archive index, hashes, offline
│   ├── integration.sh            # support tree, wrapper, entries, uninstall
│   └── dry-run.sh                # every backend, fake HOME, poisoned wine/sudo
├── docs/
│   └── README.md                 # user-facing: support matrix, caveats, troubleshooting
├── README.md                     # quick start + caveat summary, points to docs/README.md
├── .shellcheckrc                 # disables SC2034 for cross-file globals
└── AGENTS.md                     # this file
```

Each backend must be independently testable and `shellcheck`-clean in isolation. The entrypoint stays small.

Installer support files are copied to
`~/.local/share/rekordbox-linux-installer` on install, so the menu entry and
wrapper survive deleting the checkout. The Docker checkout also lives there
(`.../upstream/rekordbox-linux`); native builds use
`~/.cache/rekordbox-linux-installer`.

---

## 6. Implementation Details

### 6.1 `install.sh` — Entrypoint

Order of operations:

1. Parse flags: `--controller-vid-pid <VID:PID>`, `--backend`, `--non-interactive`,
   `--dry-run`, `--preflight`, `--verify`, `--repair`, `--reinstall`,
   `--from-source`, `--upstream-ref`, `--docker-ref`, `--install-rekordbox`,
   `--rekordbox-version X.Y.Z`, `--rekordbox-exe PATH`, `--allow-unmeasured`,
   `--no-usb-access`, `--uninstall`, `--force`, `--help`. If the entrypoint is
   the installed snapshot (`$SUPPORT_DIR`), `maybe_reexec_from_source` re-runs
   the recorded checkout's `install.sh` with the same arguments (guarded by
   `RBR_SNAPSHOT_REEXEC`), so a repair uses current code.
2. Refuse `EUID == 0`; start logging to
   `~/.cache/rekordbox-linux-installer/install.log`.
3. Source `lib/detect.sh`; set `DISTRO_BACKEND` (or use the `--backend` override).
4. Source and run `lib/preflight.sh` (also the whole of `--preflight`).
5. If the backend reports an existing install, offer verify / repair / reinstall /
   cancel; do not reinstall silently. Two exceptions: `--reinstall` reinstalls,
   and `--install-rekordbox` skips the backend build and only installs rekordbox
   itself (`SKIP_BACKEND`). Under `--dry-run` the run continues so every command
   is printed.
6. Dispatch to `backend-*.sh`.
7. Run `lib/desktop.sh` (support tree, wrapper), `lib/udev.sh`, then
   `lib/desktop.sh` again (icon, menu entry, desktop shortcut).
8. Offer to install rekordbox itself, through `lib/rekordbox-version.sh`'s
   measured-version policy (§6.11).
9. Run `lib/verify.sh`; on failure print the FAIL lines and exit non-zero.
10. `--dry-run` prints all of the above and exits 0 before verification.

Must be **idempotent**: on an installed system, offer verification rather than reinstall. Every mutating function must honor `--dry-run`, which is enforced by funnelling commands through `run()` / `sudo_run()`, and long steps through `run_long()`.

### 6.2 `lib/detect.sh`

```bash
detect_backend() {
    if command -v pacman >/dev/null 2>&1; then
        echo "arch"
    elif command -v apt-get >/dev/null 2>&1; then
        echo "debian"
    elif command -v dnf >/dev/null 2>&1; then
        echo "fedora"
    elif command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
        echo "docker"
    else
        echo "none"
    fi
}
```

The `none` case exits with a message listing the four supported paths and their minimum requirements. `detect_host_info` reads `/etc/os-release` without sourcing it, and `classify_host` sets the tier described in §4.

### 6.3 `lib/preflight.sh`

Checks that must pass before any backend runs. Each prints `PASS`, `WARN`, or `FAIL` with a one-line remediation hint on failure.

- **Architecture:** `x86_64` only (the bundled Wine is x86_64).
- **sudo:** present; under `--non-interactive`, `sudo -n true` must succeed. Not exercised under `--dry-run`.
- **Host tier:** see §4; this check may switch the backend to Docker or exit.
- **Commands:** backend-specific (`curl`, `git`, `make`, `makepkg`/`fakeroot`). `unzip` is required only when this run will fetch rekordbox itself (no `--rekordbox-exe`, and no local installer for the requested version).
- **Disk space:** backend-dependent, 6–20 GB free in `$HOME`.
- **Controller present:** `lsusb` contains the configured VID:PID. Default behavior is to prompt only when no vendor-wide `2b73` rule exists; when it does, the FLX4 and every other Pioneer/AlphaTheta device are already covered and no per-device rule is needed. Absence is a warning.
- **PipeWire running:** `pw-cli info 0` succeeds. **Warning**, not hard fail.
- **Kernel:** `/dev/ntsync`, `snd_seq_dummy`, running-kernel modules, rtkit. All warnings.
- **FAT32 candidate:** if a USB stick is mounted, `lsblk -f` shows `vfat`. **Warning, not hard fail**—the stick may be inserted later.
- **USB stick access:** for each attached `vfat` USB partition, `[ -r /dev/sdXN ]`. Unreadable is a **warning** with the exact symptom and the one-off ACL command; the install path adds the scoped udev rule.
- **Docker preconditions** (Docker backend only): daemon reachable, `/dev/snd`, graphical session, `/dev/dri`.

### 6.4 `lib/backend-arch.sh`

Default path downloads upstream's release installer and runs it. That script
resolves the latest release, checks the package against the release's
`SHA256SUMS`, and runs `sudo pacman -U`:

```bash
run_arch_prebuilt() {
    local script="$WORK_DIR/upstream/install.sh"
    REF_USED=master
    ensure_dir "$WORK_DIR/upstream"
    run curl -fsSL "$MRNORM_INSTALL_URL" -o "$script"
    run_long "Installing rekordbox-wine (prebuilt)" \
        "downloads the release package, verifies its SHA256SUMS, then pacman -U: 1-3 minutes" \
        -- bash "$script"
}
```

`--from-source` clones the pinned ref and builds with `makepkg -si --noconfirm`
in `packaging/`. `packaging/PKGBUILD` is confirmed present at `v0.3.0`.

### 6.5 `lib/backend-debian.sh`

```bash
run_debian_backend() {
    local ref src dist deb
    ref=$(resolve_mrnorm_ref)          # latest release tag, or --upstream-ref
    src="$WORK_DIR/upstream/rekordbox-wine"
    dist="$WORK_DIR/dist/debian"
    clone_repo "$MRNORM_REPO" "$src" "$ref"
    debian_install_build_deps "$src/packaging/debian/control"
    ( cd "$src" && ./packaging/build-deb.sh "$dist" )
    deb=$(find "$dist" -maxdepth 1 -name 'rekordbox-wine_*.deb' -print -quit)
    sudo_run apt-get install -y "$deb"
}
```

Build dependencies come from `mk-build-deps` on `packaging/debian/control`,
falling back to an explicit list (`build-essential dpkg-dev fakeroot debhelper
devscripts equivs`, mingw cross-compilers, the X11/ALSA/Pulse/GL/Vulkan
`-dev` packages). `build-deb.sh` takes the output directory as `$1`.

### 6.6 `lib/backend-fedora.sh`

```bash
run_fedora_backend() {
    local ref src dist rpm
    ref=$(resolve_mrnorm_ref)
    src="$WORK_DIR/upstream/rekordbox-wine"
    dist="$WORK_DIR/dist/fedora"
    clone_repo "$MRNORM_REPO" "$src" "$ref"
    fedora_install_build_deps "$src/packaging/rekordbox-wine.spec"
    ( cd "$src" && ./packaging/build-rpm.sh "$dist" )
    rpm=$(find "$dist" -maxdepth 1 -name 'rekordbox-wine-*.rpm' -print -quit)
    sudo_run dnf install -y "$rpm"
}
```

`fedora_install_build_deps` installs `rpm-build rpmdevtools gcc gcc-c++ make`,
then `dnf builddep -y <spec>`; it tries to install the `builddep` plugin if the
subcommand is missing. `build-rpm.sh` takes the output directory as `$1`.

### 6.7 `lib/backend-docker.sh`

```bash
run_docker_backend() {
    ensure_dir "$SUPPORT_DIR/upstream"
    clone_repo "$LEWINFOX_REPO" "$DOCKER_SRC" "$DOCKER_REF"
    REF_USED=master
    ( cd "$DOCKER_SRC" && make container )
    docker_host_setup
}
```

`make install` is upstream's interactive orchestrator: it rewrites `/etc` files,
installs its own desktop entry pointing at the checkout, and asks questions. This
installer deliberately does **not** call it. It builds the image, then writes the
host files itself, no-clobber:

- `/etc/modules-load.d/rekordbox-wine.conf` → `ntsync`
- `/etc/modprobe.d/rekordbox-wine.conf` → `blacklist snd_seq_dummy`
- `/etc/udev/rules.d/60-pioneer-ddj.rules` (only if no rule covers vendor `2b73`)

The wrapper execs `$DOCKER_SRC/run.sh`, which passes `--check` / `--install` /
`--latest` through to the container's `rekordbox-wine`.

### 6.8 `lib/udev.sh` — Controller Rule Generation

The only place the installer writes outside `$HOME`, and only with `sudo`.

**First, look for an existing rule that already covers the device.** MrNorm's
package installs a vendor-wide `60-pioneer-ddj.rules` matching `idVendor=="2b73"`
with no `idProduct`, so every Pioneer/AlphaTheta controller is already covered and
nothing needs writing. `find_covering_rule` checks `/etc`, `/usr/lib`, and `/run`,
and treats a vendor-only line as covering every product from that vendor.

Only when nothing covers the VID:PID is a device-specific rule written:

```bash
install_controller_rule() {
    local vid_pid="$1"  # e.g. "2b73:0045"
    local vid="${vid_pid%%:*}"
    local pid="${vid_pid##*:}"
    local content path
    path="/etc/udev/rules.d/60-rekordbox-controller-$vid-$pid.rules"
    content=$(<"$TEMPLATE_DIR/60-rekordbox-controller.rules.in")
    content=${content//__VID__/$vid}
    content=${content//__PID__/$pid}
    install_root_file "$path" "$content"     # no-clobber, records the path
    sudo udevadm control --reload-rules
    sudo udevadm trigger --subsystem-match=hidraw
}
```

Template (`templates/60-rekordbox-controller.rules.in`):

```
KERNEL=="hidraw*", ATTRS{idVendor}=="__VID__", ATTRS{idProduct}=="__PID__", MODE="0660", TAG+="uaccess"
```

**Never use a `99-` prefix and never use `GROUP="plugdev"`.** `plugdev` does not
exist on every distribution, and rules above 73 run after systemd has already
consumed `uaccess`. `MODE="0660"` plus `TAG+="uaccess"` is what upstream uses.

**Do not clobber anything.** The installer never overwrites an existing rule; if
a different file already covers the device, it reports that and stops. Files it
creates are recorded in `$SUPPORT_DIR/state/created-files` so `--uninstall` can
remove exactly those.

#### USB stick access (`install_usb_access_rule`)

A second, independent rule, installed by default and skipped with
`--no-usb-access`:

```udev
ACTION=="add|change", SUBSYSTEM=="block", ENV{ID_BUS}=="usb", ENV{ID_FS_TYPE}=="vfat", TAG+="uaccess"
```

Wine's `mountmgr` runs as the desktop user and opens the partition to read the
FAT boot sector. `udisks` grants the mounted filesystem, not the block device,
so the open fails and Wine reports the volume as **NTFS with serial
`0000-0000`**; rekordbox then marks a perfectly good FAT32 stick as an
inaccessible device (upstream issue #6, patch `0011`/`RBW-FATSTATFS`). This is
not a filesystem problem and never a reason to reformat, relabel, or rewrite
`export.pdb`.

- Scope: `vfat` on USB buses only. Never a bare `SUBSYSTEM=="block"`, never
  `MODE="0666"`.
- Same rules as the controller rule: `60-` prefix, `uaccess`, no-clobber,
  recorded for `--uninstall`.
- `find_usb_access_rule` treats an existing rule that combines `uaccess`, a
  `block` subsystem, and `vfat` as coverage; nothing is written in that case.
- `usb_vfat_partitions` is the shared probe: `lsblk -f -n -o NAME,FSTYPE,TRAN,RM`,
  keeping `$2 == "vfat"` and `$3 == "usb" || $4 == 1`. `TRAN` is only reported on
  the parent disk, but `RM` is inherited by its partitions.
- Preflight warns when an attached `vfat` USB partition is not readable by the
  user; verify warns the same way and names the ACL. Warn, never fail: a stick
  may be attached and simply not in use.
- Installing the rule reloads udev and triggers the `block` subsystem. The ACL
  still arrives on the next replug; before that, the one-off
  `sudo setfacl -m "u:$USER:r--" /dev/sdX1` works.

### 6.9 `lib/desktop.sh` — Desktop Entry Generation

Generates a minimal, spec-compliant `.desktop` entry pointing at the wrapper. It
also writes the wrapper and installs the support tree.

- **Support tree:** copies `install.sh`, `lib/`, `templates/`, and `assets/` to
  `$SUPPORT_DIR` (`~/.local/share/rekordbox-linux-installer`), fetches
  `pdbcheck.py` into `$SUPPORT_DIR/bin`, and records backend, upstream ref,
  commit, install date, and the checkout path (`state/source_dir`) under
  `$SUPPORT_DIR/state`. The snapshot cannot update itself: a run from
  `$SUPPORT_DIR` re-execs the recorded checkout's `install.sh` when that
  directory still exists, guarded by `RBR_SNAPSHOT_REEXEC` against loops. If the
  checkout is gone, it runs standalone and says so.
- **Wrapper:** `~/.local/bin/rekordbox`, owned by the installer (identified by a
  `Managed by rekordbox-linux-installer` comment). It execs
  `/usr/bin/rekordbox-wine` natively or `.../upstream/rekordbox-linux/run.sh`
  under Docker, passing all arguments through. An existing non-managed wrapper is
  backed up, not discarded.
- **Icon:** the eight PNGs in `assets/icons/` (rendered once from the app's own
  `skins/rekordbox_256x256.png`, on the vendor's `#1B1A1F` tile so they read on
  light and dark panels) are copied to
  `$XDG_DATA_HOME/icons/hicolor/<size>x<size>/apps/rekordbox.png`. The .desktop
  files name it as `Icon=rekordbox`; with no assets, the `Icon=` line is removed
  rather than left dangling. The icon cache is refreshed only when
  `hicolor/index.theme` exists. Recorded paths let `--uninstall` remove exactly
  those PNGs, since binary files cannot carry the text marker.
- **Menu entry:** `~/.local/share/applications/rekordbox.desktop`.
- **Desktop shortcut:** `$RBR_DESKTOP_DIR`, else `xdg-user-dir DESKTOP`, else
  `~/Desktop`, written from the same body, `chmod 755`, with a best-effort
  `gio set … metadata::trusted true`. The resolved directory must already exist
  (or `RBR_DESKTOP_DIR` must be set); `$HOME` from `xdg-user-dir` is treated as
  "no desktop directory", never as a target. The path is recorded in
  `state/desktop_shortcut` so uninstall finds it after an xdg-user-dirs change.
- **Duplicate hiding:** upstream's package installs a system-wide
  `rekordbox-wine.desktop`. A user-level `rekordbox-wine.desktop` containing
  `Hidden=true` shadows it, so the menu shows one rekordbox and it goes through
  the wrapper. A user-customised file with that name is left alone (with a
  warning that the menu may show two entries).

Never overwrite a `.desktop` entry the user wrote. Replaced entries and
shortcuts are backed up with a timestamp suffix. `update-desktop-database` is
run when available.

Template (`templates/rekordbox.desktop.in`):

```ini
[Desktop Entry]
Type=Application
Name=rekordbox
Comment=Pioneer DJ rekordbox (isolated Wine)
Exec=__EXEC__
Icon=__ICON__
Terminal=false
Categories=AudioVideo;Audio;Music;
StartupWMClass=rekordbox.exe
X-Rekordbox-Linux-Installer=true
```

**Design rules:**

- `Exec` **must** point to the installer's wrapper (`~/.local/bin/rekordbox`), never to Wine directly. This preserves the system-Wine isolation guarantee.
- **No `MimeType` or file associations.** rekordbox does not need to open arbitrary files from the file manager, and adding MIME types risks interfering with Wine's own file associations.
- **Ship the icon.** `Icon=` must be a themed name that resolves under the user `hicolor` tree, or an absolute path that exists; never point at a file the installer did not install. The artwork is AlphaTheta's, taken from the app itself; this repo only tiles and resizes it.
- **`StartupWMClass=rekordbox.exe`** improves taskbar grouping on GNOME and KDE. If the actual class differs in testing, adjust the template.

### 6.10 `lib/verify.sh`

After any backend completes, run:

1. Package presence and version, per backend; `rbw-runtime-check` (or the
   container equivalent) for Wine runtime health. Do **not** treat
   `rekordbox-wine --check` failing as a package problem before rekordbox is
   installed.
2. Wrapper exists and is executable; locate `rekordbox.exe` in the prefix, and
   only then run `rekordbox-wine --check` (or `run.sh --check`).
3. The installed rekordbox build against upstream's measured list; name the
   newest measured version and the two commands that switch to it.
4. udev coverage for the configured VID:PID or vendor `2b73`, and `hidraw`
   permissions/ACLs.
5. Each attached `vfat` USB partition is readable by the user; warn, never
   fail, and name the ACL otherwise.
6. The `.desktop` entry exists, its `Exec` resolves to the wrapper, and the
   duplicate entry is hidden.
7. If a stick is mounted, run `pdbcheck.py` on `export.pdb` and report the
   structural verdict. A `FAIL:` line or an out-of-range table fails; the
   demo-track probes being absent does not, because they only exist in
   upstream's fixture (upstream issue #7).
8. Print the caveats (controller status, USB export, FAT32, the 7.2.19 crash and
   the update-prompt warning) and a structured summary suitable for a bug report.

### 6.11 `lib/rekordbox-version.sh` — Which rekordbox build

Two vendor facts drive this library:

1. The download page lists exactly **one** installer, the current release.
2. The ver. 7 FAQ keeps a **rolling** archive:
   `https://rekordbox.com/en/support/faq/v7/#faq-q700017`. It carries at most the
   previous release; older builds are deleted and their CDN URLs return HTTP 403.
   At the time of writing it lists **7.2.20 only** — 7.2.17 and 7.2.18 are gone.
   Never assume a measured build is downloadable. The URLs carry opaque timestamp
   directories, so the page is the index; never construct a CDN path.

Upstream's `fetch-rekordbox.sh` only reads the download page, so this library
reads both. It answers three questions and nothing else:

- **Measured?** `measured_rekordbox_versions` reads the package's
  `supported-rekordbox.txt` (or a fetched copy), `newest_measured_version` picks
  the default target, and `rekordbox_measurement_status` returns
  `measured | unmeasured | unknown`. `unknown` warns and proceeds: a packaging or
  network gap must not silently decide what a user may run.
- **Where is the file?** `rekordbox_release_url` resolves a version from the FAQ
  index, falling back to the download page for the current release.
  `prepare_rekordbox_installer` prefers a local `.exe`, then a hash-verified
  local `.zip` (including `~/Downloads`; identity is the SHA256, not the
  filename), then a download into `~/.cache/rekordbox-wine`. It distinguishes
  "not listed" from "listed but HTTP 403/404" (which evicts the cached FAQ page,
  because a stale page keeps advertising dead links), verifies the pinned SHA256
  when one exists, and unpacks the `.exe` (the launcher's `--install` takes an
  `.exe`, not the vendor's zip). It records the result in
  `REKORDBOX_INSTALLER_PATH` rather than stdout, so the download banner and hash
  report can own the terminal.
- **Where does Docker see it?** `container_installer_path` maps a host path under
  `~/.cache/rekordbox-wine` to `/home/dj/.cache/rekordbox-wine/...`, because
  lewinfox's `run.sh` bind-mounts that directory. Anything else is copied into
  the cache first.

**When the vendor drops the build**, `rekordbox_supply_own_hint` prints the exact
filename, pinned SHA256, cache path, and `--rekordbox-exe` command.
`pick_installer_file` opens a file picker (`zenity` → `kdialog` → `yad`, else a
terminal path prompt), `stage_installer_file` validates the choice (a zip must
match its pin; a mismatch is refused, not merely warned about), and
`stage_installer_exe` unpacks it. All three live in the library so
`tests/version.sh` can exercise them offline. In an interactive run
`install.sh` gives the user up to three picks and re-checks the version policy
afterwards. `--non-interactive` never opens a dialog: it prints the hint and
fails. A failure during the *offer* at the end of a normal install skips
rekordbox rather than failing the whole run; `--install-rekordbox`,
`--rekordbox-version` and `--rekordbox-exe` set `REKORDBOX_EXPLICIT`, which makes
the same failure exit non-zero.

**Version policy (flag-only consent):**

| Invocation | Result |
|---|---|
| no version flag | newest measured build (7.2.18): local file, archive, then picker / supply-own |
| `--rekordbox-version X` | that build: local file first, else the rolling archive |
| `--rekordbox-exe PATH` | that file (`.exe` or `.zip`); a zip is identified by SHA256 |
| unmeasured version | refused unless `--allow-unmeasured` |
| `--allow-unmeasured`, no version | measured build if downloadable, else the newest build the vendor lists |
| `--force` | never implies `--allow-unmeasured` |

Pinned hashes live in `rekordbox_known_sha256`: 7.2.17 from upstream's
`recipes/rb7.recipe`, 7.2.18 measured locally. `rekordbox_version_for_sha256`
maps a hash back to its version, which is how a mirror's differently-named zip
is recognised. An unpinned (newly measured) version downloads, prints its hash,
and is not refused — otherwise every vendor release would need a code change
before anyone could install it.

**Third-party mirrors are documentation-only.** `README.md` and
`docs/README.md` name Uptodown's versions page as an unofficial source (its
7.2.18 zip matches the pin), but the installer never scrapes or auto-downloads
from it. User docs must label it unofficial, require SHA256 verification, and
tell the reader to take the zip rather than a bundled downloader. Keep the
landing page to one short paragraph and the link to the versions page, never a
file.

`templates/rekordbox.wrapper.in` sends a bare `--install` or `--latest` back
through the installer, so the launcher cannot bypass the gate. An explicit
`--install <file>` passes straight through.

Tests are offline: `tests/version.sh` sets `RBR_REKORDBOX_FAQ_HTML`,
`RBR_SUPPORTED_FILES` and poisons `curl`, and needs no package and no network. It
covers the rolling-archive state (7.2.20 only), a dropped build failing cleanly,
HTTP 403 evicting the cached page, hash-based identity, the supply-own hint, and
the picker's refusal of a zip that does not match its pin.

### 6.12 Long steps and progress

Every step that can run for more than a minute goes through
`run_long <label> <expectation> -- <command...>`:

- It prints what is about to happen and a realistic time range.
- It says that long silences are normal, because that is the actual user
  problem: a silent 40-minute compile looks like a hang.
- It wraps the command in `stdbuf -oL -eL` so compiler output arrives in lines
  rather than 4 KB bursts.
- It starts a heartbeat that prints elapsed time every 60 seconds
  (`RBR_HEARTBEAT_SECONDS` overrides it) and stops it on success, failure, and
  `cleanup()`.
- It honours `--dry-run` with the same single `+` line style as `run()`.
- It propagates the command's exit status. Callers branch on it, so the status
  is load bearing: `cmd || rc=$?`, never `if ! cmd; then rc=$?` (which captures
  the status of the negation, always 0).

Current users: the Arch prebuilt installer and `makepkg`, `build-deb.sh`,
`build-rpm.sh`, `make container`, and rekordbox's own installer. Debian builds
export `DH_VERBOSE=1`; the Docker build exports `BUILDKIT_PROGRESS=plain`.

---

## 7. Acceptance Criteria

Work is complete when all of the following hold:

- [ ] `install.sh --dry-run` prints the detected backend and every command it *would* run, executing none. `tests/dry-run.sh` proves this for all four backends.
- [ ] Arch: clean run installs MrNorm's package; the bundled runtime check passes.
- [ ] Debian: `build-deb.sh` produces a `.deb`; `apt install` succeeds.
- [ ] Fedora: `build-rpm.sh` produces an `.rpm`; `dnf install` succeeds.
- [ ] Docker fallback: lewinfox image built with `make container`; host files written no-clobber; wrapper calls `run.sh`.
- [ ] udev rule uses `--controller-vid-pid`; default is no hardcoded value, and no redundant prompt when a vendor-wide `2b73` rule already covers the device.
- [ ] Existing upstream udev rules are not overwritten; covered devices need no new rule.
- [ ] Installer-created udev rules use a `60-` prefix and `uaccess`, never `99-` or `plugdev`.
- [ ] The default install writes `60-rekordbox-usb-access.rules` scoped to USB-bus `vfat` partitions with `TAG+="uaccess"`, records it, and `--uninstall` removes it; `--no-usb-access` skips writing it and says why.
- [ ] Preflight and `--verify` warn when an attached FAT32 USB partition is not readable by the user, and name the ACL; neither fails the run.
- [ ] A real `export.pdb` without `pdbcheck.py`'s demo tracks is reported as structurally sound, not failed (`pdbcheck_structurally_sound`).
- [ ] A `.desktop` entry exists at `~/.local/share/applications/rekordbox.desktop`, its `Exec` resolves to the wrapper, and it appears in the application menu after `update-desktop-database`.
- [ ] An existing `.desktop` entry that already points at a wrapper is left untouched.
- [ ] Upstream's duplicate menu entry is hidden, unless the user customised that filename.
- [ ] The rekordbox icon is installed at every shipped size under `~/.local/share/icons/hicolor`, the menu entry names it (`Icon=rekordbox`), and `--uninstall` removes exactly the recorded PNGs while leaving a user's own `rekordbox` icon alone.
- [ ] A desktop shortcut exists at the resolved desktop directory, launches the wrapper, is executable and managed, and is removed by `--uninstall`; a user-written shortcut at the same name is left untouched.
- [ ] With the icon assets missing, the entry is still valid and carries no `Icon=` line (`tests/integration.sh`).
- [ ] `shellcheck` passes on every `.sh` file (`tests/shellcheck.sh`).
- [ ] Re-running `install.sh` on an installed system offers verification, not reinstall.
- [ ] `--uninstall` removes only installer-managed files and prints how to remove the package and library.
- [ ] The installer never invokes `wine` from `$PATH` (`tests/dry-run.sh` poisons it).
- [ ] The default rekordbox install target is the newest **measured** build. It is taken from a local file, a hash-verified zip, or the vendor's rolling archive; when the vendor has dropped it the installer prints the filename and pin and offers a file picker, and `tests/version.sh` proves the index, 403 handling, and policy offline.
- [ ] A dropped measured build does not fail a normal install: the interactive offer skips rekordbox and verification still runs, while an explicit `--install-rekordbox` exits non-zero with the supply-own hint. `--non-interactive` never opens a picker.
- [ ] `--allow-unmeasured` with no version falls back to the newest build the vendor lists when the measured build is not downloadable; it still requires the flag.
- [ ] A zip chosen through `--rekordbox-exe` or the picker is identified by its SHA256, so a mirror's differently-named copy works; a pin mismatch is refused either way, and the refusal names the expected and received hashes.
- [ ] Docs name Uptodown's versions page only as an unofficial mirror, require hash verification, and tell the reader to download the zip rather than a bundled downloader; the installer never scrapes or auto-downloads from it.
- [ ] User docs keep to one build: 7.2.18 is the version to install, 7.2.19 is named once as the reason not to update, and no other version number appears.
- [ ] The update-prompt warning appears in `README.md`, `docs/README.md`, `--help`, and `print_caveats`, including the remedy (move the newer build aside, reinstall 7.2.18).
- [ ] An unmeasured release (e.g. 7.2.19) is refused without `--allow-unmeasured`, and `--force` does not override that (`tests/dry-run.sh`).
- [ ] Long steps announce their expected duration, tick elapsed time, and honour `--dry-run` with a single `+` line (`run_long`).
- [ ] README surfaces the controller status precisely (DDJ-400 upstream-measured; FLX4 user-confirmed full pass, upstream-unmeasured; other hardware untested), plus the one-deck USB export result (XDJ-AZ, firmware 1.30; upstream-unmeasured, other hardware untested) and 7.2.19-crashes, and all are printed at install time.

---

## 8. OpenCode Skills and Agents

These are suggested configurations for a working session, not files that ship in
this repository. If the skills are not configured, follow the same rules directly
from this document.

### Skill: `rekordbox-wine-upstream-map`

**Load when:** any task touches backend scripts or udev rules.

**Contents:** concise map of the two upstream repos, what each provides, which file does what, layout quirks, and lewinfox's pinned commit. Prevents re-deriving upstream structure on every task.

### Skill: `cross-distro-bash-conventions`

**Load when:** any task edits shell scripts in this repo.

**Contents:** project bash conventions—`set -euo pipefail`, shellcheck-clean, one function per backend, no `eval`, `sudo` only for `/etc/udev/rules.d`, `--dry-run` honored in every mutating function.

### Subagent: `installer-smoke-tester`

**Mode:** `subagent`

**Purpose:** run the installer against each backend in a throwaway container (`archlinux:latest`, `debian:stable`, `fedora:latest`) or, for host-native paths, against `--dry-run` plus `shellcheck`. Report which backends are green without modifying the host.

**Why a subagent:** container smoke testing is noisy, slow, and stateful. Isolating it keeps the main session focused.

---

## 9. Upstream Questions — Resolved

These were open when the spec was written; they are answered here against the
`v0.3.0` tree and lewinfox's `9eaf788`. Keep them updated if upstream moves.

1. **MrNorm repo layout.** `packaging/` contains `PKGBUILD`, `PKGBUILD.release`,
   `build-deb.sh`, `build-rpm.sh`, `debian/`, `rekordbox-wine.spec`, and
   `60-pioneer-ddj.rules`. Both build scripts accept an output directory as `$1`.
   `bin/install.sh` is the release installer for Arch (downloads the prebuilt
   package, verifies `SHA256SUMS`, `sudo pacman -U`).
2. **Does the package install a controller udev rule?** Yes:
   `/usr/lib/udev/rules.d/60-pioneer-ddj.rules`, vendor-wide
   (`idVendor=="2b73"`, no `idProduct`). It already covers the FLX4 and every
   other Pioneer/AlphaTheta device. `lib/udev.sh` therefore checks for coverage
   first and only writes a device-specific rule when nothing covers the VID:PID.
3. **Does lewinfox expose `make install`?** Yes, but it is an interactive
   six-step orchestrator that also rewrites host `/etc` and installs a desktop
   entry pointing at its checkout. The installer uses `make container` instead and
   writes host files itself.
4. **Does MrNorm's launcher accept a controller VID:PID override?** No. The
   launcher has no controller flags; access is entirely udev. Per-device rules are
   the supported mechanism.
5. **`pdbcheck.py` invocation.** `python3 pdbcheck.py <path/to/export.pdb>`,
   successful output contains `VERDICT: structurally sound`. The package ships it
   at `/usr/share/rekordbox-wine/bin/pdbcheck.py`; the installer also downloads a
   copy to `$SUPPORT_DIR/bin` for the Docker path.
6. **Does the package install a `.desktop` file?** Yes: a system-wide
   `rekordbox-wine.desktop` whose `Exec` runs the package launcher (not system
   Wine). The installer does not overwrite it; it shadows it with a user-level
   `rekordbox-wine.desktop` containing `Hidden=true`, and installs its own
   `rekordbox.desktop` pointing at the wrapper.

---

## 10. Working Notes for the Agent

- §9 is resolved. If upstream changes its layout or flags, update §9 and the code together.
- Keep `lib/detect.sh` and `lib/preflight.sh` backend-agnostic and testable without upstream.
- Implement backends in order of confidence: Arch → Debian → Fedora → Docker.
- Run `bash tests/all.sh` after every backend change.
- **Do not invent upstream behavior.** If a script name or path differs from this document, update the document and the code together.
- Surface the caveats (controller status: DDJ-400 upstream-measured, FLX4 user-confirmed but upstream-unmeasured, other hardware untested; USB export user-confirmed on one XDJ-AZ running firmware 1.30, upstream-unmeasured, other decks untested; 7.2.19 crashes; decline rekordbox's update prompt) in user-facing output, not just the README.
- The `.desktop` `Exec` must resolve to the wrapper—never to Wine directly—or the system-Wine isolation guarantee is broken.
- Desktop integration is managed but reversible: the icon, both entries and the shortcut are recorded so `--uninstall` removes only those. Never clobber a file the user wrote, and never invent `~/Desktop` when the session has none.
- Every mutating command goes through `run()` or `sudo_run()`; that is what makes `--dry-run` trustworthy. `tests/dry-run.sh` enforces it with poisoned `wine` and `sudo` shims. Long steps go through `run_long()` for the same reason.
- The default rekordbox target is the newest **measured** build (`lib/rekordbox-version.sh`), never "whatever the vendor publishes". The vendor's ver. 7 FAQ is a rolling archive that can drop a measured build; when it does, offer the picker in an interactive run and the exact filename/pin/`--rekordbox-exe` in a non-interactive one. Do not invent CDN paths, and do not pin a hash you have not verified.
- Do not add a `wine` invocation, a `99-` udev rule, a `plugdev` group, a hardcoded DDJ-400 PID, or a `.desktop` `Exec` that bypasses the wrapper.
- USB sticks fail in a way that looks like a bad filesystem but is not: Wine's `mountmgr` cannot read the partition node, so the volume is reported as NTFS with serial `0000-0000`. Check `[ -r /dev/sdXN ]` before blaming FAT32, and never reformat or relabel a user's stick to "fix" it.