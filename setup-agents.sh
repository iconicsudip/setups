#!/usr/bin/env bash
# Herdr + Claude Code + Antigravity CLI setup for macOS and Ubuntu.
#
# Also installs:
#   agents  opens the workspace: editor with file tree, Claude, Antigravity, shell
#   ide     the editor alone (Neovim with its own config; yours is not touched)
#
# Usage:
#   bash setup-agents.sh                    install tools and connect them
#   bash setup-agents.sh ~/code/my-project  same, plus add AGENTS.md and CLAUDE.md there
#
# Safe to re-run. Run as your normal user (not with sudo).
set -euo pipefail

PROJECT_DIR="${1:-}"
LOCAL_BIN="$HOME/.local/bin"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

log()  { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33mWARNING: %s\033[0m\n' "$*" >&2; }
die()  { printf '\033[1;31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

# Download fully before running, so a cut connection never runs half a script.
run_installer() { # url shell
  local file="$TMP_DIR/installer.sh"
  curl -fsSL "$1" -o "$file" || die "Download failed: $1"
  "$2" "$file"
}

# The skills installer needs Node 22.20 or newer.
node_ok() {
  have node && have npx &&
    node -e 'const [a,b]=process.versions.node.split(".").map(Number);process.exit(a>22||(a===22&&b>=20)?0:1)'
}

[ "$(id -u)" -ne 0 ] || die "Run as your normal user; the script asks for sudo when needed."

OS="$(uname -s)"
case "$OS" in
  Darwin) ;;
  Linux)
    grep -qiE 'ubuntu|debian' /etc/os-release || die "Only Ubuntu/Debian is supported on Linux." ;;
  *) die "Unsupported OS: $OS" ;;
esac

mkdir -p "$LOCAL_BIN"
export PATH="$LOCAL_BIN:$PATH"

# ---------- base packages ----------
log "Installing base packages"
if [ "$OS" = Darwin ]; then
  if ! have brew; then
    [ -x /opt/homebrew/bin/brew ] || [ -x /usr/local/bin/brew ] ||
      run_installer https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh /bin/bash
    if [ -x /opt/homebrew/bin/brew ]; then eval "$(/opt/homebrew/bin/brew shellenv)"
    else eval "$(/usr/local/bin/brew shellenv)"; fi
  fi
  for pkg in git jq ripgrep neovim lazygit lazydocker; do
    brew list "$pkg" >/dev/null 2>&1 || brew install "$pkg"
  done
  node_ok || brew install node || brew upgrade node
else
  sudo apt-get update
  sudo apt-get install -y curl ca-certificates git jq ripgrep unzip xz-utils fontconfig
  if ! node_ok; then
    log "Installing Node.js 24 from NodeSource"
    curl -fsSL https://deb.nodesource.com/setup_24.x -o "$TMP_DIR/nodesource.sh"
    sudo -E bash "$TMP_DIR/nodesource.sh"
    sudo apt-get install -y nodejs
  fi
fi
hash -r

# ---------- tools ----------
log "Claude Code"
have claude || run_installer https://claude.ai/install.sh bash

log "Antigravity CLI"
have agy || run_installer https://antigravity.google/cli/install.sh bash

log "Herdr (terminal version)"
have herdr || run_installer https://herdr.dev/install.sh sh

hash -r
for cmd in claude agy herdr; do
  have "$cmd" || die "'$cmd' is not on PATH after install. Open a new terminal and re-run."
done

