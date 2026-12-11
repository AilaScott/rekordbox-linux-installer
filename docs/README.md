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

## Before you start: the caveats that matter

- **Controllers are confirmed on a DDJ-400 and an FLX4.** Upstream's
  measurements use a DDJ-400. The FLX4 (`2b73:0045`) has since passed a full
  performance pass on Zorin OS 18.2 with rekordbox 7.2.18—detection, PC MASTER
  OUT, jog wheels, LEDs, pads, FX, and hot cues—with no per-device rule. Other
  hardware is untested. The installer still does not hardcode a DDJ-400 product
  ID, and treats controller setup as optional.
- **USB export has been read by a real deck once.** A FAT32 stick freshly
  exported from rekordbox 7.2.18 on Linux—never written by Windows—loaded its
  full library and played every track without failure on an **XDJ-AZ running
  firmware 1.30** (user-confirmed). That is one deck on one firmware; other
  players and firmware versions are untested, and upstream has not measured
  export. Exported sticks are still validated *structurally* with upstream's
  `pdbcheck.py`. That catches a corrupt database; it cannot promise playback on
  your deck, but Windows is not required to make the stick readable.
- **rekordbox 7.2.19 crashes on this Wine stack.** It is not a version upstream
  has measured, and it dies with *"Unexpected application error"* during
  startup. The installer therefore defaults to the newest **measured** build,
  7.2.18, and refuses unmeasured releases unless you pass
  `--allow-unmeasured`. The crash is a JUCE `TypefaceCache` singleton returning
  null; it is not a broken package or a missing font.

All three caveats are printed again at the end of every install and verification.

---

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

The icon is the rekordbox mark from the app itself, composited onto the
vendor's own background colour (`#1B1A1F`) so it stays legible on light and
dark panels. It is installed at eight sizes; the menu and the shortcut both
reference it by name (`Icon=rekordbox`). If a session has no Desktop directory,
the shortcut is skipped rather than inventing `~/Desktop`. On GNOME, the first
launch asks you to right-click → **Allow Launching**; the installer sets the
trust flag where it can, but GNOME keeps its own record.

## Requirements

| Backend | Detected by | Needs | First install takes |
|---|---|---|---|
| Arch | `pacman` | `curl` (the release installer handles the rest) | 2–5 min |
| Debian/Ubuntu | `apt-get` | `git`, `curl`, build tools (installed for you) | 20–60 min |
| Fedora | `dnf` | `git`, `curl`, `rpm-build` (installed for you) | 20–60 min |
| Docker | `docker` | `docker`, `make`, `git`, a reachable daemon, `/dev/snd` | 15–30 min |

The Debian and Fedora timings are real: those paths compile the pinned Wine
from source. On Arch the default path downloads upstream's prebuilt,
SHA256-verified package, so it is fast. `--from-source` is available there if
you want to build it yourself.

`curl` and `unzip` are needed only when the installer fetches rekordbox itself,
which is how it downloads a measured build and unpacks the vendor zip.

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

## How the host is chosen

Detection order is `pacman` → `apt-get` → `dnf` → Docker, because the package
manager is a more reliable signal than the distribution name. Manjaro, Pop!\_OS,
Nobara and friends inherit the right parent automatically.

The installer also classifies how far outside upstream's tested matrix your host
is, and changes how hard it argues with you:

| Tier | Meaning | Behaviour |
|---|---|---|
| Verified | In upstream's CI (Arch, Debian 13, Fedora 43) | Proceeds |
| Expected | Same generation, untested (Ubuntu 24.04+, Fedora 44+, Arch derivatives) | Warns, asks once |
| Plausible | Older or unknown base (Ubuntu 22.04, Debian 12, derivatives) | Offers Docker, or `--force` |
| Too old | Below what the Wine runtime supports | Requires Docker or `--force` |

Immutable Fedora hosts (`rpm-ostree`, e.g. Silverblue, Bazzite, Nobara) are
treated as plausible: a layered package may not survive an image update, so
Docker is the better answer there.

`--backend arch|debian|fedora|docker` overrides detection entirely.

---

## Controllers

Upstream's package ships a vendor-wide rule for Pioneer/AlphaTheta
(`idVendor 2b73`). Every Pioneer controller is covered by it, including the
FLX4, with no configuration. The installer detects that rule and leaves it
alone. When it is present, the installer does not ask for a VID:PID: a
device-specific rule would only duplicate coverage.

