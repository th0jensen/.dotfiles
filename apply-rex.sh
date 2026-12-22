#!/usr/bin/env bash
set -euo pipefail

fail() { echo "Rex: $*" >&2; exit 1; }
source_file="$(cd "$(dirname "$0")" && pwd -P)/rex/.config/rex/init.lua"
target=${REX_TARGET:-auto}
case "$target" in auto|linux|windows) ;; *) fail "Use REX_TARGET=auto, linux or windows." ;; esac
case "${1:-}" in ""|--check) ;; *) fail "Usage: ./apply-rex.sh [--check]" ;; esac

# Probe the local servers only. Starting either server would make the result ambiguous.
if [[ -n ${WSL_DISTRO_NAME:-} || -n ${WSL_INTEROP:-} ]] || grep -qi microsoft /proc/sys/kernel/osrelease 2>/dev/null; then
  linux=absent
  windows=absent
  if command -v rex >/dev/null; then
    linux=installed
    if status=$(unset REX_SERVER; rex --autostart=false --timeout 3s server status --json 2>/dev/null); then
      # Some WSL users link "rex" to the Windows CLI.
      if [[ $status == *npipe://* ]]; then linux=absent; else linux=running; fi
    fi
  fi

  if [[ $target != linux ]]; then
    ps=powershell.exe
    command -v "$ps" >/dev/null || ps=/mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe
    if command -v "$ps" >/dev/null; then
      probe=$("$ps" -NoProfile -NonInteractive -Command '
        $ErrorActionPreference = "Stop"
        [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
        $env:REX_SERVER = $null
        $cli = Get-Command rex.com,rex.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Source
        if (!$cli) {
          $cli = @("$env:LOCALAPPDATA\Superlogical\Rex\bin\rex.exe", "$env:LOCALAPPDATA\Superlogical\Rex\rex.com", "$env:ProgramFiles\Rex Server\rex.exe") |
            Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
        }
        $state = "absent"
        if ($cli) {
          $state = "installed"
          & $cli --autostart=false --timeout 3s server status --json *> $null
          if ($LASTEXITCODE -eq 0) { $state = "running" }
        }
        $file = $env:REX_CONFIG
        if (!$file) { $file = Join-Path $env:APPDATA "rex\init.lua" }
        Write-Output "$state|$file"
      ' | tr -d '\r') || fail "Windows probe failed. Check WSL interop or set REX_TARGET=linux."
      windows=${probe%%|*}
      winfile=${probe#*|}
      case "$windows" in absent|installed|running) ;; *) fail "Unexpected Windows probe output." ;; esac
    fi
  fi

  if [[ $target == auto ]]; then
    case "$linux:$windows" in
      running:running|installed:installed) fail "Both Rex installations are available. Set REX_TARGET=windows or REX_TARGET=linux." ;;
      running:*|installed:absent) target=linux ;;
      *:running|absent:installed) target=windows ;;
      *) fail "No Rex CLI found. Check WSL interop and the Rex installation." ;;
    esac
  fi
  if [[ $target == windows ]]; then
    [[ $windows != absent ]] || fail "Windows Rex CLI not found. Check WSL interop and the Windows PATH."
    destination=$(wslpath -u "$winfile") || fail "Could not translate the Windows config path."
  fi
elif [[ $target == windows ]]; then
  fail "The Windows target requires WSL."
fi

if [[ $target != windows ]]; then
  command -v rex >/dev/null || fail "Native Rex CLI not found."
  destination=${REX_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/rex/init.lua}
fi
[[ $destination == /* && ! -d $destination ]] || fail "Expected an absolute config file path, got $destination"
echo "Rex config: $destination"
[[ ${1:-} != --check ]] || exit 0
[[ ! $source_file -ef $destination ]] || exit 0


mkdir -p "$(dirname "$destination")"
stage=$(mktemp -d "$(dirname "$destination")/.rex-apply.XXXXXXXX")
trap 'rm -f "$stage/init.lua"; rmdir "$stage"' EXIT
if [[ $target == windows ]]; then
  # The Windows server does not inherit the invoking shell's WSL_DISTRO_NAME.
  if [[ -n ${WSL_DISTRO_NAME:-} ]]; then
    [[ $WSL_DISTRO_NAME =~ ^[a-zA-Z0-9._\ -]+$ ]] || fail "Unsupported WSL distribution name."
    sed "s/^  local distro = nil -- WSL distribution.*/  local distro = \"$WSL_DISTRO_NAME\"/" "$source_file" > "$stage/init.lua"
  else
    cp "$source_file" "$stage/init.lua"
  fi
  if [[ ! -L $destination ]] && cmp -s "$stage/init.lua" "$destination"; then exit 0; fi
else
  ln -s "$source_file" "$stage/init.lua"
fi
if [[ -e $destination || -L $destination ]]; then
  backup=$(mktemp "$destination.bak.XXXXXXXX")
  cp -pP "$destination" "$backup"
  echo "Previous Rex config saved to $backup"
fi
mv -f "$stage/init.lua" "$destination"