# ---------- Neovim (apt's version is too old for the plugins) ----------
if [ "$OS" = Linux ]; then
  log "Neovim"
  case "$(uname -m)" in
    x86_64) arch=x86_64 ;;
    aarch64|arm64) arch=arm64 ;;
    *) die "Unsupported CPU: $(uname -m)" ;;
  esac
  if [ ! -x "$HOME/.local/opt/nvim-linux-$arch/bin/nvim" ]; then
    curl -fsSL "https://github.com/neovim/neovim/releases/latest/download/nvim-linux-$arch.tar.gz" \
      -o "$TMP_DIR/nvim.tar.gz"
    mkdir -p "$HOME/.local/opt"
    tar -xzf "$TMP_DIR/nvim.tar.gz" -C "$HOME/.local/opt"
  fi
  NVIM_BIN="$HOME/.local/opt/nvim-linux-$arch/bin/nvim"
else
  NVIM_BIN="$(command -v nvim)"
fi

# ---------- Git and Docker panels (brew already covers macOS) ----------
github_bin() { # repo binary os-name
  have "$2" && return 0
  local ver arch
  case "$(uname -m)" in x86_64) arch=x86_64 ;; *) arch=arm64 ;; esac
  ver="$(git ls-remote --tags --refs --sort=-v:refname "https://github.com/$1" 'v*' |
    awk -F'/v' 'NR==1 {print $2}')"
  [ -n "$ver" ] || return 1
  curl -fsSL "https://github.com/$1/releases/download/v$ver/$2_${ver}_$3_$arch.tar.gz" \
    -o "$TMP_DIR/$2.tar.gz" && tar -xzf "$TMP_DIR/$2.tar.gz" -C "$LOCAL_BIN" "$2"
}
if [ "$OS" = Linux ]; then
  log "lazygit and lazydocker"
  github_bin jesseduffield/lazygit lazygit linux || warn "lazygit install failed."
  github_bin jesseduffield/lazydocker lazydocker Linux || warn "lazydocker install failed."
fi

# ---------- icon font ----------
if [ "$OS" = Darwin ]; then
  # Skipped by default: the download is large and Ghostty has the icons built in.
  # For iTerm2 or another terminal, run: WITH_FONT=1 bash setup-agents.sh
  if [ "${WITH_FONT:-0}" = 1 ]; then
    log "JetBrains Mono Nerd Font (file icons)"
    brew list --cask font-jetbrains-mono-nerd-font >/dev/null 2>&1 ||
      brew install --cask font-jetbrains-mono-nerd-font || warn "Font install failed."
  fi
else
  log "JetBrains Mono Nerd Font (file icons)"
  font_dir="$HOME/.local/share/fonts/JetBrainsMonoNF"
  if [ ! -d "$font_dir" ]; then
    if curl -fsSL https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.tar.xz \
      -o "$TMP_DIR/font.tar.xz"; then
      mkdir -p "$font_dir"
      tar -xJf "$TMP_DIR/font.tar.xz" -C "$font_dir"
      fc-cache -f "$font_dir" || true
    else
      warn "Font download failed."
    fi
  fi
fi

# ---------- the editor: file tree left, click a file, code opens right ----------
log "Setting up the 'ide' editor"
cat > "$LOCAL_BIN/ide" <<IDE
#!/usr/bin/env bash
exec env NVIM_APPNAME=agents-ide "$NVIM_BIN" "\$@"
IDE
chmod +x "$LOCAL_BIN/ide"

NVIM_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/agents-ide"
mkdir -p "$NVIM_DIR"
cat > "$NVIM_DIR/init.lua" <<'LUA'
-- Managed by setup-agents.sh (re-running the script overwrites this file).
vim.g.mapleader = " "
vim.g.loaded_netrw, vim.g.loaded_netrwPlugin = 1, 1

local o = vim.opt
o.number, o.cursorline, o.termguicolors = true, true, true
o.mouse = "a"
o.signcolumn = "yes"
o.splitright, o.splitbelow = true, true
o.ignorecase, o.smartcase = true, true
o.expandtab, o.shiftwidth, o.tabstop = true, 2, 2
o.scrolloff, o.laststatus = 4, 3
o.showmode, o.wrap, o.swapfile = false, false, false
o.undofile, o.autoread = true, true
o.fillchars = { eob = " " }
if vim.fn.has("mac") == 1 or vim.env.WAYLAND_DISPLAY or vim.env.DISPLAY then
  o.clipboard = "unnamedplus"
