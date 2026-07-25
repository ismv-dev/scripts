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
BASE_SH="$SETUP_DIR/base.sh"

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
# Step 1: Validate / install Claude Code
# =============================================================================

echo "1) Checking Claude Code installation..."
echo ""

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
    if [[ -z "$pm" ]]; then
      echo "Attempting installation via npm..."
      npm install -g @anthropic-ai/claude-code 2>&1 || {
        error "Installation via npm failed. Please install Claude Code manually."
        echo "  See: https://docs.anthropic.com/en/docs/claude-code/installation"
        exit 1
      }
    elif [[ "$pm" == "brew" ]]; then
      echo "Attempting installation via Homebrew..."
      brew install claude-code 2>&1 || {
        warn "Homebrew formula not found. Falling back to npm..."
        npm install -g @anthropic-ai/claude-code 2>&1 || {
          error "Installation failed. Please install Claude Code manually."
          echo "  See: https://docs.anthropic.com/en/docs/claude-code/installation"
          exit 1
        }
      }
    else
      echo "Installing via npm..."
      npm install -g @anthropic-ai/claude-code 2>&1 || {
        error "Installation failed. Please install Claude Code manually."
        echo "  See: https://docs.anthropic.com/en/docs/claude-code/installation"
        exit 1
      }
    fi

    if command -v claude &>/dev/null; then
      info "Claude Code installed successfully."
    else
      error "Claude Code was installed but could not be found in PATH."
      echo "  You may need to restart your terminal or add npm global bin to your PATH."
      exit 1
    fi
  else
    warn "Skipping Claude Code installation."
    echo "  cc-router requires Claude Code to function. You can install it later."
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

  echo "" >> "$config"
  echo "# --- cc-router (OpenRouter model selector) ---" >> "$config"
  echo "$SOURCE_LINE" >> "$config"
  info "$shell_name ($config): source line added"
  installed_count=$((installed_count + 1))
}

# Zsh configs
if command -v zsh &>/dev/null; then
  _add_to_shell_config "$HOME/.zshrc" "Zsh"
  _add_to_shell_config "$HOME/.zprofile" "Zsh (login)"
fi

# Bash configs
if command -v bash &>/dev/null; then
  _add_to_shell_config "$HOME/.bashrc" "Bash"
  _add_to_shell_config "$HOME/.bash_profile" "Bash (login)"
  _add_to_shell_config "$HOME/.profile" "Bash (profile)"
fi

# Fish shell config
if command -v fish &>/dev/null; then
  _add_to_shell_config "$HOME/.config/fish/config.fish" "Fish"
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
# Step 3: Smoke test
# =============================================================================

echo "3) Running smoke test..."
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
  echo "  - Syntax error in base.sh or cc-router.sh"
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