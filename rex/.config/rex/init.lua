-- Rex configuration: Lua 5.1. Runs top to bottom on each load.

local windows = os.getenv("OS") == "Windows_NT"
-- Older servers lack file handlers, even when the installed CLI is newer.
if rex.set and rex.fs then
  rex.set("open.handlers.*", "com.superlogical.viewer.file")
end

-- Only send editing keys to the zsh process that advertised an active ZLE.
local function write_prompt(ctx, data)
  if not ctx.block_id then return false end
  local ok, result = pcall(function()
    local host = ctx.server and rex.server(ctx.server) or rex
    local target = { session_id = ctx.session_id, block_id = ctx.block_id }
    if ctx.server then host.call("session.attach", { session_id = ctx.session_id }) end
    local api = "com.superlogical.terminal"
    local status = host.block.call(api, "program_status", target)
    for _, record in ipairs(status.records) do
      if record.id == "zsh-zle" and record.state == "idle" then
        local fg = host.block.call(api, "process", target).foreground
        if not (fg and fg.name == "zsh" and record.owner and fg.pid == record.owner.pid) then return end
        target.data = data
        return host.block.call(api, "write", target)
      end
    end
  end)
  return ok and result ~= nil
end

rex.action{
  name = "select_prompt_input",
  title = "Select All (zsh prompt aware)",
  run = function(ctx)
    if write_prompt(ctx, "\27[97;9u") then return end
    return rex.invoke("ramp_select_all")
  end,
}
rex.bind(windows and "ctrl+a" or "cmd+a", "select_prompt_input")
rex.bind("cmd+z", function(ctx) return write_prompt(ctx, "\31") end) -- Ctrl+_, ZLE undo
rex.bind("cmd+backspace", function(ctx) return write_prompt(ctx, "\27[127;9u") end)

-- Bootstrap in the background so the first load stays within Rex's timeout.
local home = assert(os.getenv(windows and "USERPROFILE" or "HOME"))
local data = os.getenv("XDG_DATA_HOME")
if not data or data == "" then
  data = windows and assert(os.getenv("LOCALAPPDATA")) or (home .. "/.local/share")
end
local clutch = os.getenv("REX_CLUTCH_PATH")
if not clutch or clutch == "" then clutch = data .. "/rex/clutch/clutch.rex" end
if windows then clutch = clutch:gsub("\\", "/") end

local function powershell(script)
  local exe = assert(os.getenv("SystemRoot")) .. "/System32/WindowsPowerShell/v1.0/powershell.exe"
  return { exe, "-NoProfile", "-NonInteractive", "-Command", "$ErrorActionPreference = 'Stop'\n" .. script }
end

local entry = io.open(clutch .. "/lua/clutch/init.lua", "r")
if not entry then
  if windows then
    rex.exec.start(powershell([[
      $dest = $env:CLUTCH_DEST
      $stage = "$dest-" + [guid]::NewGuid()
      git.exe -c core.autocrlf=false clone --filter=blob:none -- https://github.com/kevinswiber/clutch.rex.git $stage
      if ($LASTEXITCODE) { throw 'Clutch clone failed' }
      [IO.Directory]::Move($stage, $dest)
      $cli = Get-Command rex.com,rex.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Source
      if (!$cli) {
        $cli = @("$env:REX_BIN_DIR/rex.exe", "$env:LOCALAPPDATA/Superlogical/Rex/bin/rex.exe", "$env:LOCALAPPDATA/Superlogical/Rex/rex.com", "$env:ProgramFiles/Rex Server/rex.exe") |
          Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
      }
      & $cli --autostart=false config reload
    ]]), { detach = true, stdout = false, stderr = false,
      env = { CLUTCH_DEST = clutch, GIT_TERMINAL_PROMPT = "0" } })
    return
  end
  rex.exec.start({ "/bin/sh", "-c",
    'exec >/dev/null 2>&1; git clone --filter=blob:none "$1" "$2" && exec /bin/sh "$2/bin/reload"',
    "sh", "https://github.com/kevinswiber/clutch.rex.git", clutch,
  }, { detach = true, env = { GIT_TERMINAL_PROMPT = "0" } })
  return
end
entry:close()

package.path = clutch .. "/lua/?.lua;" .. clutch .. "/lua/?/init.lua;" .. package.path
local manager = require("clutch")
-- Rex 1.1 warns on every missing optional plugin directory. Use Clutch's
-- POSIX fallback for these probes while that implementation is available.
local fs = package.loaded["clutch.core.fs"]
if fs then fs._rex_fs = false end