end

-- Agents edit files while you watch: reload them from disk automatically.
vim.uv.new_timer():start(1000, 1000, vim.schedule_wrap(function()
  if vim.fn.mode() == "n" and vim.fn.getcmdwintype() == "" then
    vim.cmd("silent! checktime")
  end
end))

local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not vim.uv.fs_stat(lazypath) then
  vim.fn.system({ "git", "clone", "--filter=blob:none", "--branch=stable",
    "https://github.com/folke/lazy.nvim.git", lazypath })
end
o.rtp:prepend(lazypath)

-- A full-screen-style popup for Git and Docker. Quit it with q.
local function popup(cmd, title)
  if vim.fn.executable(cmd) == 0 then
    return vim.notify(cmd .. " is not installed", vim.log.levels.WARN)
  end
  local w, h = math.floor(vim.o.columns * 0.92), math.floor(vim.o.lines * 0.88)
  local buf = vim.api.nvim_create_buf(false, true)
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor", width = w, height = h, border = "rounded",
    row = math.floor((vim.o.lines - h) / 2) - 1, col = math.floor((vim.o.columns - w) / 2),
    title = " " .. title .. " ", title_pos = "center",
  })
  vim.fn.jobstart({ cmd }, { term = true, on_exit = function()
    if vim.api.nvim_win_is_valid(win) then vim.api.nvim_win_close(win, true) end
    if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
    vim.cmd("silent! checktime")
  end })
  vim.cmd.startinsert()
end

-- Clickable toolbar buttons shown in the bottom bar.
local function button(label, color, action)
  return { function() return label end, on_click = action,
    color = { fg = "#1e1e2e", bg = color, gui = "bold" },
    separator = { left = "", right = "" }, padding = { left = 1, right = 1 } }
end
local function command(c) return function() vim.cmd(c) end end
local toolbar = {
  button("󰙅 Files", "#89b4fa", command("Neotree toggle")),
  button("󰈞 Find", "#94e2d5", command("Telescope find_files")),
  button("󰊄 Search", "#a6e3a1", command("Telescope live_grep")),
  button("󰕚 Review", "#f9e2af", function()
    local lib = package.loaded["diffview.lib"]
    vim.cmd(lib and lib.get_current_view() and "DiffviewClose" or "DiffviewOpen")
  end),
  button("󰊢 Git", "#fab387", function() popup("lazygit", "󰊢 Git") end),
  button("󰡨 Docker", "#cba6f7", function() popup("lazydocker", "󰡨 Docker") end),
}

require("lazy").setup({
  { "catppuccin/nvim", name = "catppuccin", priority = 1000, config = function()
      require("catppuccin").setup({ flavour = "mocha" })
      vim.cmd.colorscheme("catppuccin-mocha")
    end },
  { "nvim-neo-tree/neo-tree.nvim", branch = "v3.x", lazy = false,
    dependencies = { "nvim-lua/plenary.nvim", "MunifTanjim/nui.nvim", "nvim-tree/nvim-web-devicons" },
    opts = {
      close_if_last_window = true,
      window = {
        width = 30,
        mappings = { ["<LeftRelease>"] = "open" }, -- single click opens
      },
      filesystem = {
        follow_current_file = { enabled = true },
        use_libuv_file_watcher = true,
        filtered_items = { hide_dotfiles = false, hide_gitignored = true, never_show = { ".git" } },
      },
    } },
  { "akinsho/bufferline.nvim", lazy = false, dependencies = "nvim-tree/nvim-web-devicons",
    opts = { options = {
      diagnostics = false,
      custom_filter = function(buf) return vim.api.nvim_buf_get_name(buf) ~= "" end,
      offsets = { { filetype = "neo-tree", text = "󰙅  EXPLORER", text_align = "left", separator = true } },
    } } },
  { "nvim-lualine/lualine.nvim", config = function()
      require("lualine").setup({
        options = { theme = "auto", globalstatus = true },
        sections = {
          lualine_a = { "mode" },
          lualine_b = { "branch", "diff" },
          lualine_c = toolbar,
          lualine_x = {}, lualine_y = {}, lualine_z = { "location" },
        },
      })
    end },
  { "lewis6991/gitsigns.nvim", opts = {} },
  { "sindrets/diffview.nvim", cmd = { "DiffviewOpen", "DiffviewClose" } },
  { "nvim-telescope/telescope.nvim", cmd = "Telescope", dependencies = "nvim-lua/plenary.nvim" },
  { "folke/which-key.nvim", event = "VeryLazy", opts = {} },
}, { change_detection = { enabled = false } })

