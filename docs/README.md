# rekordbox on Linux

Run Pioneer DJ's rekordbox on Linux through an isolated, patched Wine—without
installing, modifying, or even calling your distribution's Wine.

This installer is a thin orchestrator. The Wine patches, the package, and the
launcher come from [MrNorm/rekordbox-wine]; the container image comes from
[lewinfox/rekordbox-linux]. This repository only decides which of those fits
your host, runs the right build, and wires up the launcher, the menu entry, and
controller access.

[MrNorm/rekordbox-wine]: https://github.com/MrNorm/rekordbox-wine
[lewinfox/rekordbox-linux]: https://github.com/lewinfox/rekordbox-linux

---

## Before you start

- **Controllers are confirmed on a DDJ-400 (upstream) and an FLX4**
  (`2b73:0045`: a full performance pass on Zorin OS 18.2 with 7.2.18, no
  per-device rule). Other hardware is untested.
- **USB export has been read by a real deck once**: a FAT32 stick exported from
  7.2.18 on Linux, never touched by Windows, played every track on an **XDJ-AZ
  on firmware 1.30**. One deck and one firmware; everything else is untested.
  rekordbox accepts **FAT32 only** — exFAT is rejected as badly formatted.
- **rekordbox 7.2.19 crashes** at startup on this Wine stack. The installer
  therefore installs the measured build, **7.2.18**, and refuses newer builds
  unless you pass `--allow-unmeasured`. DO NOT CLICK ALLOW IN THE REKORDBOX UPDATE PROMPT for this reason.