The FLX4 has been through a full performance pass on Zorin OS 18.2 with
rekordbox 7.2.18 (detection, PC MASTER OUT, jog wheels, LEDs, pads, FX, hot
cues). Upstream's own measurements still use a DDJ-400, and other hardware is
untested.

Pass a VID:PID when your controller is not covered—a different vendor, a
distro without the package's rule, or the Docker path where nothing is installed
system-wide:

```sh
./install.sh --controller-vid-pid 2b73:0045
```

That writes `/etc/udev/rules.d/60-rekordbox-controller-2b73-0045.rules`. The
`60-` prefix is load-bearing: systemd applies `TAG+="uaccess"` in
`73-seat-late.rules`, so a rule numbered above 73 parses cleanly and grants
nothing. Upstream shipped a `99-` rule for a while and it silently did nothing.

After the rule is written, unplug and replug the controller. Under Docker, plug
it in **before** launching: the container only sees devices present at start
(sticks plugged in later are fine—`devmirror` mirrors those).

## USB export

rekordbox accepts **FAT32 only**. Wine cannot report an exFAT volume as a valid
removable drive, so rekordbox rejects it as badly formatted. The installer
warns if it sees a non-FAT32 removable drive mounted, but it will not format
anything—back up and reformat yourself, deliberately.

