# rekordbox-linux-installer

Install Pioneer DJ's rekordbox on Linux through an isolated, patched Wine—without
touching your distribution's Wine.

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

## How it works

It detects `pacman`, `apt-get`, `dnf`, or Docker and dispatches to the right
backend: MrNorm's native package on Arch/Debian/Fedora, or lewinfox's container
as a fallback. Then it installs a launcher wrapper, a menu entry and desktop
shortcut with the rekordbox logo, and controller access.

**Read [docs/README.md](docs/README.md) for the support matrix, caveats,
troubleshooting, and uninstall instructions.**

Three things to know up front:

- Controllers are confirmed on a **DDJ-400** (upstream) and an **FLX4**
  (`2b73:0045`, full performance pass, rekordbox 7.2.18). Other hardware is
  untested.
- USB export has been read by a real deck: an **XDJ-AZ on firmware 1.30** loaded
  and played a stick exported from rekordbox 7.2.18 on Linux, with no track
  failures. One deck, one firmware; other hardware is untested. rekordbox
  accepts **FAT32 only**.
- rekordbox **7.2.19 crashes** on this Wine stack (unmeasured release). The
  installer picks the newest measured build, **7.2.18**, and refuses unmeasured
  versions unless you pass `--allow-unmeasured`.

System Wine is never used or modified. The desktop entry always points at the
installer's wrapper, which execs either the package's own launcher or lewinfox's
`run.sh`.