local bin = home .. "/.local/bin/"
local crabdash_build = "sh rex/install.sh"
local leaf_build = [[LEAF_INSTALL_DIR="$HOME/.local/bin" LEAF_VERSION=$(awk -F'"' '/^version/ {print $2; exit}' Cargo.toml) sh site/public/install.sh]]
if windows then
  bin = home:gsub("\\", "/") .. "/.local/bin/"
  local version = [[
    $match = Select-String -Path Cargo.toml -Pattern '^version\s*=\s*"([^"]+)"' | Select-Object -First 1
    $version = $match.Matches[0].Groups[1].Value
    if (!$version) { throw 'Missing release version' }
  ]]
  -- The upstream Windows installer also rewrites init.lua. Install just the TUI.
  crabdash_build = powershell(version .. [[
    $arch = $env:PROCESSOR_ARCHITEW6432
    if (!$arch) { $arch = $env:PROCESSOR_ARCHITECTURE }
    $target = @{ AMD64 = 'x86_64'; ARM64 = 'aarch64' }[$arch]
    if (!$target) { throw "Unsupported architecture: $arch" }
    $url = "https://github.com/th0jensen/crabdash/releases/download/v$version/crabdash-tui-$target-pc-windows-msvc.zip"
    $tmp = Join-Path $env:TEMP ([guid]::NewGuid())
    try {
      New-Item -ItemType Directory -Path $tmp | Out-Null
      Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile "$tmp/tui.zip"
      Expand-Archive -LiteralPath "$tmp/tui.zip" -DestinationPath $tmp -Force
      $bin = Join-Path $env:USERPROFILE '.local/bin'
      New-Item -ItemType Directory -Path $bin -Force | Out-Null
      Copy-Item -LiteralPath "$tmp/crabdash-tui.exe" -Destination $bin -Force
    } finally {
      Remove-Item -LiteralPath $tmp -Recurse -Force
    }
  ]])
  leaf_build = powershell(version .. [[
    $env:LEAF_VERSION = $version
    $env:LEAF_INSTALL_DIR = Join-Path $env:USERPROFILE '.local/bin'
    & ./site/public/install.ps1
  ]])
end

-- Generate the actions without running 'tr3x install', which edits init.lua.
local tr3x_dir = data:gsub("\\", "/") .. "/rex/tr3x"
local tr3x_script = [====[
set -eu
out=$1
bin=$out
if [ "$2" = windows ]; then
  out=$(wslpath -u "$out")
  bin="$HOME/.local/share/rex/tr3x-wsl"
fi
mkdir -p "$bin" "$out"
tmp=$(mktemp -d "$bin/.install.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT

# A patched WSL launcher can already own sync via systemd and hide background
# calls with tr3x-control.exe. Keep that integration and its existing state.
if [ "$2" = windows ] && [ -x "$HOME/.local/bin/tr3x" ] &&
   "$HOME/.local/bin/tr3x" lua > "$tmp/existing.lua" &&
   grep -Fq "TR3X_WSL_DISTRO=$WSL_DISTRO_NAME\"" "$tmp/existing.lua"; then
  cp "$tmp/existing.lua" "$out/actions.lua"
  exit 0
fi

case "$(uname -s):$(uname -m)" in
  Darwin:*) platform=macos-universal ;;
  Linux:x86_64) platform=linux-x86_64 ;;
  Linux:aarch64|Linux:arm64) platform=linux-aarch64 ;;
  *) echo "Unsupported tr3x platform" >&2; exit 1 ;;
esac
version=$(awk -F'"' '/^version =/ {print $2; exit}' tr3x/Cargo.toml)
url="https://github.com/macnason/tr3x/releases/download/v$version/tr3x-$platform.tar.gz"
curl -fsSL "$url" -o "$tmp/release.tar.gz"
curl -fsSL "$url.sha256" -o "$tmp/sum"
if command -v sha256sum >/dev/null; then
  sha256sum "$tmp/release.tar.gz" > "$tmp/actual"
else
  shasum -a 256 "$tmp/release.tar.gz" > "$tmp/actual"
fi
[ "$(awk 'NR==1 {print $1}' "$tmp/sum")" = "$(awk 'NR==1 {print $1}' "$tmp/actual")" ] ||
  { echo "tr3x checksum mismatch" >&2; exit 1; }
tar -xzf "$tmp/release.tar.gz" -C "$tmp"
exe=$(find "$tmp" -type f -name tr3x | head -1)
if ! "$exe" --version >/dev/null; then
  # Some Linux releases predate the glibc used for the published binaries.
  PATH="$HOME/.cargo/bin:$PATH"
  command -v cargo >/dev/null || { echo "Install Rust to build tr3x on this host" >&2; exit 1; }
  cargo build --locked --release -p tr3x --target-dir "$tmp/target"
  exe="$tmp/target/release/tr3x"
fi
[ "$("$exe" --version)" = "tr3x $version" ]
mv -f "$exe" "$bin/tr3x"

