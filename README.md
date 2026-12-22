# dotfiles

Personal macOS dotfiles managed with [GNU Stow](https://www.gnu.org/software/stow/).

## Packages

This repo is organized as stow packages. Current packages:

- `btop`
- `cargo`
- `fastfetch`
- `ghostty`
- `git`
- `helix`
- `nushell`
- `powershell`
- `rex`
- `starship`
- `tmux`
- `zed`

Each top-level directory contains the files that should be symlinked into `$HOME`.

## Requirements

Install GNU Stow first.

On macOS with Homebrew:

```sh
brew install stow
```

## Usage

Run commands from this repository:

```sh
cd ~/.dotfiles
```

### Apply all packages

Use `./apply.sh` for automatic Rex target detection. It checks all packages
first and uses Stow's `--adopt` for other packages, which can move existing
files into this checkout. To install only Rex, use `./apply-rex.sh`.

Plain Stow commands always target the local filesystem, including in WSL.

In `zsh`:

```sh
stow -v */
```

In `nu`:

```nu
stow -v ...(*)
```

### Apply one package

Replace `PACKAGE` with a top-level directory such as `ghostty`, `nushell`, or `tmux`.

In `zsh`:

```sh
stow -v PACKAGE
```

## Restow or remove

Restow a package after adding, removing, or moving files:

```sh
stow -Rv PACKAGE
```

Remove a package's symlinks:

```sh
stow -Dv PACKAGE
```

Edits to existing files are available through their symlinks immediately. The
application may still need to reload its configuration.

## Rex

Run `./apply-rex.sh --check` to see the destination without writing anything.
Run `./apply-rex.sh` to install the config. Existing files are backed up beside
the destination before replacement.

- **macOS and Linux** use a symlink at `~/.config/rex/init.lua`, respecting
  `XDG_CONFIG_HOME` and `REX_CONFIG`.
- **WSL** checks the Linux and Windows Rex servers without starting either.
  The running server wins. If neither is running, the only installed CLI wins.
  When both are running or both are installed and stopped, choose explicitly.
- **Windows Rex from WSL** gets a copy at `%APPDATA%\rex\init.lua` or the
  Windows `REX_CONFIG` path. Rerun the installer after editing the dotfiles.
  This requires Windows interop, PowerShell, `wslpath` and Git for Windows.

```sh
REX_TARGET=windows ./apply-rex.sh
REX_TARGET=linux ./apply-rex.sh
```

Start Rex or run `rex config reload` on the selected host. On first load,
[Clutch](https://github.com/kevinswiber/clutch.rex) installs itself, Crabdash,
Leaf, worktrees.rex and tr3x in the background. Check `rex do clutch_status --json`
on that host. Crabdash and Leaf use the host user's `.local/bin` directory.
The Worktrees browser launches Unix shell scripts and may not work on Windows.

On macOS or glibc Linux, install Rex, Git 2.36+, curl and tar. Leaf also
needs the ALSA runtime on Linux (`libasound2` or `libasound2t64` on Debian).
Crabdash needs Cargo if there is no prebuilt release for the host.

### T3 Code in Rex

Run T3 Code with at least one project on the Mac or Linux host, or in the
WSL distribution used to run `./apply-rex.sh` for a Windows server. Clutch
downloads and verifies the matching tr3x release and loads its generated
actions. Older Linux systems may need a recent Rust toolchain to build tr3x.
Use Clutch for updates. Running `tr3x install` separately edits `init.lua`.

For Windows Rex, the installer records the WSL distribution in the Windows
copy. An existing WSL-aware `~/.local/bin/tr3x` launcher supplies its own
actions, preserving its sync service and control helper. Clutch manages the
integration in that case and leaves the patched executable in place. Fresh
WSL setups need `jq`, curl and tar in the distro. They use the Linux binary
with a wrapper that launches panes through `wsl.exe` and calls Windows Rex.

### Zsh selection

For zsh-aware select all (`Cmd+A`, or `Ctrl+A` on Windows), also stow the
`zsh` package where the shell runs and open a new shell.

## Ghostty

The `ghostty` package links `~/.config/ghostty/config` to this repository.
After stowing or editing the config, press `Cmd+Shift+,` in Ghostty to reload it.
Changes to `macos-titlebar-style` only apply to new windows, so open a new window
with `Cmd+N` after reloading.

To check for config errors and inspect the settings Ghostty loads:

```sh
ghostty +validate-config
ghostty +show-config
```

On macOS, Ghostty also loads configuration from
`~/Library/Application Support/com.mitchellh.ghostty/`. Settings there can override
the config in `~/.config/ghostty/`. See the
[Ghostty configuration documentation](https://ghostty.org/docs/config) for the
load order and reload behavior.