- **For advice on installing 7.2.18** see the [Installing Rekordbox Itself](#installing-rekordbox-itself) subsection

All of this is printed again at the end of every install and verification.

---

## Quick start

```sh
git clone https://github.com/AilaScott/rekordbox-linux-installer.git
cd rekordbox-linux-installer

./install.sh --dry-run     # see every command it would run, change nothing
./install.sh               # do it
```

The installer runs as your user. It uses `sudo` only to install packages and to
write module and udev configuration under `/etc`.

When it finishes, launch rekordbox from your application menu, or run:

```sh
rekordbox
```

### If `~/.local/bin` is not on your `PATH`

The installer warns about this. Either add it:

```sh
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc
```

or call the wrapper by its full path: `~/.local/bin/rekordbox`.

---

## Installing rekordbox itself

The package is the Wine runtime, not rekordbox. You need a Windows installer file
for one specific build, **7.2.18**. This project does not redistribute it.

### 1. Get the file

If you do not already have `Install_rekordbox_x64_7_2_18.zip`, Uptodown keeps an
archive of older Windows builds:

<https://rekordbox.en.uptodown.com/windows/versions>

It is an **unofficial mirror**, not affiliated with AlphaTheta or this project,
and it may disappear. Take the **zip**, not any bundled downloader, and ignore
the site's other offers. AlphaTheta's licence still governs the software.

The installer also tries the vendor's own archive first, but that only ever holds
the current release, so 7.2.18 is usually gone from it. When that happens it
offers a file picker.

### 2. Check it

```sh
sha256sum ~/Downloads/Install_rekordbox_x64_7_2_18.zip
```

It must print exactly this:

```
b89e36879dcb1dfb34fd245f55a20f993f72d6aed31a21f841a29e125e69a1a3
```

If it does not, stop. That is the wrong file, a truncated download, or something
this project never measured.

### 3. Install it

```sh
./install.sh --rekordbox-exe ~/Downloads/Install_rekordbox_x64_7_2_18.zip
```

That is the whole command; `--rekordbox-exe` implies `--install-rekordbox`. You
can also just run `./install.sh` and answer yes when it offers, then pick the zip
in the file dialog.

The filename does not have to match — a zip is identified by its SHA256 — but
keeping the version in the name helps when you have several. A zip whose hash
does not match the pin is refused.

### Do not accept rekordbox's update prompt

When rekordbox offers to update itself, decline it. The update installs a newer
build under `Program Files/rekordbox/`, the launcher starts the highest version
it finds, and that build crashes at startup on this Wine stack. 7.2.18 is the
version upstream has measured; stay on it.

If you already accepted an update, move that build aside and reinstall 7.2.18:

```sh
mv "…/prefix/drive_c/Program Files/rekordbox/rekordbox <version>" \
   "…/prefix/drive_c/Program Files/rekordbox/rekordbox <version>-old"
./install.sh --rekordbox-exe ~/Downloads/Install_rekordbox_x64_7_2_18.zip
```

That is also how you switch builds in general: rekordbox never downgrades in
place, and the launcher always picks the highest directory.

`--allow-unmeasured` installs whatever the vendor currently publishes, at your
risk. `--non-interactive` never opens the picker: it prints the filename and hash
it expects and stops.

---

## Requirements

| Backend | Detected by | Needs | First install takes |
|---|---|---|---|
| Arch | `pacman` | `curl` (the release installer handles the rest) | 2–5 min |
| Debian/Ubuntu | `apt-get` | `git`, `curl`, build tools (installed for you) | 20–60 min |
| Fedora | `dnf` | `git`, `curl`, `rpm-build` (installed for you) | 20–60 min |
| Docker | `docker` | `docker`, `make`, `git`, a reachable daemon, `/dev/snd` | 15–30 min |

Debian and Fedora compile the pinned Wine from source, which is why they are
slow. Arch downloads upstream's prebuilt, SHA256-verified package.

## What it installs

| Piece | Native (Arch / Debian / Fedora) | Docker fallback |
|---|---|---|
| Runtime | MrNorm's package, with Wine **inside the package** | `rekordbox-wine` image from lewinfox |
| Launcher | `/usr/bin/rekordbox-wine` | `run.sh` from the checkout |
| Wrapper | `~/.local/bin/rekordbox` | same |
| Menu entry | `~/.local/share/applications/rekordbox.desktop` | same |
| Icon | `~/.local/share/icons/hicolor/<size>/apps/rekordbox.png` | same |
| Desktop shortcut | `~/Desktop/rekordbox.desktop` (or your `xdg-user-dir DESKTOP`) | same |
| Controller access | upstream's vendor-wide udev rule, plus a per-device rule if you ask | per-device rule written on the host |
| USB stick access | `60-rekordbox-usb-access.rules`: `uaccess` on USB-bus `vfat` partitions | same host rule |
| Support files | `~/.local/share/rekordbox-linux-installer` | same, plus the checkout |

System Wine is never used. The wrapper execs either the package's own launcher
or `run.sh`, and the `.desktop` `Exec` always points at the wrapper—never at
`wine`.

The icon is the rekordbox mark from the app itself, installed at eight sizes so
it looks sharp in the menu, the dock and the taskbar. On GNOME, a desktop
shortcut needs a one-time right-click → **Allow Launching**; the installer sets
the trust flag where it can, but GNOME keeps its own record. If your session has
no Desktop directory, the shortcut is skipped rather than inventing `~/Desktop`.

## How the host is chosen

Detection order is `pacman` → `apt-get` → `dnf` → Docker, because the package
manager is a better signal than the distribution name; Manjaro, Pop!\_OS and
Nobara inherit their parent automatically. Hosts outside upstream's tested set
(Arch, Debian 13, Fedora 43) are warned, and one too old for the bundled Wine is
offered Docker instead — as are immutable Fedora hosts (`rpm-ostree`), where a
layered package may not survive an image update. `--backend` overrides detection
and `--force` proceeds anyway.

---

## Controllers

Upstream's package ships a vendor-wide udev rule for Pioneer/AlphaTheta
(`idVendor 2b73`). It covers every Pioneer controller, including the FLX4, with
no configuration. The installer detects it and leaves it alone, and does not ask
for a VID:PID when it is present.

The FLX4 has been through a full performance pass on Zorin OS 18.2 with
rekordbox 7.2.18 (detection, PC MASTER OUT, jog wheels, LEDs, pads, FX, hot
cues). Upstream's own measurements use a DDJ-400. Other hardware is untested.

If your controller is not covered — a different vendor, a distro without the
package's rule, or the Docker path where nothing is installed system-wide —
pass its ID:

```sh
./install.sh --controller-vid-pid 2b73:0045
```

Then unplug and replug the controller. Under Docker, connect it **before**
launching: the container only sees devices present at start.

## USB export

rekordbox accepts **FAT32 only**. Wine cannot report an exFAT volume as a valid
removable drive, so rekordbox rejects it as badly formatted. The installer warns
when it sees a non-FAT32 removable drive but never formats anything — back up and
reformat yourself, deliberately.

Wine also has to read the partition's FAT boot sector to learn the volume serial.
On a default desktop you may not have permission to do that, and rekordbox then
shows a perfectly good stick as an inaccessible device. The installer adds a
scoped udev rule (`60-rekordbox-usb-access.rules`) that fixes it; opt out with
`--no-usb-access`. See [Troubleshooting](#troubleshooting) if it still fails.

After exporting, verification runs upstream's `pdbcheck.py` against any mounted
`PIONEER/rekordbox/export.pdb` and reports whether the database is structurally
sound. The one hardware pass so far is a `NO NAME` stick exported from 7.2.18 on
Linux: an **XDJ-AZ on firmware 1.30** loaded and played every track. If you test on other decks, let me know in the Issues page!.

---

## Everyday commands

```sh
rekordbox              # launch
rekordbox --check      # report problems, change nothing
rekordbox --setup      # re-run Wine configuration in the prefix
```

Installer commands:

```sh
./install.sh --preflight          # checks only, print the verdict
./install.sh --verify             # verify an existing installation
./install.sh --repair             # rewrite wrapper, menu entry, udev rules
./install.sh --reinstall          # install again
./install.sh --install-rekordbox  # install 7.2.18, or prompt for the file
./install.sh --uninstall          # remove what this installer created
```

Re-running `./install.sh` on an installed system offers verify / repair /
reinstall / cancel instead of silently reinstalling. A bare `rekordbox --install`
is routed through this installer, so the version check applies there too;
`rekordbox --install /path/to/Installer.exe` passes straight through.

The installer copies itself to `~/.local/share/rekordbox-linux-installer`, so the
wrapper and menu entry survive deleting the checkout. That copy re-runs the
checkout recorded at install time, so repairs use current code; if the checkout is
gone it runs standalone and says so.

---

## Troubleshooting

**rekordbox offered an update, and now it crashes at startup.**
That is the update. Rekordbox installs the new build alongside the old one and
the launcher starts the highest version, which this Wine stack cannot run. Move
it aside and reinstall 7.2.18:

```sh
mv "…/prefix/drive_c/Program Files/rekordbox/rekordbox <version>" \
   "…/prefix/drive_c/Program Files/rekordbox/rekordbox <version>-old"
./install.sh --rekordbox-exe ~/Downloads/Install_rekordbox_x64_7_2_18.zip
```

Decline the prompt next time. `./install.sh --verify` names what is installed.

**The menu shows two rekordbox entries.**
Upstream installs a system-wide `rekordbox (Wine)` entry. The installer hides it
with a user-level `rekordbox-wine.desktop` containing `Hidden=true`. If you had
your own customised entry with that name, it is left untouched and the duplicate
stays. Delete your customised file, or run `./install.sh --repair`.

**The controller does nothing.**
Check that a rule covers it:

```sh
ls /etc/udev/rules.d/ /usr/lib/udev/rules.d/ | grep -i pioneer
```

Then replug. Under Docker, the controller must be connected before launching.
Also check that `snd_seq_dummy` is not loaded—its MIDI loopback can shadow the
controller:

```sh
grep snd_seq_dummy /proc/modules
sudo modprobe -r snd_seq_dummy
```

**rekordbox shows the USB stick as an inaccessible device.**
The filesystem is usually fine. Wine's `mountmgr` runs as you and must read the
partition's FAT boot sector; on a default desktop that device node is
`root:disk`, and `udisks` gives you only the mounted filesystem. The open fails,
Wine reports the volume as NTFS with serial `0000-0000`, and rekordbox rejects
it. Check with:

```sh
ls -l /dev/sdX1          # brw-rw---- root disk
getfacl /dev/sdX1        # no user: entry means Wine cannot read it
```

The installer adds `/etc/udev/rules.d/60-rekordbox-usb-access.rules`, which
grants `uaccess` on `vfat` partitions on USB buses only. If it was skipped with
`--no-usb-access`, or the stick was attached before the rule, run
`./install.sh --repair`, or apply the ACL for the current session and relaunch
rekordbox:

```sh
sudo setfacl -m "u:$USER:r--" /dev/sdX1
```

A stick whose serial is correct but whose name reads `NO NAME` is fine: Wine
takes the label from the FAT boot sector, while `udisks` takes it from the
root-directory entry. The serial is what rekordbox validates. This is upstream
[issue #6](https://github.com/MrNorm/rekordbox-wine/issues/6); patch `0011`
(`RBW-FATSTATFS`) would take the type, serial and label from `udisks` and make
raw device access unnecessary, but it is not in the released package yet.

**No audio from the controller's outputs.**
Wine talks to ALSA directly while PipeWire owns the device. Upstream's shipped
configuration is verified on a DDJ-400 with PC MASTER OUT; other paths are
untested. Check `pw-cli list-objects | grep -i -e flx4 -e ddj` to confirm
PipeWire sees the interface.

**`rekordbox --check` fails.**
It exits non-zero before rekordbox itself is installed—that is expected. Use
`--verify` for the package-level check (`rbw-runtime-check`) instead. Once
rekordbox is installed, `--check` verifies the patches.

**`rekordbox-wine --check` says `60-pioneer-ddj.rules` is missing.**
Its controller check looks only in `/etc/udev/rules.d`. The native package
ships the same rule in `/usr/lib/udev/rules.d`, which udev reads just the same.
Confirm with `ls /usr/lib/udev/rules.d/60-pioneer-ddj.rules`; the warning is
upstream's narrow search, not a broken install.

**The menu entry launches nothing.**
Run `./install.sh --repair`. It rewrites the wrapper and the entry, and backs up
anything it replaces.

**The icon is generic, or the desktop shortcut is missing.**
Both are rewritten by `./install.sh --repair`. The icon lives in your user
`hicolor` theme, so a panel that caches icons may need a logout. On GNOME, a
desktop shortcut also needs the one-time right-click → **Allow Launching**; the
installer sets the trust flag when it can, but GNOME stores that per file and
may still ask.

**The desktop shortcut was recreated after I deleted it.**
`--repair` restores every managed file, shortcut included. Delete it again
afterwards, or leave it—`--uninstall` removes it along with the rest.

**Docker: "permission denied" on `/dev/snd` or the daemon.**
The installer checks both before it commits to the Docker path. Add yourself to
the `docker` group and log in again, and confirm `/dev/snd` exists.

**Streaming logins (SoundCloud, Beatport) say "reinstall rekordbox".**
Those need Microsoft Edge WebView2 inside the prefix. In the Docker checkout:

```sh
cd ~/.local/share/rekordbox-linux-installer/upstream/rekordbox-linux
make webview2
```

Spotify logins are a known upstream limitation; see lewinfox's README.

**A repair from the installed copy did not pick up an installer fix.**
The copy under `~/.local/share/rekordbox-linux-installer` is a snapshot. It
re-runs the checkout recorded at install time, but a snapshot made before that
was recorded does not know where the checkout is. Run the checkout once
(`cd rekordbox-linux-installer && ./install.sh --repair`); after that the
snapshot follows it. If the checkout is gone, the snapshot is frozen—re-clone
the repository for updates.

**A build failed halfway.**
Re-run the same command. Checkouts are cleaned before reuse, so a half-staged
`debian/` or `build/` directory from an interrupted run is removed. Full logs
are at `~/.cache/rekordbox-linux-installer/install.log`.

**Is the build hung?**
Almost certainly not. The Debian, Fedora, and `--from-source` paths compile a
pinned Wine, and a compiler goes quiet for a minute or two at a time while it
works. The installer says so before starting, prints the elapsed time once a
minute, and writes everything to the log:

```sh
tail -f ~/.cache/rekordbox-linux-installer/install.log
```

Rules of thumb on a normal laptop:

| Step | Typical time |
|---|---|
| Arch prebuilt package | 1–3 minutes |
| Wine compile (Debian, Fedora, `--from-source`) | 20–60 minutes |
| Docker image build | 15–30 minutes |
| rekordbox download (660 MB) | 1–10 minutes, depending on the connection |
| rekordbox's own installer | 2–10 minutes, then one language dialog |

A step that prints nothing for more than five minutes is worth a look at the log.
Ctrl-C stops it; rerunning cleans the checkout and starts that step again.
`RBR_HEARTBEAT_SECONDS=10 ./install.sh` makes the progress line tick more often.

**The installer cannot download rekordbox 7.2.18.**
The vendor removes old builds from its archive, so this is expected, not broken.
Use a file you already have, or get one as described in
[Installing rekordbox itself](#installing-rekordbox-itself):

```sh
sha256sum ~/Downloads/Install_rekordbox_x64_7_2_18.zip
# expect b89e36879dcb1dfb34fd245f55a20f993f72d6aed31a21f841a29e125e69a1a3
./install.sh --rekordbox-exe ~/Downloads/Install_rekordbox_x64_7_2_18.zip
```

The interactive installer offers a file picker for exactly this case.

**"Unexpected application error" right after startup.**
You are running a build this Wine stack cannot run, usually because rekordbox
updated itself. Check with `./install.sh --verify`; it names the installed
version and the newest measured one. Then follow
[Installing rekordbox itself](#installing-rekordbox-itself).

---

## Uninstall

```sh
./install.sh --uninstall
```

This removes the wrapper, both desktop entries, the support files under
`~/.local/share/rekordbox-linux-installer`, and any udev rule this installer
created. It does **not** remove:

- the `rekordbox-wine` package (the installer prints the command for your
  package manager),
- the Docker image (it prints `docker image rm rekordbox-wine`),
- your rekordbox library, which lives in
  `~/.local/share/rekordbox-wine/prefix`.

That last one is your music database. Delete it yourself only if you mean it.

---

## Development

```sh
bash tests/all.sh            # every suite below, in order
bash tests/shellcheck.sh     # ShellCheck at style level; skips if not installed
bash tests/detect.sh         # host tiering against synthetic os-release files
bash tests/integration.sh    # support tree, wrapper, menu entries, uninstall
bash tests/dry-run.sh        # every backend, fake HOME, poisoned wine/sudo
```

Every suite uses a temporary `HOME`, so it is safe on a working machine.
`tests/dry-run.sh` puts fake `wine` and `sudo` shims on `PATH` that exit 99 and
record the call, then asserts neither was invoked and that `--dry-run` created
no files under `HOME`. `tests/integration.sh` writes the real files and then
removes them, but under its own temporary `HOME`.

---

## Licence and provenance

This installer is a small orchestration layer; the work that makes rekordbox
run on Linux belongs to MrNorm and lewinfox. Nothing third-party is vendored
here. The packager pulls wine-staging (LGPL), MrNorm's patches (LGPL-2.1/MIT),
and Microsoft's core fonts (their EULA). rekordbox itself is Pioneer DJ's
software and is downloaded at your request from rekordbox.com.