local map = vim.keymap.set
map("n", "<leader>e", "<cmd>Neotree toggle<cr>", { desc = "󰙅 File tree" })
map("n", "<leader>f", "<cmd>Telescope find_files<cr>", { desc = "󰈞 Find file" })
map("n", "<leader>g", "<cmd>Telescope live_grep<cr>", { desc = "󰊄 Search text" })
map("n", "<leader>d", "<cmd>DiffviewOpen<cr>", { desc = "󰊢 Review changes" })
map("n", "<leader>q", "<cmd>DiffviewClose<cr>", { desc = "󰅖 Close review" })
map("n", "<leader>l", function() popup("lazygit", "󰊢 Git") end, { desc = "󰊢 Git" })
map("n", "<leader>k", function() popup("lazydocker", "󰡨 Docker") end, { desc = "󰡨 Docker" })
map({ "n", "i", "v" }, "<C-s>", "<cmd>write<cr><esc>", { desc = "󰆓 Save" })

vim.api.nvim_create_autocmd("VimEnter", {
  callback = function()
    if #vim.api.nvim_list_uis() > 0 then vim.cmd("Neotree show") end
  end,
})
LUA

log "Installing editor plugins"
"$LOCAL_BIN/ide" --headless "+Lazy! sync" +qa || warn "Plugin install failed. Run 'ide' once to retry."

# ---------- PATH for future shells ----------
add_path() {
  local rc="$1" line='export PATH="$HOME/.local/bin:$PATH"'
  grep -qsF "$line" "$rc" || printf '\n%s\n' "$line" >> "$rc"
}
if [ "$OS" = Darwin ]; then add_path "$HOME/.zshrc"; else add_path "$HOME/.bashrc"; fi
case "${SHELL:-}" in */zsh) add_path "$HOME/.zshrc" ;; esac

# ---------- connect agents to Herdr ----------
log "Installing Herdr integrations"
mkdir -p "$HOME/.claude" "$HOME/.gemini/config"
herdr integration install claude
herdr integration install antigravity-cli

log "Installing the Herdr agent skill"
npx -y skills add herdrdev/herdr --skill herdr -g -y \
  -a claude-code -a antigravity -a antigravity-cli ||
  warn "Skill install failed. Re-run this script later."

# ---------- workspace launcher ----------
log "Installing the 'agents' launcher"
cat > "$LOCAL_BIN/agents" <<'LAUNCHER'
#!/usr/bin/env bash
# Usage: agents [--reset] [project-dir]
# Wide terminal (180+ columns), one screen:
#   +------------------------------+-----------+
#   | tree |  code                 |  Claude   |
#   |      |                       +-----------+
#   |------+-----------------------|  agy      |
#   | shell                        |           |
#   +------------------------------+-----------+
# Narrower: tab "code" (editor + shell) and tab "agents" (Claude | agy).
set -euo pipefail
export PATH="$HOME/.local/bin:$PATH:/opt/homebrew/bin:/usr/local/bin"

