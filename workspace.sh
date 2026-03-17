#!/bin/bash
# workspace.sh — Open a project in cmux with file tree + git + claude panes
#
# Usage:
#   workspace              (shows a menu of your projects)
#   workspace Ghost        (opens Ghost project directly)
#   workspace ~/some/path  (opens any folder directly)
#   workspace dsp          (skip permissions mode)
#   workspace Ghost dsp    (open project + skip permissions)

CONFIG_FILE="$HOME/.config/workspace/config"

# ---------- help & reset ----------

# ---------- parse flags ----------
# Default: other users run with --dangerously-skip-permissions
# Amir opts in explicitly with "dsp"
if [ "$USER" = "amir" ]; then
  CLAUDE_EXTRA_FLAGS=""
else
  CLAUDE_EXTRA_FLAGS="--dangerously-skip-permissions"
fi
CLAUDE_CONTINUE=""
args=()
for arg in "$@"; do
  if [ "$arg" = "dsp" ] || [ "$arg" = "--dsp" ]; then
    CLAUDE_EXTRA_FLAGS="--dangerously-skip-permissions"
  elif [ "$arg" = "no-dsp" ] || [ "$arg" = "--no-dsp" ]; then
    CLAUDE_EXTRA_FLAGS=""
  elif [ "$arg" = "continue" ] || [ "$arg" = "--continue" ]; then
    CLAUDE_CONTINUE="--continue"
  else
    args+=("$arg")
  fi
done
set -- "${args[@]}"

if [ "$1" = "--help" ] || [ "$1" = "-h" ]; then
  echo ""
  echo "  workspace — open a project in cmux with file tree + AI + git"
  echo ""
  echo "  Usage:"
  echo "    workspace              pick from a list of your projects"
  echo "    workspace MyApp        open a project by name"
  echo "    workspace ~/some/path  open any folder"
  echo "    workspace dsp          pick project + skip permissions"
  echo "    workspace MyApp dsp    open project + skip permissions"
  echo "    workspace continue     pick project + resume last session"
  echo "    workspace MyApp continue dsp   combine flags"
  echo "    workspace --reset      re-pick your projects folder"
  echo "    workspace --help       show this message"
  echo ""
  exit 0
fi

if [ "$1" = "--reset" ]; then
  rm -f "$CONFIG_FILE"
  echo "  Config cleared. Run workspace again to set up."
  exit 0
fi

# ---------- auto-update (background, non-blocking) ----------
(brew update --quiet && brew upgrade workspace --quiet) &>/dev/null &

# ---------- pre-flight checks ----------

# Must be running inside cmux
if [ -z "$CMUX_WORKSPACE_ID" ] && ! command -v cmux >/dev/null; then
  echo ""
  echo "  workspace needs to run inside cmux."
  echo "  Download cmux at https://cmux.dev, then run this command from a cmux terminal."
  echo ""
  exit 1
fi

if [ -z "$CMUX_WORKSPACE_ID" ] && command -v cmux >/dev/null; then
  echo ""
  echo "  workspace needs to run inside a cmux terminal."
  echo "  Open cmux and try again."
  echo ""
  exit 1
fi

# command_name:brew_package (same if identical)
_deps=("yazi:yazi" "lazygit:lazygit" "ffmpeg:ffmpeg" "magick:imagemagick" "resvg:resvg" "pdftoppm:poppler")
missing=()
for dep in "${_deps[@]}"; do
  cmd="${dep%%:*}"
  pkg="${dep##*:}"
  command -v "$cmd" >/dev/null || missing+=("$pkg")
done