if [ "$2" = windows ]; then
  # Adapt the serialized layouts sent by sync as well as palette commands.
  cli=$(wslpath -u "$3")
  [ -x "$cli" ] || cli=$(command -v rex.exe)
  ln -sfn "$cli" "$bin/windows-rex"
  export TR3X_REX="$bin/rex"
  command -v jq >/dev/null || { echo "tr3x on WSL needs jq" >&2; exit 1; }
  jq -n -r --arg distro "$WSL_DISTRO_NAME" --arg exe "$bin/tr3x" \
    '"local distro = \($distro|tojson)\nlocal exe = \($exe|tojson)"' > "$bin/panes.lua"
  cat >> "$bin/panes.lua" <<'LUA'
local function wsl(argv, cwd)
  local cmd = {"wsl.exe", "-d", distro, "--cd", cwd or "~", "--exec"}
  for _, arg in ipairs(argv) do cmd[#cmd+1] = arg end
  return cmd
end
local function adapt(data)
  if type(data) ~= "table" then return data end
  if data[1] == exe then return wsl(data) end
  for key, value in pairs(data) do
    if type(value) == "table" then
      if key == "chat" or key == "compose" or key == "argv" then
        data[key] = wsl(value, data.cwd)
      else
        data[key] = adapt(value)
      end
    end
  end
  if data.chat or data.compose or data.argv then data.cwd = nil end
  return data
end
local original = rex
local rex = setmetatable({json = {
  decode = function(s) return adapt(original.json.decode(s)) end,
  encode = original.json.encode,
}}, {__index = original})
LUA
  cat > "$TR3X_REX" <<'SH'
#!/bin/sh
set -eu
dir=$(dirname "$0")
cli=$dir/windows-rex
case "$*" in
  '--autostart=false do -s '*\ -) cat "$dir/panes.lua" - | "$cli" "$@" ;;
  '--autostart=false block call '*\ process)
    # The Windows child is wsl.exe. Its path cannot identify the Linux process.
    result=$("$cli" "$@")
    printf '%s\n' "$result" | jq 'if .child.name == "wsl.exe" then del(.child.path) else . end' ;;
  *) exec "$cli" "$@" ;;
esac
SH
  chmod +x "$TR3X_REX"
  "$bin/tr3x" lua > "$tmp/actions"
  distro=$(jq -n --arg d "$WSL_DISTRO_NAME" '$d')
  awk -v distro="$distro" '
    /^local ENV =/ { print; print "local distro = " distro; next }
    { sub(/[{] TR3X/, "{ \"wsl.exe\", \"-d\", distro, \"--cd\", \"~\", \"--exec\", TR3X, \"--set-env\", \"TR3X_REX=\" .. ENV.TR3X_REX") }
    { print }
  ' "$tmp/actions" > "$out/actions.lua"
else
  "$bin/tr3x" lua > "$tmp/actions.lua"
  mv "$tmp/actions.lua" "$out/actions.lua"
fi
]====]

local tr3x_build = { "/bin/sh", "-c", tr3x_script, "sh", tr3x_dir, "unix" }
if windows then
  local distro = nil -- WSL distribution selected by apply-rex.sh
  local cli = os.getenv("LOCALAPPDATA") .. "/Superlogical/Rex/bin/rex.exe"
  tr3x_build = { "wsl.exe" }
  if distro then
    table.insert(tr3x_build, "-d")
    table.insert(tr3x_build, distro)
  end
  for _, arg in ipairs({ "--exec", "/bin/sh", "-c", tr3x_script, "sh", tr3x_dir, "windows", cli }) do
    table.insert(tr3x_build, arg)
  end
end


local suffix = windows and ".exe" or ""
manager.setup({
  {
    "th0jensen/crabdash",
    submodules = false, -- The TUI doesn't need the desktop app's Ghostty checkout.
    build = crabdash_build,
    opts = { bin = bin .. "crabdash-tui" .. suffix },
  },
  {
    "DeepanshuMishraa/leaf",
    build = leaf_build,
    opts = { bin = { bin .. "leaf" .. suffix } },
  },
  {
    "macnason/tr3x",
    version = windows and "0.3.0" or "*",
    build = tr3x_build,
    config = function() dofile(tr3x_dir .. "/actions.lua") end,
  },
  { "kevinswiber/worktrees.rex", opts = {} },
  {
    dir = home .. "/opt/zex",
    build = windows and powershell("& ./scripts/build.ps1") or "sh scripts/build.sh",
    opts = {
      bin = bin .. "zex" .. suffix,
      theme = "gruber-darker",
      keymap = "vim",
      whitespace = "leading",
      wrap = true,
      line_numbers = "absolute",
      git_gutter = true,
      default_handler = true,
      reuse_pane = true,
    },
  },
}, {
  install = { missing = true },
  git = { timeout = 900 }, -- Allow time for Cargo fallbacks.
})
