#!/usr/bin/env bash
# =============================================================================
# cc-router — Setup script
# =============================================================================
# This script:
#   1. Checks if Claude Code is installed; offers to install it if missing.
#   2. Ensures cc-router.sh is sourced from the user's shell config.
#   3. Runs a smoke test to confirm everything works.
#
# Usage:
#   ./setup.sh
# =============================================================================

# ---- Resolve script directory -----------------------------------------------

if [[ -n "$ZSH_VERSION" ]]; then
  SETUP_DIR="${0:A:h}"
elif [[ -n "$BASH_VERSION" ]]; then
  SETUP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
else
  SETUP_DIR="$(cd "$(dirname "$0")" && pwd)"
fi

CC_ROUTER_SH="$SETUP_DIR/cc-router.sh"

CONFIG_DIR="$HOME/.config"

# Colours for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

info()  { printf "${GREEN}✓${NC} %s\n" "$1"; }
warn()  { printf "${YELLOW}⚠${NC} %s\n" "$1"; }
error() { printf "${RED}✗${NC} %s\n" "$1"; }

echo "=========================================="
echo "  cc-router — Setup"
echo "=========================================="
echo ""

# =============================================================================
# Step 1: Validate dependencies (curl, jq) & Claude Code
# =============================================================================

echo "1) Checking system dependencies and Claude Code..."
echo ""

# Check curl
if command -v curl &>/dev/null; then
  info "curl found: $(command -v curl)"
else
  error "curl not found. cc-router requires curl for API calls."
  echo "  Please install curl via your system package manager."
fi

# Check jq
if command -v jq &>/dev/null; then
  info "jq found: $(command -v jq)"
else
  warn "jq not found. JSON processing will run in fallback mode."
  echo "  Installing jq is strongly recommended (e.g. 'brew install jq' or 'apt install jq')."
fi

if command -v claude &>/dev/null; then
  info "Claude Code found: $(command -v claude)"
else
  warn "Claude Code not found."

  # Detect the user's shell and preferred package manager
  pm=""
  if command -v npm &>/dev/null; then
    pm="npm"
  elif command -v brew &>/dev/null; then
    pm="brew"
  fi

  printf "\nClaude Code not found. Do you want to install Claude Code? [Y/n]: "
  read -r install_choice
  install_choice="${install_choice:-Y}"

  if [[ "$install_choice" =~ ^[Yy]$ ]]; then
    echo "Installing Claude Code (official installer: curl -fsSL https://claude.ai/install.sh | bash)..."
    if curl -fsSL https://claude.ai/install.sh | bash; then
      export PATH="$HOME/.local/bin:$PATH"
    else
      warn "Official curl installer failed. Attempting fallback installation..."
      if command -v npm &>/dev/null; then
        echo "Attempting installation via npm..."
        npm install -g @anthropic-ai/claude-code 2>&1 || {
          error "Installation via npm failed. Please install Claude Code manually."
          echo "  See: https://docs.anthropic.com/en/docs/claude-code/installation"
          exit 1
        }
      elif command -v brew &>/dev/null; then
        echo "Attempting installation via Homebrew..."
        brew install claude-code 2>&1 || {
          error "Installation via Homebrew failed. Please install Claude Code manually."
          echo "  See: https://docs.anthropic.com/en/docs/claude-code/installation"
          exit 1
        }
      else
        error "Installation failed. Please install Claude Code manually."
        echo "  See: https://docs.anthropic.com/en/docs/claude-code/installation"
        exit 1
      fi
    fi

    # Ensure ~/.local/bin is checked if claude is placed there
    if ! command -v claude &>/dev/null && [[ -x "$HOME/.local/bin/claude" ]]; then
      export PATH="$HOME/.local/bin:$PATH"
    fi

    if command -v claude &>/dev/null; then
      info "Claude Code installed successfully: $(command -v claude)"
    else
      warn "Claude Code was installed but could not be found in current PATH."
      echo "  You may need to restart your terminal or add '$HOME/.local/bin' to your PATH."
    fi
  else
    warn "Skipping Claude Code installation."
    echo "  cc-router requires Claude Code to function. You can install it later with:"
    echo "    curl -fsSL https://claude.ai/install.sh | bash"
  fi
fi

echo ""

# =============================================================================
# Step 2: Add cc-router.sh to all available shell configs
# =============================================================================

echo "2) Configuring shell integration for all available shells..."
echo ""

SOURCE_LINE="source \"$CC_ROUTER_SH\""
installed_count=0

# Scan for shell configs from all shells installed on the system
# Checks both common paths and the SHELL environment variable.

_add_to_shell_config() {
  local config="$1"
  local shell_name="$2"

  if [[ ! -f "$config" ]]; then
    warn "$shell_name ($config): not found - skipping"
    return 0
  fi

  if grep -qF "$CC_ROUTER_SH" "$config" 2>/dev/null; then
    info "$shell_name ($config): already sourced"
    return 0
  fi

  if grep -qF "cc-router.sh" "$config" 2>/dev/null; then
    warn "$shell_name ($config): found a different cc-router.sh path — skipping"
    return 0
  fi

  if {
    echo "" >> "$config" && \
    echo "# --- cc-router (OpenRouter model selector) ---" >> "$config" && \
    echo "$SOURCE_LINE" >> "$config"
  } 2>/dev/null; then
    info "$shell_name ($config): source line added"
    installed_count=$((installed_count + 1))
  else
    warn "$shell_name ($config): could not write to file (permission denied) - skipping"
  fi
}