if [ ${#missing[@]} -gt 0 ]; then
  # Check if Homebrew is installed
  if ! command -v brew >/dev/null; then
    echo ""
    echo "  Homebrew is required to install missing tools."
    echo ""
    printf "  Install Homebrew now? (y/n): "
    read -r yn
    if [ "$yn" = "y" ] || [ "$yn" = "Y" ]; then
      echo ""
      echo "  Installing Homebrew..."
      /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
      # Add brew to PATH for Apple Silicon Macs
      if [ -f /opt/homebrew/bin/brew ]; then
        eval "$(/opt/homebrew/bin/brew shellenv)"
      fi
    else
      echo "  Install Homebrew first: https://brew.sh"
      exit 1
    fi
  fi

  echo ""
  echo "  Installing missing tools: ${missing[*]}"
  echo "  ────────────────────────────────────────"
  brew install "${missing[@]}"

  # Verify they installed (re-check by command name)
  for dep in "${_deps[@]}"; do
    cmd="${dep%%:*}"
    pkg="${dep##*:}"
    if ! command -v "$cmd" >/dev/null; then
      echo ""
      echo "  Failed to install $pkg. Try manually: brew install $pkg"
      exit 1
    fi
  done
  echo ""
  echo "  All tools installed!"
  echo ""
fi

# ---------- first-run setup ----------

if [ ! -f "$CONFIG_FILE" ]; then
  echo ""
  echo "  ┌─────────────────────────────────────────────────────┐"
  echo "  │           Welcome to workspace!                     │"
  echo "  └─────────────────────────────────────────────────────┘"
  echo ""
  echo "  What is this?"
  echo "  workspace opens a coding environment with 3 panels:"
  echo ""
  echo "    ┌──────────┬────────────────────────┐"
  echo "    │          │                        │"
  echo "    │  Files   │  Agent (Claude, Codex, │"
  echo "    │  (yazi)  │  any CLI agent)        │"
  echo "    │          ├────────────────────────┤"
  echo "    │          │    Git (lazygit)       │"
  echo "    └──────────┴────────────────────────┘"
  echo ""
  echo "  All 3 panels point to your project folder automatically."
  echo ""
  echo "  How to use:"
  echo "    workspace              pick from a list of your projects"
  echo "    workspace MyApp        open a project by name"
  echo "    workspace ~/some/path  open any folder"
  echo ""
  echo "  ─────────────────────────────────────────────────────"
  echo ""
  echo "  First, let's set up where your projects live."
  echo "  This is the folder that contains all your project folders."
  echo "  (e.g. if your projects are at ~/Projects/app1, ~/Projects/app2,"
  echo "   then enter ~/Projects)"
  echo ""
  printf "  Your projects folder: "
  read -r user_dir
  user_dir="${user_dir/#\~/$HOME}"
  # resolve relative paths to absolute
  if [ -d "$user_dir" ]; then
    user_dir=$(cd "$user_dir" && pwd)
  elif [ -d "$HOME/$user_dir" ]; then
    user_dir=$(cd "$HOME/$user_dir" && pwd)
  fi

  if [ ! -d "$user_dir" ]; then
    echo "  That folder doesn't exist: $user_dir"
    exit 1
  fi

  mkdir -p "$(dirname "$CONFIG_FILE")"
  echo "$user_dir" > "$CONFIG_FILE"
  echo ""
  echo "  Saved! You can change this later by editing $CONFIG_FILE"
  echo ""
fi

PROJECTS_DIR=$(cat "$CONFIG_FILE")

if [ ! -d "$PROJECTS_DIR" ]; then
  echo ""
  echo "  Your projects folder no longer exists: $PROJECTS_DIR"
  echo ""
  printf "  Enter the new location (e.g., ~/Projects): "
  read -r user_dir
  user_dir="${user_dir/#\~/$HOME}"
  if [ -d "$user_dir" ]; then
    user_dir=$(cd "$user_dir" && pwd)
  elif [ -d "$HOME/$user_dir" ]; then
    user_dir=$(cd "$HOME/$user_dir" && pwd)
  fi

  if [ ! -d "$user_dir" ]; then
    echo "  That folder doesn't exist: $user_dir"
    exit 1
  fi

  echo "$user_dir" > "$CONFIG_FILE"
  PROJECTS_DIR="$user_dir"
  echo "  Updated! Using $PROJECTS_DIR"
  echo ""
fi

if [ ! -r "$PROJECTS_DIR" ] || [ ! -x "$PROJECTS_DIR" ]; then
  echo ""
  echo "  You don't have permission to access: $PROJECTS_DIR"
  echo ""
  echo "  To fix this, run:"
  echo "    chmod 755 \"$PROJECTS_DIR\""
  echo ""
  echo "  Or choose a different folder:"
  echo "    workspace --reset"
  echo ""
  exit 1
fi

# ---------- pick the project ----------

LAST_PROJECT_FILE="$HOME/.config/workspace/last_project"

if [ -n "$1" ]; then
  if [ -d "$1" ]; then
    PROJECT_PATH="$1"
  elif [ -d "$PROJECTS_DIR/$1" ]; then
    PROJECT_PATH="$PROJECTS_DIR/$1"
  else
    echo "Could not find project: $1"
    echo "Looked in: $1 and $PROJECTS_DIR/$1"
    exit 1
  fi
else
  # Build project list with "+ New Project" as the first entry
  projects=("+ New Project")
  for dir in "$PROJECTS_DIR"/*/; do
    [ -d "$dir" ] || continue
    projects+=("$(basename "$dir")")
  done

  if [ ${#projects[@]} -eq 1 ]; then
    echo "  (no projects found)"
    echo ""
    echo "  Your projects folder is empty: $PROJECTS_DIR"
    echo "  Add some project folders there, or run: workspace ~/path/to/a/project"
    echo ""
    exit 1
  fi

  # Find last used project to pre-select it (offset by 1 for "+ New Project")
  selected=0
  if [ -f "$LAST_PROJECT_FILE" ]; then
    last_name=$(cat "$LAST_PROJECT_FILE")
    for idx in "${!projects[@]}"; do
      if [ "${projects[$idx]}" = "$last_name" ]; then
        selected=$idx
        break
      fi
    done
  fi

  # --- arrow-key menu ---
  total=${#projects[@]}

  # Find the longest project name for consistent line clearing
  max_len=0
  for name in "${projects[@]}"; do
    [ ${#name} -gt $max_len ] && max_len=${#name}
  done

  draw_menu() {
    # Move cursor up to redraw (except first draw)
    if [ "$1" = "redraw" ]; then
      printf "\033[%dA" "$((total + 1))"
    fi
    for idx in "${!projects[@]}"; do
      # Clear the entire line first to prevent ghosting
      printf "\033[2K"
      if [ "$idx" -eq "$selected" ]; then
        printf "  \033[7m  ▸ %s  \033[0m\n" "${projects[$idx]}"
      else
        printf "      %s\n" "${projects[$idx]}"
      fi
    done
    printf "\033[2K\n"
  }

  # Hide cursor, restore on exit
  tput civis 2>/dev/null
  trap 'tput cnorm 2>/dev/null' EXIT

  echo ""
  echo "  Your projects:  (↑↓ to move, Enter to select)"
  echo "  ─────────────────────────────────────────────"
  draw_menu "first"

  while true; do
    # Read a single keypress
    IFS= read -rsn1 key
    if [ "$key" = $'\x1b' ]; then
      IFS= read -rsn2 rest
      key="${key}${rest}"
    fi

    case "$key" in
      $'\x1b[A')  # Up arrow
        selected=$(( (selected - 1 + total) % total ))
        draw_menu "redraw"
        ;;
      $'\x1b[B')  # Down arrow
        selected=$(( (selected + 1) % total ))
        draw_menu "redraw"
        ;;
      "")  # Enter key
        break
        ;;
    esac
  done

  # Restore cursor
  tput cnorm 2>/dev/null

  if [ "${projects[$selected]}" = "+ New Project" ]; then
    echo ""
    read -rp "  Project name: " new_name
    if [ -z "$new_name" ]; then
      echo "  No name given. Exiting."
      exit 1
    fi
    if [ -d "$PROJECTS_DIR/$new_name" ]; then
      echo "  Project '$new_name' already exists. Exiting."
      exit 1
    fi
    mkdir -p "$PROJECTS_DIR/$new_name"
    PROJECT_PATH="$PROJECTS_DIR/$new_name"
  else
    PROJECT_PATH="$PROJECTS_DIR/${projects[$selected]}"
  fi
fi

PROJECT_NAME=$(basename "$PROJECT_PATH")

# Save as last used project
mkdir -p "$(dirname "$LAST_PROJECT_FILE")"
echo "$PROJECT_NAME" > "$LAST_PROJECT_FILE"

echo ""
echo "  Opening $PROJECT_NAME..."
echo ""

# ---------- ensure session memory ----------
# Only create CLAUDE.md if one doesn't already exist.
# This tells Claude to use its built-in auto-memory for session handoffs.
if [ ! -f "$PROJECT_PATH/CLAUDE.md" ]; then
  cat > "$PROJECT_PATH/CLAUDE.md" << 'CLAUDEMD'
## Session Continuity
At the start of each session, check your auto-memory for prior context.
Before ending a session, save a brief summary of work done to your auto-memory.
CLAUDEMD
fi

# ---------- ensure yazi keymap exists ----------
# Prevents users from getting stuck in $EDITOR when pressing Enter on a file.
# Enter/l only enters directories; file contents show in yazi's preview pane.
YAZI_WS_CONFIG="$HOME/.config/workspace/yazi"
if [ ! -f "$YAZI_WS_CONFIG/keymap.toml" ]; then
  mkdir -p "$YAZI_WS_CONFIG"
  cat > "$YAZI_WS_CONFIG/keymap.toml" << 'KEYMAP'
[manager]
prepend_keymap = [
  { on = ["<Enter>"], run = "enter", desc = "Enter directory" },
  { on = ["l"],       run = "enter", desc = "Enter directory" },
]
KEYMAP
fi

# ---------- create the workspace ----------

# Reuse the current workspace — no orphan workspaces
MAIN_SURFACE="$CMUX_SURFACE_ID"

# 1. Rename the workspace in the sidebar to the project name
cmux workspace-action --action rename --title "$PROJECT_NAME" 2>/dev/null

# 2. Clear the screen and launch claude in the current pane
cmux send --surface "$MAIN_SURFACE" "clear && cd \"$PROJECT_PATH\" && claude $CLAUDE_EXTRA_FLAGS $CLAUDE_CONTINUE\n"
sleep 1

# 3. Split left for yazi — capture the new surface and pane IDs
YAZI_OUTPUT=$(cmux new-split left --surface "$MAIN_SURFACE" 2>&1)
YAZI_SURFACE=$(echo "$YAZI_OUTPUT" | grep -o 'surface:[0-9]*' | head -1)
sleep 0.5

# Look up which pane contains the yazi surface
TOOLS_PANE=$(cmux tree 2>&1 | grep -B1 "$YAZI_SURFACE" | grep -o 'pane:[0-9]*' | head -1)

# Send yazi to the left pane, rename and pin its tab
cmux send --surface "$YAZI_SURFACE" "cd \"$PROJECT_PATH\" && YAZI_CONFIG_HOME=\"$HOME/.config/workspace/yazi\" yazi .\n"
cmux rename-tab --surface "$YAZI_SURFACE" "Project Files" 2>/dev/null
cmux tab-action --action pin --tab "$YAZI_SURFACE" 2>/dev/null
sleep 0.5

# 4. Add lazygit as a second tab in the same pane
GIT_OUTPUT=$(cmux new-surface --pane "$TOOLS_PANE" 2>&1)
GIT_SURFACE=$(echo "$GIT_OUTPUT" | grep -o 'surface:[0-9]*' | head -1)
sleep 0.5

# Send lazygit to the new tab, rename and pin it
cmux send --surface "$GIT_SURFACE" "cd \"$PROJECT_PATH\" && lazygit\n"
cmux rename-tab --surface "$GIT_SURFACE" "Git Activity" 2>/dev/null
cmux tab-action --action pin --tab "$GIT_SURFACE" 2>/dev/null

# 5. If project has a dev server, start it + open in Chrome
if [ -f "$PROJECT_PATH/package.json" ]; then
  HAS_DEV=$(python3 -c "import json; d=json.load(open('$PROJECT_PATH/package.json')); print('yes' if 'dev' in d.get('scripts',{}) else 'no')" 2>/dev/null)
  if [ "$HAS_DEV" = "yes" ]; then
    # Start dev server in the background (no visible tab needed)
    cd "$PROJECT_PATH" && npm run dev &>/dev/null &
    sleep 2

    # Detect the dev server port from package.json or default to 3000
    DEV_PORT=$(python3 -c "
import json, re
pkg = json.load(open('$PROJECT_PATH/package.json'))
cmd = pkg.get('scripts', {}).get('dev', '')
m = re.search(r'--port[= ]+(\d+)', cmd) or re.search(r'-p[= ]+(\d+)', cmd)
print(m.group(1) if m else '3000')
" 2>/dev/null)

    # Open in Chrome for full rendering fidelity
    open -a "Google Chrome" "http://localhost:${DEV_PORT}" 2>/dev/null
  fi
fi