reset=0
if [ "${1:-}" = "--reset" ]; then reset=1; shift; fi
dir="$(cd "${1:-.}" && pwd)"
label="${dir#"$HOME"/}"

# Start the Herdr server if it is not running.
if ! herdr workspace list >/dev/null 2>&1; then
  nohup herdr server >"${TMPDIR:-/tmp}/herdr-server-$(id -u).log" 2>&1 &
  for _ in $(seq 1 50); do
    herdr workspace list >/dev/null 2>&1 && break
    sleep 0.2
  done
fi
list="$(herdr workspace list)" || { echo "Herdr server did not start." >&2; exit 1; }

ws="$(printf '%s' "$list" | jq -r --arg l "$label" \
  'first(.. | objects | select(.label? == $l) | .workspace_id // empty) // empty')"

if [ -n "$ws" ] && [ "$reset" = 1 ]; then
  herdr workspace close "$ws" >/dev/null
  ws=""
fi

split() { # pane direction ratio -> new pane id
  herdr pane split "$1" --direction "$2" --ratio "$3" --cwd "$dir" --no-focus |
    jq -er '.result.pane.pane_id'
}
name() { herdr pane rename "$1" "$2" >/dev/null; }

if [ -z "$ws" ]; then
  made="$(herdr workspace create --cwd "$dir" --label "$label" --no-focus)"
  ws="$(printf '%s' "$made" | jq -er '.result.workspace.workspace_id')"
  code="$(printf '%s' "$made" | jq -er '.result.root_pane.pane_id')"
  cols="${AGENTS_COLS:-$(tput cols 2>/dev/null || echo 120)}"

  if [ "$cols" -ge 180 ]; then
    claude_pane="$(split "$code" right 0.68)"
    agy_pane="$(split "$claude_pane" down 0.55)"
    shell_pane="$(split "$code" down 0.78)"
  else
    shell_pane="$(split "$code" down 0.75)"
    tab="$(herdr tab create --workspace "$ws" --cwd "$dir" --label "󰚩 agents" --no-focus)"
    claude_pane="$(printf '%s' "$tab" | jq -er '.result.root_pane.pane_id')"
    agy_pane="$(split "$claude_pane" right 0.55)"
  fi
  first_tab="$(printf '%s' "$made" | jq -er '.result.tab.tab_id')"
  herdr tab rename "$first_tab" "󰨞 code" >/dev/null

  name "$code" "󰈙 code"
  name "$claude_pane" "󰚩 claude"
  name "$agy_pane" "󰊭 antigravity"
  name "$shell_pane" " shell"

  herdr pane run "$code" ide >/dev/null
  herdr pane run "$claude_pane" claude >/dev/null
  herdr pane run "$agy_pane" agy >/dev/null
fi

herdr workspace focus "$ws" >/dev/null
[ -n "${HERDR_PANE_ID:-}" ] || exec herdr
LAUNCHER
chmod +x "$LOCAL_BIN/agents"

# ---------- Herdr look (only if you have no config yet) ----------
HERDR_CFG="${XDG_CONFIG_HOME:-$HOME/.config}/herdr/config.toml"
if [ ! -e "$HERDR_CFG" ]; then
  mkdir -p "$(dirname "$HERDR_CFG")"
  printf 'onboarding = false\n\n[theme]\nname = "catppuccin"\n' > "$HERDR_CFG"
fi

# ---------- clickable app: pick a folder, the workspace opens ----------
write_icon() { # output.png
  base64 --decode > "$1" <<'ICON'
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
ICON
}

if [ "$OS" = Darwin ]; then
  log "Creating the 'Herdr Workspace' app"
  # Ghostty shows colours and file icons correctly without extra setup.
  [ -d /Applications/Ghostty.app ] || brew install --cask ghostty
  APP="$HOME/Applications/Herdr Workspace.app"
  mkdir -p "$HOME/Applications"
  if [ ! -d "$APP" ]; then
    cat > "$TMP_DIR/app.applescript" <<'APPLE'