Wine also has to read the partition's FAT boot sector to learn the volume
serial. On a default desktop the block device is `root:disk` while `udisks`
only grants you the mounted filesystem, so the installer adds a scoped udev
rule (`60-rekordbox-usb-access.rules`: USB-bus `vfat` partitions get
`uaccess`). Without it rekordbox shows a good stick as an inaccessible device;
see [Troubleshooting](#troubleshooting). Opt out with `--no-usb-access`.

After exporting, verification runs `pdbcheck.py` against any mounted
`PIONEER/rekordbox/export.pdb` and reports whether the database is structurally
sound.

The export is written entirely by rekordbox under Wine; Windows never touches
the stick. The one hardware pass so far is a `NO NAME` FAT32 stick exported from
rekordbox 7.2.18 on Linux, which an **XDJ-AZ on firmware 1.30** loaded and
played with no track failures. `pdbcheck.py` still cannot prove that for your
player, so treat the structural verdict as a smoke test, not a guarantee.

---

## Installing rekordbox itself

The package contains rekordbox's Wine runtime, not rekordbox. You need an
installer file for a Windows build, and this project does not redistribute it.

The installer targets the newest build upstream has measured, currently
**7.2.18**. It uses a local copy when one is present, then tries the vendor's
archive. If neither works, it opens a file picker so you can point at a file you
already have, and prints the exact filename and SHA256 it expects:

```sh
rekordbox --install          # same as running the installer with --install-rekordbox
```

`--install-rekordbox` makes the installer do it without asking, which is useful
for unattended runs. Under `--non-interactive` the download and the picker are
skipped unless you pass one of the flags below.

### The vendor archive is not permanent

The ver. 7 FAQ keeps a **rolling** archive:

<https://rekordbox.com/en/support/faq/v7/#faq-q700017>

At most it carries the previous release. Older builds are deleted outright and
their CDN links return HTTP 403; the installer detects that, discards its cached
copy of the page, and says so. At the time of writing the archive lists
**7.2.20 only** — 7.2.17 and 7.2.18 are gone. Treat the measured build as
something to keep, not something the vendor will always serve.

### Supplying the file yourself

If you still have the zip, check it and pass it directly:

```sh
sha256sum ~/Downloads/Install_rekordbox_x64_7_2_18.zip
# 7.2.18  b89e36879dcb1dfb34fd245f55a20f993f72d6aed31a21f841a29e125e69a1a3
# 7.2.17  518fb7d11d0484715420f410d29eb7b406d7c18cfee7bf68fb613321c8b8b181

./install.sh --install-rekordbox --rekordbox-exe ~/Downloads/Install_rekordbox_x64_7_2_18.zip
```

A zip is identified by its SHA256, so the filename does not have to match. A zip
whose hash does not match its pin is refused by the picker, and a `.exe` cannot
be pin-checked at all — pass one only if you trust where it came from. For a
build with no pin (an older mirror copy, say), the picker reads the version from
the filename, so rename the file to `Install_rekordbox_x64_<version>.zip`.

If you no longer have the file, **Uptodown** keeps an archive of older Windows
builds: <https://rekordbox.en.uptodown.com/windows/versions>. It is an
**unofficial mirror**, not affiliated with AlphaTheta or this project, and it
may disappear without notice. Its 7.2.18 zip has the same SHA256 as the pin
above. Download the **zip**, not any bundled downloader, verify the hash, then
install it. It lists 7.2.18, 7.2.16 and older — **not 7.2.17**. AlphaTheta's
licence still governs the software; this project only tells you where a copy is
and how to check it.

### Which version gets installed

| Invocation | Result |
|---|---|
| no version flag | newest measured build (7.2.18): local copy, vendor archive, then picker |
| `--rekordbox-version X` | that build: local copy first, then the vendor archive |
| `--rekordbox-exe PATH` | that exact file, no download |
| unmeasured version | refused unless `--allow-unmeasured` |
| `--allow-unmeasured` with no version | measured build if available; otherwise the newest build the vendor lists |

That last row is the deliberate escape hatch: 7.2.19 crashed at startup on this
Wine stack, so it is not the default. It does not mean 7.2.20 is safe — upstream
has not measured it either, and nobody here has tested it.

```sh
./install.sh --install-rekordbox                          # newest measured (7.2.18)
./install.sh --install-rekordbox --rekordbox-version 7.2.18   # this exact build
./install.sh --install-rekordbox --rekordbox-exe ~/Downloads/Install_rekordbox_x64_7_2_18.zip
./install.sh --install-rekordbox --allow-unmeasured       # newest listed, at your risk
```

Naming `--rekordbox-version 7.2.17` still works, but only with a local copy: the
vendor no longer serves it and Uptodown does not list it.

Switching to a different build is not an in-place downgrade: rekordbox installs
itself into `Program Files/rekordbox/<version>`, and the launcher picks the
highest directory. Move the current one aside first, then install the older one:

```sh
mv "…/prefix/drive_c/Program Files/rekordbox/rekordbox 7.2.19" \
   "…/prefix/drive_c/Program Files/rekordbox/rekordbox 7.2.19-old"
./install.sh --install-rekordbox --rekordbox-exe ~/Downloads/Install_rekordbox_x64_7_2_18.zip
```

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
./install.sh --install-rekordbox  # newest measured rekordbox build
./install.sh --rekordbox-version 7.2.18
./install.sh --uninstall          # remove what this installer created
```

Re-running `./install.sh` on an installed system offers verify / repair /
reinstall / cancel instead of silently reinstalling. A bare `rekordbox --install`
is routed through this installer, so the measured-version check applies there
too; `rekordbox --install /path/to/Installer.exe` still passes straight through
to the launcher.

The installer copies itself to `~/.local/share/rekordbox-linux-installer`, so
the wrapper and menu entry keep working after you delete the checkout. That copy
is a snapshot, though: running its `install.sh` re-execs the checkout recorded at
install time, so repairs use current code. If the checkout is gone, the snapshot
runs standalone and says so.

---

## Troubleshooting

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

**The installer cannot find or download rekordbox 7.2.18.**
The vendor rotates its archive and has removed that build; the link now returns
403. This is not a broken installer and not a filesystem problem. Use a file you
already have:

```sh
sha256sum ~/Downloads/Install_rekordbox_x64_7_2_18.zip
# expect b89e36879dcb1dfb34fd245f55a20f993f72d6aed31a21f841a29e125e69a1a3
./install.sh --install-rekordbox --rekordbox-exe ~/Downloads/Install_rekordbox_x64_7_2_18.zip
```

If the file is gone too, see [Supplying the file yourself](#supplying-the-file-yourself).
The interactive installer offers a file picker for exactly this case. Do not
"fix" it by installing 7.2.19, which crashes on this Wine stack.

**"Unexpected application error" right after startup.**
You are running an unmeasured rekordbox build. Check with `./install.sh --verify`;
it names the installed version and the newest measured one. Install a measured
build as described in [Installing rekordbox itself](#installing-rekordbox-itself).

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
