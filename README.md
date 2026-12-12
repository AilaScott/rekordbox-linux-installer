# rekordbox-linux-installer

Install Pioneer DJ's rekordbox on Linux through an isolated, patched Wine—without
touching your distribution's Wine.

![Screenshot of rekordbox on Zorin OS](./screenshot.png)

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

If `~/.local/bin` is not on your `PATH`, either add it:

```sh
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc
```

or call the wrapper by its full path: `~/.local/bin/rekordbox`.

### Installing rekordbox itself

The package is the Wine runtime, not rekordbox. The installer installs one
specific build, **7.2.18** — the only one upstream has measured. If the vendor no
longer serves it, point at a copy you already have:

```sh
./install.sh --rekordbox-exe ~/Downloads/Install_rekordbox_x64_7_2_18.zip
```

No file? Uptodown keeps older Windows builds:

<https://rekordbox.en.uptodown.com/windows/versions>

That is an **unofficial mirror**, not affiliated with AlphaTheta or this
project. Take the zip, not any bundled downloader. The installer checks it
against the expected SHA256 and refuses anything else; the hash and the manual
check are in [Installing rekordbox itself](docs/README.md#installing-rekordbox-itself).

---

## How it works

It detects `pacman`, `apt-get`, `dnf`, or Docker and dispatches to the right
backend: MrNorm's native package on Arch/Debian/Fedora, or lewinfox's container
as a fallback. Then it installs a launcher wrapper, a menu entry and desktop
shortcut with the rekordbox logo, and controller access.

**Read [docs/README.md](docs/README.md) for requirements, troubleshooting, and
uninstall instructions.**

Three things to know up front:

- Controllers are confirmed on a **DDJ-400** (upstream) and an **FLX4**
  (`2b73:0045`, full performance pass, rekordbox 7.2.18). Other hardware is
  untested.
- USB export has one user-confirmed hardware pass: an **XDJ-AZ on firmware
  1.30** loaded and played every track from a Linux-exported FAT32 stick. Other
  decks and firmware are untested. rekordbox accepts **FAT32 only**.
- rekordbox **7.2.19 crashes** on this Wine stack. The installer installs the
  measured build, **7.2.18**, and refuses newer ones unless you pass
  `--allow-unmeasured`. **Decline rekordbox's update prompt** for the same
  reason; it installs a build this Wine stack cannot run.

## Confirmed on hardware

| Device | Result |
|---|---|
| DDJ-400 | **Upstream-measured**: detection, PC MASTER OUT, jog wheels, LEDs, pads, FX, hot cues |
| FLX4 (`2b73:0045`) | **User-confirmed** full performance pass on Zorin OS 18.2 with rekordbox 7.2.18, no per-device rule |
| XDJ-AZ, firmware 1.30 | **User-confirmed** export: a Linux-written FAT32 stick played every track, with no failures |

Rows marked user-confirmed are not upstream measurements. Everything not listed
here is untested; send a report if you test another device.

System Wine is never used or modified. The desktop entry always points at the
installer's wrapper, which execs either the package's own launcher or lewinfox's
`run.sh`.