on run
  set projectDir to POSIX path of (choose folder with prompt "Choose a project folder")
  set launch to "exec \"$HOME/.local/bin/agents\" " & quoted form of projectDir
  do shell script "open -na Ghostty.app --args --maximize=true -e /bin/bash -lc " & quoted form of launch
end run
APPLE
    osacompile -o "$APP" "$TMP_DIR/app.applescript"
  fi
  write_icon "$TMP_DIR/icon.png"
  if sips -s format icns "$TMP_DIR/icon.png" --out "$APP/Contents/Resources/applet.icns" >/dev/null; then
    /usr/libexec/PlistBuddy -c "Delete :CFBundleIconName" "$APP/Contents/Info.plist" 2>/dev/null || true
    codesign --force --sign - "$APP" 2>/dev/null || true
    touch "$APP"
  fi
elif [ -n "${XDG_CURRENT_DESKTOP:-}${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
  log "Creating the 'Herdr Workspace' app"
  sudo apt-get install -y zenity
  data="${XDG_DATA_HOME:-$HOME/.local/share}"
  mkdir -p "$data/applications" "$data/icons"
  write_icon "$data/icons/herdr-workspace.png"
  cat > "$LOCAL_BIN/agents-app" <<'APPRUN'
#!/usr/bin/env bash
dir="$(zenity --file-selection --directory --title="Choose a project folder")" || exit 0
"$HOME/.local/bin/agents" "$dir" || { echo; read -rp "Something failed. Press Enter to close."; }
APPRUN
  chmod +x "$LOCAL_BIN/agents-app"
  cat > "$data/applications/herdr-workspace.desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=Herdr Workspace
Comment=Editor, Claude Code and Antigravity in one window
Exec="$LOCAL_BIN/agents-app"
Icon=$data/icons/herdr-workspace.png
Terminal=true
Categories=Development;
DESKTOP
else
  log "No desktop found (server): skipping the app"
fi

# ---------- project files (optional, never overwrites content) ----------
if [ -n "$PROJECT_DIR" ]; then
  log "Preparing $PROJECT_DIR"
  mkdir -p "$PROJECT_DIR"
  if [ ! -e "$PROJECT_DIR/AGENTS.md" ]; then
    cat > "$PROJECT_DIR/AGENTS.md" <<'DOC'
## Roles
- Claude Code: lead. Plans, writes backend code, reviews all diffs.
- Antigravity (agy): UI work, browser checks, second-opinion review.

## Rules
- Never edit the same files at once. For parallel work, use separate git worktrees.
- Hand off with: goal, files in scope, done criteria.
- Report back with: what changed, how it was verified, open issues.
- Ask before deploying, running migrations or force-pushing.
DOC
  else
    warn "AGENTS.md already exists, left unchanged."
  fi
  grep -qsxF '@AGENTS.md' "$PROJECT_DIR/CLAUDE.md" ||
    printf '\n@AGENTS.md\n' >> "$PROJECT_DIR/CLAUDE.md"
fi

log "Status"
herdr integration status || true

cat <<'DONE'

Setup finished. Next:
  1. Mac: use Ghostty (icons work without setup). Other terminals need a Nerd Font.
     Over SSH: the font matters on your laptop, not the server.
  2. Open a new terminal. Run `claude` once and `agy` once to sign in.
  3. Open the 'Herdr Workspace' app (Applications on Mac, app menu on Ubuntu)
     and pick your project. Or run `agents` inside the project folder.

  Click a file in the tree   open it on the right
  Click a tab / pane         switch to it
  Space f / Space g          find file / search text
  Bottom bar buttons         Files, Find, Search, Review, Git, Docker
  Space l / Space k          Git / Docker panel (q closes)
  Ctrl+s                     save
  Ctrl+b z                   zoom a pane     Ctrl+b q   detach
DONE
