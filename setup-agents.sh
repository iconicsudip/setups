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
log "JetBrains Mono Nerd Font (file icons)"
if [ "$OS" = Darwin ]; then
  brew list --cask font-jetbrains-mono-nerd-font >/dev/null 2>&1 ||
    brew install --cask font-jetbrains-mono-nerd-font || warn "Font install failed."
else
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
export PATH="$HOME/.local/bin:$PATH"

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
  1. In your terminal app, set the font to "JetBrainsMono Nerd Font" (needed for icons).
     Over SSH: install the font on your laptop, not the server.
  2. Open a new terminal. Run `claude` once and `agy` once to sign in.
  3. cd into your project and run `agents`.

  Click a file in the tree   open it on the right
  Click a tab / pane         switch to it
  Space f / Space g          find file / search text
  Bottom bar buttons         Files, Find, Search, Review, Git, Docker
  Space l / Space k          Git / Docker panel (q closes)
  Ctrl+s                     save
  Ctrl+b z                   zoom a pane     Ctrl+b q   detach
DONE