# Zsh configs
if command -v zsh &>/dev/null; then
  _add_to_shell_config "$HOME/.zshrc" "Zsh"
  _add_to_shell_config "$HOME/.zprofile" "Zsh (login)"

  # Install native Zsh completion file if user has a custom zsh completions dir
  if [[ -f "$SETUP_DIR/completions/_cc-router" ]]; then
    for zdir in "$HOME/.zfunc" "$HOME/.zsh/completions"; do
      if [[ -d "$zdir" ]]; then
        cp "$SETUP_DIR/completions/_cc-router" "$zdir/_cc-router" 2>/dev/null && \
          info "Zsh completions: copied to $zdir/_cc-router"
      fi
    done
  fi
fi

# Bash configs
if command -v bash &>/dev/null; then
  _add_to_shell_config "$HOME/.bashrc" "Bash"
  _add_to_shell_config "$HOME/.bash_profile" "Bash (login)"
  _add_to_shell_config "$HOME/.profile" "Bash (profile)"
fi

# Fish shell config & completions
if command -v fish &>/dev/null; then
  _add_to_shell_config "$HOME/.config/fish/config.fish" "Fish"
  
  # Install native Fish completions
  if [[ -f "$SETUP_DIR/completions/cc-router.fish" ]]; then
    mkdir -p "$HOME/.config/fish/completions" 2>/dev/null || true
    cp "$SETUP_DIR/completions/cc-router.fish" "$HOME/.config/fish/completions/cc-router.fish" 2>/dev/null && \
      info "Fish completions: installed to $HOME/.config/fish/completions/cc-router.fish"
  fi
fi

if (( installed_count == 0 )); then
  echo ""
  warn "No new source lines were added (already configured or no configs found)"
else
  echo ""
  info "Added cc-router to $installed_count shell config(s)."
  echo "  To activate in your current shell, run:"
  echo "    exec \$SHELL"
fi

echo ""

# =============================================================================
# Step 3: Create config
# =============================================================================
echo "3) Setting up config"
if [[ ! -d "$CONFIG_DIR" ]]; then
  mkdir -p "$CONFIG_DIR"
fi

cc_router_config="$CONFIG_DIR/cc-router"
mkdir -p "$cc_router_config" "$cc_router_config/profiles" 2>/dev/null || true
touch "$cc_router_config/analysis.json" "$cc_router_config/history.json" "$cc_router_config/config.yaml" 2>/dev/null || true

if [[ ! -s "$cc_router_config/states.json" ]]; then
  cat << 'EOF' > "$cc_router_config/states.json" 2>/dev/null || true
{
  "active_profile": "default",
  "seen_models": [],
  "last_model_check": 0
}
EOF
fi

if [[ ! -s "$cc_router_config/profiles/default.json" ]]; then
  now_iso=$(date -u +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || date +"%Y-%m-%dT%H:%M:%SZ")
  cat << EOF > "$cc_router_config/profiles/default.json"
{
  "description": "Default configuration profile",
  "created_at": "$now_iso",
  "updated_at": "$now_iso",
  "models": [
    {
      "model": "anthropic/claude-fable-5",
      "note": "",
      "favorite": false,
      "tags": []
    },
    {
      "model": "anthropic/claude-opus-5",
      "note": "",
      "favorite": false,
      "tags": []
    },
    {
      "model": "openai/gpt-5.6-sol",
      "note": "",
      "favorite": false,
      "tags": []
    },
    {
      "model": "openai/gpt-5.6-terra",
      "note": "",
      "favorite": false,
      "tags": []
    },
    {
      "model": "openrouter/auto",
      "note": "",
      "favorite": false,
      "tags": []
    }
  ],
  "defaults": {
    "global": "openrouter/auto",
    "opus": "",
    "sonnet": "",
    "haiku": "",
    "subagent": "",
    "fast": "",
    "last-model": ""
  }
}
EOF
fi

if [[ ! -s "$cc_router_config/config.yaml" ]]; then
  cat << 'EOF' > "$cc_router_config/config.yaml"
openrouter-api-key:
artificialanalysis-api-key:
EOF
fi
info "Config directory ready at $cc_router_config"

echo ""

# =============================================================================
# Step 4: Smoke test
# =============================================================================

echo "4) Running smoke test..."
echo ""

# Source cc-router.sh in a subshell and test it
test_output=$(source "$CC_ROUTER_SH" && cc-router help 2>&1) || {
  error "Smoke test failed."
  echo "  Command: source $CC_ROUTER_SH && cc-router help"
  echo "  Output:"
  echo "$test_output"
  echo ""
  echo "Possible causes:"
  echo "  - Missing dependencies (jq, curl)"
  echo "  - Syntax error in cc-router.sh"
  echo "  - Permission issues"
  exit 1
}

info "cc-router help executed successfully."

# Final summary
echo ""
echo "=========================================="
echo "  Setup complete!"
echo "=========================================="
echo ""
echo "What's next:"
echo ""
echo "  1. Reload your shell or run:"
echo "       exec \$SHELL"
echo ""
echo "  2. Set your OpenRouter API key:"
echo "       cc-router api-key sk-or-v1-..."
echo ""
echo "  3. (Optional) Set your Artificial Analysis API key for advanced features:"
echo "       cc-router analysis-key aa-..."
echo ""
echo "  4. Try it out:"
echo "       cc-router"
echo ""