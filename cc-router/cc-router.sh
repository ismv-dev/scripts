#!/usr/bin/env bash
# =============================================================================
# cc-router — OpenRouter model selector & launcher for Claude Code
# =============================================================================
# This script manages OpenRouter models, profiles, notes, tags, metrics, and
# launches Claude Code (the `claude` CLI) seamlessly routed through OpenRouter.
#
# Core Usage:
#   cc-router                              Interactive fuzzy model picker & launcher
#   cc-router <model|id> [args...]         Launch directly with model name or ID
#   cc-router last [--dry-run]             Relaunch last used model
#   cc-router [--dry-run]                  Simulate launch without executing claude
#
# Model Management:
#   cc-router add <provider/model> [flags] Add model (--note, --fav, --tag, --no-validate)
#   cc-router rm  <model|id...> [--dry-run] Remove model(s) by name or numeric ID
#   cc-router list [flags]                 List models (--verbose, --compact, --raw, --order-by-*)
#   cc-router fav [list|add|rm|toggle]     Manage favorite models
#   cc-router tag [list|add|rm]            Manage tags per model
#   cc-router note [list|add|rm]           Manage model notes
#   cc-router models [-c <n>] [--all]      List newest releases from Artificial Analysis
#
# Routing & Defaults:
#   cc-router default [category] <model>   Set category default (--opus, --sonnet, --haiku, etc.)
#   cc-router default --dir <model>        Set directory-specific default (.cc-router)
#
# Profiles & Configuration:
#   cc-router profile [list|load|save|...] Manage isolated context profiles
#   cc-router api-key [key]                Set or inspect OpenRouter API key
#   cc-router analysis-key [key]           Set or inspect Artificial Analysis API key
#   cc-router max-output [tokens]          Set or view max output tokens
#   cc-router cache-ttl [seconds]          Set or view Artificial Analysis cache TTL
#   cc-router save [-f|--show|--dry-run]   Persist environment variables to shell config
#   cc-router export [-o <file>]           Export configuration and profile to JSON
#   cc-router import -i <file>             Import configuration and profile from JSON
#   cc-router purge [-f|--dry-run]         Reset all settings to original factory defaults
#
# Metrics & Benchmarking:
#   cc-router cost --tokens <count>        Estimate cost for given token count
#   cc-router compare <model1> <model2>    Side-by-side metric comparison
#   cc-router bench -m <model> [-p] [-n]   Benchmark latency and tokens/sec
#   cc-router history [-n <n>|--all]       View execution history
#   cc-router check-models                 Check for newly released AI models
#   cc-router update                       Pull latest changes from git repository
#   cc-router help                         Show complete help reference
#
# Dependencies: claude (Claude Code CLI), curl, jq (recommended)
# =============================================================================

# ---- Configuration ----------------------------------------------------------

# Configuration directory
export CC_CONFIG_DIR="$HOME/.config/cc-router"

# Config file for persistent settings (API key, max tokens, cache TTL)
export CC_CONFIG_FILE="$CC_CONFIG_DIR/config.yaml"

# Unified state file (stores active_profile, seen_models, last_model_check)
if [[ -z "${CC_STATES_FILE:-}" ]]; then
  CC_STATES_FILE="$CC_CONFIG_DIR/states.json"
  readonly CC_STATES_FILE
fi

# Profiles directory (each profile is stored as profiles/<name>.json)
if [[ -z "${CC_PROFILES_DIR:-}" ]]; then
  CC_PROFILES_DIR="$CC_CONFIG_DIR/profiles"
  readonly CC_PROFILES_DIR
fi

# Cache for Artificial Analysis API data (avoids rate-limiting)
if [[ -z "${CC_ANALYSIS_CACHE:-}" ]]; then
  CC_ANALYSIS_CACHE="$CC_CONFIG_DIR/analysis.json"
  readonly CC_ANALYSIS_CACHE
fi
# Cache TTL (default 10 minutes, can be overridden in config file)
if [[ -z "${CC_ANALYSIS_CACHE_TTL:-}" ]]; then
  CC_ANALYSIS_CACHE_TTL=600  # 10 minutes in seconds
fi

# File to store usage history
if [[ -z "${CC_HISTORY_FILE:-}" ]]; then
  CC_HISTORY_FILE="$CC_CONFIG_DIR/history.json"
  readonly CC_HISTORY_FILE
fi

# Default models that are seeded on first run
if [[ -z "${CC_DEFAULT_MODELS:-}" ]]; then
  CC_DEFAULT_MODELS=(
    "anthropic/claude-fable-5"
    "anthropic/claude-opus-5"
    "openai/gpt-5.6-sol"
    "openai/gpt-5.6-terra"
    "openrouter/auto"
    "openrouter/free"
  )
  readonly CC_DEFAULT_MODELS
fi

# ---- State management (states.json) -----------------------------------------

_cc_ensure_states_file() {
  if [[ -f "$CC_STATES_FILE" ]]; then
    return 0
  fi
  mkdir -p "$CC_CONFIG_DIR"

  # Migrate old standalone state files if they exist
  local active_prof="default"
  if [[ -f "$CC_CONFIG_DIR/active-profile" ]]; then
    active_prof=$(tr -d '[:space:]' < "$CC_CONFIG_DIR/active-profile" 2>/dev/null)
    [[ -z "$active_prof" ]] && active_prof="default"
    rm -f "$CC_CONFIG_DIR/active-profile"
  fi

  local last_check=0
  if [[ -f "$CC_CONFIG_DIR/last_model_check" ]]; then
    last_check=$(tr -d '[:space:]' < "$CC_CONFIG_DIR/last_model_check" 2>/dev/null)
    [[ ! "$last_check" =~ ^[0-9]+$ ]] && last_check=0
    rm -f "$CC_CONFIG_DIR/last_model_check"
  fi

  local seen_json="[]"
  if [[ -f "$CC_CONFIG_DIR/seen_models.json" ]]; then
    seen_json=$(cat "$CC_CONFIG_DIR/seen_models.json" 2>/dev/null || echo "[]")
    rm -f "$CC_CONFIG_DIR/seen_models.json"
  fi

  if command -v jq &>/dev/null; then
    jq -n \
      --arg p "$active_prof" \
      --argjson s "$seen_json" \
      --argjson c "$last_check" \
      '{active_profile: $p, seen_models: $s, last_model_check: $c}' > "$CC_STATES_FILE"
  else
    cat > "$CC_STATES_FILE" << EOF
{
  "active_profile": "$active_prof",
  "seen_models": $seen_json,
  "last_model_check": $last_check
}
EOF
  fi
}

_cc_get_active_profile() {
  _cc_ensure_states_file
  local prof="default"
  if command -v jq &>/dev/null; then
    prof=$(jq -r '.active_profile // "default"' "$CC_STATES_FILE" 2>/dev/null)
    [[ -z "$prof" || "$prof" == "null" ]] && prof="default"
  elif [[ -f "$CC_STATES_FILE" ]]; then
    prof=$(grep -o '"active_profile": *"[^"]*"' "$CC_STATES_FILE" 2>/dev/null | sed 's/.*"active_profile": *"//;s/"//')
    [[ -z "$prof" ]] && prof="default"
  fi
  echo "$prof"
}

_cc_set_active_profile() {
  local prof_name="$1"
  [[ -z "$prof_name" ]] && prof_name="default"
  _cc_ensure_states_file
  if command -v jq &>/dev/null; then
    local tmp_file
    tmp_file=$(mktemp)
    jq --arg p "$prof_name" '.active_profile = $p' "$CC_STATES_FILE" > "$tmp_file" && mv "$tmp_file" "$CC_STATES_FILE"
  fi
}

_cc_get_active_profile_file() {
  local active_prof
  active_prof=$(_cc_get_active_profile)
  echo "$CC_PROFILES_DIR/${active_prof}.json"
}

# ---- Profile management & defaults ------------------------------------------

_cc_ensure_profiles_dir() {
  mkdir -p "$CC_PROFILES_DIR"
  _cc_ensure_states_file
  _cc_ensure_default_profile
}

_cc_ensure_default_profile() {
  local default_pfile="$CC_PROFILES_DIR/default.json"
  if [[ -f "$default_pfile" ]]; then
    return 0
  fi

  mkdir -p "$CC_PROFILES_DIR"

  # Migrate old models.json and default.json if they exist
  local old_models_file="$CC_CONFIG_DIR/models.json"
  local old_defaults_file="$CC_CONFIG_DIR/default.json"

  if [[ -f "$old_models_file" || -f "$old_defaults_file" ]]; then
    local models_content="[]"
    local defaults_content="{}"
    if [[ -f "$old_models_file" ]]; then
      models_content=$(jq '.models // []' "$old_models_file" 2>/dev/null || echo "[]")
      rm -f "$old_models_file"
    fi
    if [[ -f "$old_defaults_file" ]]; then
      defaults_content=$(jq '.defaults // {}' "$old_defaults_file" 2>/dev/null || echo "{}")
      rm -f "$old_defaults_file"
    fi
    local now_iso
    now_iso=$(date -u +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || date +"%Y-%m-%dT%H:%M:%SZ")
    if command -v jq &>/dev/null; then
      jq -n \
        --arg desc "Default configuration profile" \
        --arg now "$now_iso" \
        --argjson m "$models_content" \
        --argjson d "$defaults_content" \
        '{description: $desc, created_at: $now, updated_at: $now, models: $m, defaults: $d}' > "$default_pfile"
      return 0
    fi
  fi

  local now_iso
  now_iso=$(date -u +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || date +"%Y-%m-%dT%H:%M:%SZ")
  cat > "$default_pfile" << EOF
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
}

_cc_ensure_models_file() {
  _cc_ensure_profiles_dir
}

_cc_ensure_defaults_file() {
  _cc_ensure_profiles_dir
}

# Read defaults from active profile JSON into global variables
_cc_read_defaults() {
  _cc_defaults_models=()
  _cc_defaults_global=""
  _cc_defaults_opus=""
  _cc_defaults_sonnet=""
  _cc_defaults_haiku=""
  _cc_defaults_subagent=""
  _cc_defaults_fast=""
  _cc_defaults_last_model=""

  local pfile
  pfile=$(_cc_get_active_profile_file)
  if [[ ! -f "$pfile" ]]; then
    _cc_ensure_default_profile
  fi

  if command -v jq &>/dev/null; then
    if [[ -n "$ZSH_VERSION" ]]; then
      _cc_defaults_models=("${(@f)$(jq -r '.models[]?.model // empty' "$pfile" 2>/dev/null)}")
    else
      while IFS= read -r line; do
        [[ -n "$line" ]] && _cc_defaults_models+=("$line")
      done <<< "$(jq -r '.models[]?.model // empty' "$pfile" 2>/dev/null)"
    fi

    _cc_defaults_global=$(jq -r '.defaults.global // ""' "$pfile" 2>/dev/null)
    _cc_defaults_opus=$(jq -r '.defaults.opus // ""' "$pfile" 2>/dev/null)
    _cc_defaults_sonnet=$(jq -r '.defaults.sonnet // ""' "$pfile" 2>/dev/null)
    _cc_defaults_haiku=$(jq -r '.defaults.haiku // ""' "$pfile" 2>/dev/null)
    _cc_defaults_subagent=$(jq -r '.defaults.subagent // ""' "$pfile" 2>/dev/null)
    _cc_defaults_fast=$(jq -r '.defaults.fast // ""' "$pfile" 2>/dev/null)
    _cc_defaults_last_model=$(jq -r '.defaults."last-model" // ""' "$pfile" 2>/dev/null)
  fi
}

# Get a default model by category from active profile
_cc_get_default() {
  local category="$1"
  _cc_read_defaults
  case "$category" in
    global)       echo "$_cc_defaults_global" ;;
    opus)         echo "$_cc_defaults_opus" ;;
    sonnet)       echo "$_cc_defaults_sonnet" ;;
    haiku)        echo "$_cc_defaults_haiku" ;;
    subagent)     echo "$_cc_defaults_subagent" ;;
    fast)         echo "$_cc_defaults_fast" ;;
    "last-model") echo "$_cc_defaults_last_model" ;;
    *)            echo "" ;;
  esac
}

# Set a default model by category in active profile
_cc_set_default() {
  local category="$1" model="$2"
  local pfile
  pfile=$(_cc_get_active_profile_file)
  mkdir -p "$(dirname "$pfile")"
  [[ ! -f "$pfile" ]] && _cc_ensure_default_profile

  if command -v jq &>/dev/null; then
    local tmp_file now_iso
    now_iso=$(date -u +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || date +"%Y-%m-%dT%H:%M:%SZ")
    tmp_file=$(mktemp)
    jq --arg cat "$category" --arg model "$model" --arg now "$now_iso" '
      .defaults[$cat] = $model | .updated_at = $now
    ' "$pfile" > "$tmp_file" && mv "$tmp_file" "$pfile"
  fi
}

# Get the last used model from active profile
_cc_get_last_model() {
  _cc_get_default "last-model"
}

# Set the last used model in active profile
_cc_set_last_model() {
  local model="$1"
  _cc_set_default "last-model" "$model"
}

# ---- Model category database -------------------------------------------------
# Maps model name substrings to categories for --order-by filtering.
# Categories: agentic, coding, speed

_cc_model_category() {
  local model="$1"
  # agentic: opus, sol, fable, auto
  # coding: sonnet, terra, gpt-5.6, claude-4.5
  # speed: haiku, flash, mini, turbo, terra
  if [[ "$model" =~ (opus|sol|fable|auto|o3|o4) ]]; then
    echo "agentic"
  elif [[ "$model" =~ (sonnet|gpt-5\.6|claude-4\.5|deepseek|qwq) ]]; then
    echo "coding"
  elif [[ "$model" =~ (haiku|flash|mini|turbo|terra|gemini-2\.0) ]]; then
    echo "speed"
  else
    echo "general"
  fi
}

# ---- Fuzzy match helper -----------------------------------------------------
# Returns 0 (true) if pattern matches string using fuzzy matching (characters in order)
# Usage: _cc_fuzzy_match "pattern" "string"
_cc_fuzzy_match() {
  local pattern="$1"
  local string="$2"
  local p_len=${#pattern}
  local s_len=${#string}
  local p_idx=0
  local s_idx=0

  # Empty pattern matches everything
  [[ -z "$pattern" ]] && return 0

  # Convert both to lowercase for case-insensitive matching
  pattern=$(echo "$pattern" | tr '[:upper:]' '[:lower:]')
  string=$(echo "$string" | tr '[:upper:]' '[:lower:]')

  local p_char s_char
  while true; do
    if (( p_idx >= p_len || s_idx >= s_len )); then
      break
    fi
    p_char="${pattern:$p_idx:1}"
    s_char="${string:$s_idx:1}"
    if [[ "$p_char" == "$s_char" ]]; then
      p_idx=$((p_idx + 1))
    fi
    s_idx=$((s_idx + 1))
  done

  # Match if all pattern characters were found in order
  (( p_idx == p_len ))
}

# ---- Config file helpers ----------------------------------------------------

# Load config file (YAML format) into shell variables.
# Uses yq if available, otherwise falls back to simple grep/sed.
# Config keys: OPENROUTER-API-KEY, ARTIFICIALANALYSIS-API-KEY, last-model, MAX-OUTPUT-TOKENS, ANALYSIS-CACHE-TTL, profiles
_cc_load_config() {
  local env_key
  if [[ -f "$CC_CONFIG_FILE" ]]; then
    if command -v yq &>/dev/null; then
      # Use yq to parse YAML and export as shell variables
      # Convert kebab-case keys to underscored env vars
      eval "$(yq -r 'to_entries | .[] | "export \(.key | gsub("-"; "_") | ascii_upcase)=\(.value | @sh)"' "$CC_CONFIG_FILE" 2>/dev/null)"
    else
      # Fallback: simple KEY: VALUE parsing (handles basic YAML)
      while IFS=: read -r key value; do
        key="${key%%#*}"  # strip comments
        key="${key%% }"   # strip trailing spaces
        value="${value## }"  # strip leading spaces
        value="${value%%#*}"  # strip inline comments
        value="${value%% }"   # strip trailing spaces
        if [[ -n "$key" && -n "$value" ]]; then
          # Remove surrounding quotes
          value="${value%\"}"
          value="${value#\"}"
          value="${value%\'}"
          value="${value#\'}"
          # Convert kebab-case to underscored uppercase for env vars
          env_key=$(echo "$key" | tr '-' '_' | tr '[:lower:]' '[:upper:]')
          export "$env_key"="$value"
        fi
      done < "$CC_CONFIG_FILE"
    fi
  fi

  # Map config keys to CC_* variables used by the script
  export CC_ANALYSIS_API_KEY="${ARTIFICIALANALYSIS_API_KEY:-${CC_ANALYSIS_API_KEY:-}}"
  export CC_MAX_OUTPUT_TOKENS="${MAX_OUTPUT_TOKENS:-${CC_MAX_OUTPUT_TOKENS:-}}"
  export CC_ANALYSIS_CACHE_TTL="${ANALYSIS_CACHE_TTL:-${CC_ANALYSIS_CACHE_TTL:-}}"
  export CC_LAST_MODEL="${LAST_MODEL:-${CC_LAST_MODEL:-}}"
}

# save a key=value pair to the config file (YAML format).
# Keys use kebab-case (OPENROUTER-API-KEY, ARTIFICIALANALYSIS-API-KEY, last-model, profiles)
_cc_set_config() {
  local key="$1" value="$2"
  mkdir -p "$(dirname "$CC_CONFIG_FILE")"

  if command -v yq &>/dev/null; then
    # Use yq to set the value in YAML
    yq -i ".${key} = \"${value}\"" "$CC_CONFIG_FILE" 2>/dev/null || echo "${key}: ${value}" >> "$CC_CONFIG_FILE"
  else
    # Fallback: simple KEY: VALUE format
    if [[ -f "$CC_CONFIG_FILE" ]] && grep -q "^${key}:" "$CC_CONFIG_FILE" 2>/dev/null; then
      if [[ "$(uname -s)" == "Darwin" ]]; then
        sed -i '' "s|^${key}:.*|${key}: ${value}|" "$CC_CONFIG_FILE"
      else
        sed -i "s|^${key}:.*|${key}: ${value}|" "$CC_CONFIG_FILE"
      fi
    else
      echo "${key}: ${value}" >> "$CC_CONFIG_FILE"
    fi
  fi
}

# Get a config value by key (kebab-case).
_cc_get_config() {
  local key="$1"
  if [[ -f "$CC_CONFIG_FILE" ]]; then
    if command -v yq &>/dev/null; then
      yq -r ".${key} // \"\"" "$CC_CONFIG_FILE" 2>/dev/null
    else
      grep "^${key}:" "$CC_CONFIG_FILE" 2>/dev/null | head -1 | sed 's/^[^:]*: *//' | sed 's/^"//;s/"$//;s/^'"'"'//;s/'"'"'$//'
    fi
  fi
}

# ---- Artificial Analysis API integration ------------------------------------

# Fetch the Artificial Analysis models JSON, caching for configured TTL.
# Sets the global variable `_cc_analysis_json` to the raw JSON string.
# Returns 0 on success, 1 on failure (API key missing, network error, etc.).
_cc_analysis_fetch() {
  local api_key
  api_key=$(_cc_get_config "ARTIFICIALANALYSIS-API-KEY")

  if [[ -z "$api_key" ]]; then
    return 1  # No API key configured — silent fail, caller decides what to do
  fi

  # Get cache TTL from config (default 600 seconds = 10 minutes)
  local cache_ttl
  cache_ttl=$(_cc_get_config "ANALYSIS-CACHE-TTL")
  [[ -z "$cache_ttl" ]] && cache_ttl=600

  # Check cache freshness
  if [[ -f "$CC_ANALYSIS_CACHE" ]]; then
    local cache_age now
    now=$(date +%s)
    if [[ "$(uname -s)" == "Darwin" ]]; then
      cache_age=$(( now - $(stat -f %m "$CC_ANALYSIS_CACHE" 2>/dev/null || echo 0) ))
    else
      cache_age=$(( now - $(stat -c %Y "$CC_ANALYSIS_CACHE" 2>/dev/null || echo 0) ))
    fi
    if (( cache_age < cache_ttl )); then
      _cc_analysis_json=$(< "$CC_ANALYSIS_CACHE")
      return 0
    fi
  fi

  # Download fresh data
  local response
  response=$(curl -sS --max-time 15 \
    -H "x-api-key: $api_key" \
    "https://artificialanalysis.ai/api/v2/data/llms/models" 2>/dev/null) || return 1

  # Validate it's JSON
  if ! echo "$response" | grep -q '^\s*{'; then
    return 1
  fi

  mkdir -p "$(dirname "$CC_ANALYSIS_CACHE")"
  echo "$response" > "$CC_ANALYSIS_CACHE"
  _cc_analysis_json="$response"
  return 0
}

# Normalize an OpenRouter model slug for matching against analysis slugs.
# e.g. "openai/gpt-5.6-sol" → "gpt-5-6-sol"
#      "anthropic/claude-opus-5" → "claude-opus-5"
_cc_analysis_normalize_slug() {
  local slug="$1"
  # Take only the part after the last /
  slug="${slug##*/}"
  # Replace dots with dashes for matching
  slug="${slug//./-}"
  # Lowercase (cross-shell: use tr)
  echo "$slug" | tr '[:upper:]' '[:lower:]'
}

# Look up a field for a model in the cached analysis JSON.
# Usage: _cc_analysis_lookup <openrouter_slug> <jq_filter>
# Returns the value via stdout, or empty string if not found.
_cc_analysis_lookup() {
  local model_slug="$1" jq_filter="$2"
  local normalized

  if [[ -z "${_cc_analysis_json:-}" ]]; then
    return 1
  fi

  normalized=$(_cc_analysis_normalize_slug "$model_slug")

  # Use jq to find the model whose slug contains the normalized name.
  echo "$_cc_analysis_json" | jq -r --arg slug "$normalized" --arg filter "$jq_filter" '
    .data[]
    | select(.slug | ascii_downcase | contains($slug))
    | '"$jq_filter"'
  ' 2>/dev/null | head -1 | sed 's/^null$//'
}

# Get the Artificial Analysis UUID for a model slug.
# Usage: _cc_analysis_id <openrouter_slug>
# Outputs the full UUID (e.g. 8afc250d-b538-45a2-812a-4605f4ffd87e).
_cc_analysis_id() {
  _cc_analysis_lookup "$1" '.id'
}

# Get the short (first 8 chars) ID for display/removal.
# Usage: _cc_analysis_short_id <openrouter_slug>
_cc_analysis_short_id() {
  local full
  full=$(_cc_analysis_id "$1")
  if [[ -n "$full" ]]; then
    echo "$full" | cut -d- -f1
  fi
}

# Resolve a short ID (first UUID segment) back to the full model slug.
# Usage: _cc_analysis_resolve_id <short_id_or_uuid>
# Outputs the matching model slug, or empty if not found.
_cc_analysis_resolve_id() {
  local needle="$1"
  local analysis_slug norm_analysis m result

  if [[ -z "${_cc_analysis_json:-}" ]]; then
    return 1
  fi

  analysis_slug=$(echo "$_cc_analysis_json" | jq -r --arg id "$needle" '
    .data[] | select(.id | startswith($id)) | .slug
  ' 2>/dev/null | head -1)
  [[ -z "$analysis_slug" ]] && return 1

  norm_analysis=$(echo "$analysis_slug" | tr '[:upper:]' '[:lower:]' | sed 's/-high$//;s/-low$//;s/-medium$//')

  for m in "${_cc_models[@]}"; do
    result=$(_cc_analysis_normalize_slug "$m")
    if [[ "$result" == "$norm_analysis" ]]; then
      echo "$m"
      return 0
    fi
  done
  return 1
}

# ---- Subcommand: analysis-key -----------------------------------------------

_cc_cmd_analysis_key() {
  local key="$1"

  if [[ -z "$key" ]]; then
    local current
    current=$(_cc_get_config "ARTIFICIALANALYSIS-API-KEY")
    if [[ -n "$current" ]]; then
      echo "Current analysis API key: ${current:0:12}...${current: -4}"
    else
      echo "No analysis API key set (Requires ArtificialAnalysis API key)."
      echo "Usage: cc-router analysis-key <your-api-key>"
      echo "Get a key at: https://artificialanalysis.ai"
    fi
    return 0
  fi

  _cc_set_config "ARTIFICIALANALYSIS-API-KEY" "$key"
  # Invalidate cache so next fetch uses the new key
  rm -f "$CC_ANALYSIS_CACHE"
  echo "Analysis API key saved. Cache cleared."
}

# ---- Subcommand: cache-ttl --------------------------------------------------

_cc_cmd_cache_ttl() {
  local ttl="$1"

  if [[ -z "$ttl" ]]; then
    local current_ttl
    current_ttl=$(_cc_get_config "ANALYSIS-CACHE-TTL")
    [[ -z "$current_ttl" ]] && current_ttl=600
    echo "Current cache TTL: ${current_ttl} seconds ($((current_ttl / 60)) minutes)"
    echo "Usage: cc-router cache-ttl <seconds>"
    return 0
  fi

  if [[ ! "$ttl" =~ ^[0-9]+$ ]]; then
    echo "Error: TTL must be a number (seconds)."
    return 1
  fi

  _cc_set_config "ANALYSIS-CACHE-TTL" "$ttl"
  echo "Cache TTL set to: $ttl seconds ($((ttl / 60)) minutes)"
}

# ---- Periodic New Model Verification ----------------------------------------

# Silently and periodically checks against Artificial Analysis data
# to notify the user if new major AI models have become available.
_cc_check_new_models() {
  # Skip notification for commands that require pristine stdout (e.g. raw, export)
  local first_arg="${1:-}"
  for arg in "$@"; do
    if [[ "$arg" == "--raw" || "$arg" == "-r" ]]; then
      return 0
    fi
  done
  if [[ "$first_arg" == "export" ]]; then
    return 0
  fi

  # Check if alert is explicitly disabled in config
  local disabled
  disabled=$(_cc_get_config "DISABLE-NEW-MODEL-ALERT")
  [[ "$disabled" == "true" || "$disabled" == "1" ]] && return 0

  # Check if analysis API key is configured
  local api_key
  api_key=$(_cc_get_config "ARTIFICIALANALYSIS-API-KEY")
  [[ -z "$api_key" ]] && return 0

  # Check interval (default 86400s = 24h, or configured NEW-MODEL-CHECK-INTERVAL)
  local check_interval
  check_interval=$(_cc_get_config "NEW-MODEL-CHECK-INTERVAL")
  [[ -z "$check_interval" || ! "$check_interval" =~ ^[0-9]+$ ]] && check_interval=86400

  _cc_ensure_states_file

  local now last_check=0
  now=$(date +%s)

  if command -v jq &>/dev/null; then
    last_check=$(jq -r '.last_model_check // 0' "$CC_STATES_FILE" 2>/dev/null || echo 0)
    [[ ! "$last_check" =~ ^[0-9]+$ ]] && last_check=0
    if (( now - last_check < check_interval )); then
      return 0
    fi
  fi

  # Fetch analysis data silently
  if ! _cc_analysis_fetch 2>/dev/null; then
    return 0
  fi
  [[ -z "${_cc_analysis_json:-}" ]] && return 0

  if command -v jq &>/dev/null; then
    local seen_count
    seen_count=$(jq '.seen_models | length // 0' "$CC_STATES_FILE" 2>/dev/null || echo 0)

    # First run initialization: if seen_models is empty, populate with current slugs and record timestamp
    if (( seen_count == 0 )); then
      local all_slugs tmp_file
      all_slugs=$(echo "$_cc_analysis_json" | jq -c '[.data[].slug // empty]' 2>/dev/null)
      [[ -z "$all_slugs" || "$all_slugs" == "null" ]] && all_slugs="[]"
      tmp_file=$(mktemp)
      jq --argjson slugs "$all_slugs" --argjson now "$now" '
        .seen_models = $slugs | .last_model_check = $now
      ' "$CC_STATES_FILE" > "$tmp_file" && mv "$tmp_file" "$CC_STATES_FILE"
      return 0
    fi

    # Compare with seen models
    local new_models_json
    new_models_json=$(echo "$_cc_analysis_json" | jq -r --slurpfile states "$CC_STATES_FILE" '
      ($states[0].seen_models // []) as $seen_list |
      [.data[] | select(.slug != null and (.slug as $s | ($seen_list | index($s) | not)))]
      | group_by(.model_creator.slug)
      | .[]
      | sort_by(.release_date // "")
      | reverse[:2]
      | .[]
      | select(.model_creator.slug | IN("anthropic","openai","google","deepseek","kimi","alibaba","meta","mistral","xai","cohere"))
      | "\((.model_creator.slug // "provider"))/\(.slug) (\(.release_date // "recent"))"
    ' 2>/dev/null)

    # Update states.json with latest slugs and timestamp
    local all_current_slugs tmp_file
    all_current_slugs=$(echo "$_cc_analysis_json" | jq -c '[.data[].slug // empty]' 2>/dev/null)
    [[ -z "$all_current_slugs" || "$all_current_slugs" == "null" ]] && all_current_slugs="[]"
    tmp_file=$(mktemp)
    jq --argjson slugs "$all_current_slugs" --argjson now "$now" '
      .seen_models = $slugs | .last_model_check = $now
    ' "$CC_STATES_FILE" > "$tmp_file" && mv "$tmp_file" "$CC_STATES_FILE"

    # If new models were found, display alert
    if [[ -n "$new_models_json" ]]; then
      echo ""
      echo "╭────────────────────────────────────────────────────────────────────────╮"
      echo "│ 💡 New AI Models Available (Artificial Analysis):                       │"
      while IFS= read -r nmodel; do
        [[ -z "$nmodel" ]] && continue
        printf "│   • %-67s│\n" "$nmodel"
      done <<< "$new_models_json"
      echo "│                                                                        │"
      echo "│ Run 'cc-router models' to view all or 'cc-router add <model>' to add.  │"
      echo "╰────────────────────────────────────────────────────────────────────────╯"
      echo ""
    fi
  fi
}

# Subcommand: check-models (forces an immediate check)
_cc_cmd_check_models() {
  local api_key
  api_key=$(_cc_get_config "ARTIFICIALANALYSIS-API-KEY")
  if [[ -z "$api_key" ]]; then
    echo "Error: Requires ArtificialAnalysis API key."
    echo "Run 'cc-router analysis-key <key>' to enable model checks."
    return 1
  fi

  echo "Checking for new models on Artificial Analysis..."
  if ! _cc_analysis_fetch 2>/dev/null; then
    echo "Error: Could not retrieve data from Artificial Analysis."
    return 1
  fi

  if command -v jq &>/dev/null; then
    local recent_models
    recent_models=$(echo "$_cc_analysis_json" | jq -r '
      [.data[] | select(.release_date != null and .slug != null)]
      | sort_by(.release_date)
      | reverse[:8]
      | .[]
      | "\((.model_creator.slug // "provider"))/\(.slug)|\(.release_date // "—")|\(.evaluations.artificial_analysis_intelligence_index // "—")|\(.evaluations.artificial_analysis_coding_index // "—")"
    ' 2>/dev/null)

    echo ""
    echo "Latest model releases (Artificial Analysis):"
    echo "========================================================================="
    printf "%-35s %-12s %-10s %s\n" "MODEL" "RELEASED" "INTEL" "CODING"
    echo "-------------------------------------------------------------------------"
    while IFS='|' read -r r_slug r_date r_intel r_coding; do
      [[ -z "$r_slug" ]] && continue
      printf "%-35s %-12s %-10s %s\n" "$r_slug" "$r_date" "$r_intel" "$r_coding"
    done <<< "$recent_models"
    echo ""
    echo "Tip: Run 'cc-router add <provider/model>' to add any model to your list."

    # Update states.json with seen models and last check timestamp
    _cc_ensure_states_file
    local all_current_slugs now tmp_file
    now=$(date +%s)
    all_current_slugs=$(echo "$_cc_analysis_json" | jq -c '[.data[].slug // empty]' 2>/dev/null)
    [[ -z "$all_current_slugs" || "$all_current_slugs" == "null" ]] && all_current_slugs="[]"
    tmp_file=$(mktemp)
    jq --argjson slugs "$all_current_slugs" --argjson now "$now" '
      .seen_models = $slugs | .last_model_check = $now
    ' "$CC_STATES_FILE" > "$tmp_file" && mv "$tmp_file" "$CC_STATES_FILE"
  fi
}

# ---- Subcommand: update -----------------------------------------------------

_cc_cmd_update() {
  local repo_dir
  repo_dir=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
  
  if [[ ! -d "$repo_dir/.git" ]]; then
    echo "Error: Not a git repository. Cannot update."
    return 1
  fi
  
  echo "Updating cc-router from git repository..."
  cd "$repo_dir" && git pull
  
  if [[ $? -eq 0 ]]; then
    echo "Update complete. Please restart your shell or run 'source $repo_dir/cc-router.sh' to reload."
  else
    echo "Update failed. Check git output above."
    return 1
  fi
}

# ---- Helper: ensure the models / profiles exist -----------------------------

_cc_ensure_models_file() {
  _cc_ensure_profiles_dir
}

# ---- Helper: ensure the history file exists ----------------------------------

_cc_ensure_history_file() {
  if [[ -f "$CC_HISTORY_FILE" ]]; then
    return 0
  fi

  mkdir -p "$(dirname "$CC_HISTORY_FILE")"
  echo "[]" > "$CC_HISTORY_FILE"
}

# ---- Helper: ensure the config file exists -----------------------------------

_cc_ensure_config_file() {
  if [[ -f "$CC_CONFIG_FILE" ]]; then
    return 0
  fi

  mkdir -p "$(dirname "$CC_CONFIG_FILE")"
  cat > "$CC_CONFIG_FILE" << 'EOF'
# cc-router configuration
OPENROUTER-API-KEY: ""
ARTIFICIALANALYSIS-API-KEY: ""
MAX-OUTPUT-TOKENS: ""
last-model: ""
EOF
}

# ---- Helper: read models from active profile into array (cross-shell) --------

_cc_read_models() {
  _cc_models=()

  local pfile
  pfile=$(_cc_get_active_profile_file)
  if [[ ! -f "$pfile" ]]; then
    _cc_ensure_default_profile
  fi

  if command -v jq &>/dev/null; then
    # Use jq to parse JSON from active profile file
    if [[ -n "$ZSH_VERSION" ]]; then
      _cc_models=("${(@f)$(jq -r '.models[]?.model // empty' "$pfile" 2>/dev/null)}")
    else
      while IFS= read -r line; do
        [[ -n "$line" ]] && _cc_models+=("$line")
      done <<< "$(jq -r '.models[]?.model // empty' "$pfile" 2>/dev/null)"
    fi
  else
    # Fallback: try to extract models with grep/sed
    if [[ -n "$ZSH_VERSION" ]]; then
      _cc_models=("${(@f)$(grep -o '"model": "[^"]*"' "$pfile" 2>/dev/null | sed 's/"model": "//;s/"//')}")
    else
      while IFS= read -r line; do
        [[ -n "$line" ]] && _cc_models+=("$line")
      done <<< "$(grep -o '"model": "[^"]*"' "$pfile" 2>/dev/null | sed 's/"model": "//;s/"//')"
    fi
  fi
}

# ---- Persistent model ID management -----------------------------------------
# Each model's ID is simply its line number in the models array (1-based).
# This is stable per-session and user-editable by reordering the JSON file.

# Get the stable numeric ID (1-based array index) for a model slug.
_cc_model_id() {
  local model="$1"
  local idx=1
  for m in "${_cc_models[@]}"; do
    if [[ "$m" == "$model" ]]; then
      echo "$idx"
      return 0
    fi
    ((idx++))
  done
  return 1
}

# ---- Helper: sort models by a given criterion ---------------------------------

# Takes an order_by criterion and sets the global arrays:
#   _cc_sorted_models  — model slugs in sorted order
#   _cc_sorted_scores  — corresponding sort scores
# Requires: order_by (string), has_analysis (int), _cc_models (array)
_cc_sort_models() {
  local order_by="$1"
  local has_analysis="$2"
  local m score field_val cat
  local tmp_src tmp_sorted
  tmp_src=$(mktemp)
  tmp_sorted=$(mktemp)

  for m in "${_cc_models[@]}"; do
    [[ -z "$m" ]] && continue
    score=""

    case "$order_by" in
      agentic|coding|speed)
        case "$order_by" in
          agentic)   field_val=$(_cc_analysis_lookup "$m" '.evaluations.artificial_analysis_intelligence_index') ;;
          coding)    field_val=$(_cc_analysis_lookup "$m" '.evaluations.artificial_analysis_coding_index') ;;
          speed)     field_val=$(_cc_analysis_lookup "$m" '.median_output_tokens_per_second') ;;
        esac
        if (( has_analysis )) && [[ -n "$field_val" ]]; then
          score=$(awk "BEGIN { printf \"%.20f\", -(${field_val:-0}) }" 2>/dev/null || echo "0")
        else
          cat=$(_cc_model_category "$m")
          [[ "$cat" == "$order_by" ]] && score="0" || score="1"
        fi
        ;;
      price)
        field_val=$(_cc_analysis_lookup "$m" '.pricing.price_1m_blended_3_to_1')
        score="${field_val:-999999}"
        ;;
      tokens_per_sec)
        field_val=$(_cc_analysis_lookup "$m" '.median_output_tokens_per_second')
        score=$(awk "BEGIN { printf \"%.20f\", -(${field_val:-0}) }" 2>/dev/null || echo "0")
        ;;
      intelligence)
        field_val=$(_cc_analysis_lookup "$m" '.evaluations.artificial_analysis_intelligence_index')
        score=$(awk "BEGIN { printf \"%.20f\", -(${field_val:-0}) }" 2>/dev/null || echo "0")
        ;;
    esac

    printf '%s\t%s\n' "$score" "$m" >> "$tmp_src"
  done

  # Sort numerically by score and output model names only
  sort -n "$tmp_src" | cut -f2- > "$tmp_sorted"
  cat "$tmp_sorted"
  rm -f "$tmp_src" "$tmp_sorted"
}

# ---- Subcommand: api-key ----------------------------------------------------

_cc_cmd_api_key() {
  local key="$1"

  if [[ -z "$key" ]]; then
    local current
    current=$(_cc_get_config "OPENROUTER-API-KEY")
    if [[ -n "$current" ]]; then
      echo "Current API key: ${current:0:12}...${current: -4}"
    else
      echo "No API key set (Requires OpenRouter API key). Use: cc-router api-key <your-key>"
    fi
    return 0
  fi

  _cc_set_config "OPENROUTER-API-KEY" "$key"
  export OPENROUTER_API_KEY="$key"
  echo "API key saved."
}

# ---- Subcommand: add --------------------------------------------------------

_cc_cmd_add() {
  local new_model=""
  local validate=true
  local dry_run=false
  local note=""
  local is_fav=false
  local tags=()

  # Ensure models file exists and is valid JSON
  _cc_ensure_models_file

  # Parse flags and arguments
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --no-validate)
        validate=false
        ;;
      --dry-run)
        dry_run=true
        ;;
      --favorite|--fav)
        is_fav=true
        ;;
      --note)
        note="${2:-}"
        shift
        ;;
      --tag|--tags)
        tags+=("${2:-}")
        shift
        ;;
      -*)
        echo "Unknown flag: $1"
        return 1
        ;;
      *)
        if [[ -z "$new_model" ]]; then
          new_model="$1"
        fi
        ;;
    esac
    shift
  done

  if [[ -z "$new_model" ]]; then
    echo "Usage: cc-router add <provider/model> [--no-validate] [--dry-run] [--note <text>] [--fav] [--tag <tag>]"
    echo "  Example: cc-router add anthropic/claude-3.7-sonnet"
    echo "           cc-router add anthropic/claude-3.7-sonnet --note \"daily driver\" --fav"
    return 1
  fi

  # Validate model format (must contain provider/model)
  if [[ "$new_model" != */* ]]; then
    echo "Error: Invalid model slug format '$new_model'."
    echo "Model slug must be in 'provider/model' format (e.g. 'anthropic/claude-3.7-sonnet' or 'openrouter/auto')."
    return 1
  fi

  # Read current models and check if already in the list
  _cc_read_models
  for m in "${_cc_models[@]}"; do
    if [[ "$m" == "$new_model" ]]; then
      echo "Model '$new_model' is already in the list."
      return 0
    fi
  done

  # Validate slug against OpenRouter API
  if [[ "$validate" == true ]]; then
    echo "Validating model with OpenRouter..."
    local api_key="${OPENROUTER_API_KEY:-}"
    [[ -z "$api_key" ]] && api_key=$(_cc_get_config "OPENROUTER-API-KEY")
    [[ -z "$api_key" ]] && api_key=$(_cc_get_config "openrouter-api-key")

    local headers=()
    if [[ -n "$api_key" ]]; then
      headers=(-H "Authorization: Bearer $api_key")
    fi

    local response
    response=$(curl -sS --max-time 10 "${headers[@]}" "https://openrouter.ai/api/v1/models" 2>/dev/null)
    local curl_status=$?

    if [[ $curl_status -ne 0 || -z "$response" ]]; then
      echo "Warning: Could not connect to OpenRouter to validate model (network error or timeout)."
      echo "Proceeding with addition. Use --no-validate to suppress this check."
    elif ! echo "$response" | grep -q '^\s*{'; then
      echo "Warning: Unexpected response from OpenRouter API."
      echo "Proceeding with addition."
    else
      # Check if OpenRouter returned an API error
      local api_error
      api_error=$(echo "$response" | jq -r '.error.message // empty' 2>/dev/null)
      if [[ -n "$api_error" ]]; then
        echo "Warning: OpenRouter API error ($api_error)."
        echo "Proceeding with addition."
      else
        # Check if the model ID exists in the catalog
        if ! echo "$response" | jq -e --arg model "$new_model" '.data[] | select(.id == $model)' >/dev/null 2>&1; then
          echo "Error: Model '$new_model' was not found in OpenRouter catalog."
          echo "Please verify the provider and model name."
          echo "To add it anyway without validation, run:"
          echo "  cc-router add \"$new_model\" --no-validate"
          return 1
        fi
      fi
    fi
  fi

  # Add the model to the active profile JSON file preserving schema
  local tags_json="[]"
  if [[ ${#tags[@]} -gt 0 ]]; then
    if command -v jq &>/dev/null; then
      tags_json=$(printf '%s\n' "${tags[@]}" | jq -R . | jq -s . 2>/dev/null || echo '[]')
    fi
  fi

  local pfile
  pfile=$(_cc_get_active_profile_file)
  [[ ! -f "$pfile" ]] && _cc_ensure_default_profile

  if [[ "$dry_run" == true ]]; then
    echo "[DRY-RUN] Model '$new_model' would be added to $pfile:"
    echo "  model:    \"$new_model\""
    echo "  note:     \"$note\""
    echo "  favorite: $is_fav"
    echo "  tags:     $tags_json"
    return 0
  fi

  if command -v jq &>/dev/null; then
    local tmp_file now_iso
    now_iso=$(date -u +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || date +"%Y-%m-%dT%H:%M:%SZ")
    tmp_file=$(mktemp)
    jq --arg model "$new_model" \
       --arg note "$note" \
       --argjson fav "$is_fav" \
       --argjson tags "$tags_json" \
       --arg now "$now_iso" \
       '.models += [{"model": $model, "note": $note, "favorite": $fav, "tags": $tags}] | .updated_at = $now' \
       "$pfile" > "$tmp_file" && mv "$tmp_file" "$pfile"
    rm -f "$tmp_file"
  else
    # Fallback without jq
    echo "Warning: jq is not available. Using basic fallback to save model."
    local models_json
    models_json=$(cat "$pfile" 2>/dev/null || echo '{"models":[]}')
    if [[ "$models_json" =~ \[[[:space:]]*\] ]]; then
      models_json=$(echo "$models_json" | sed 's/\[[[:space:]]*\]/[{"model": "'"$new_model"'", "note": "'"$note"'", "favorite": '"$is_fav"', "tags": []}]/')
    else
      models_json=$(echo "$models_json" | sed 's/\]$/,[{"model": "'"$new_model"'", "note": "'"$note"'", "favorite": '"$is_fav"', "tags": []}]/')
    fi
    echo "$models_json" > "$pfile"
  fi

  echo "Model '$new_model' added successfully."
}

# ---- Subcommand: remove -----------------------------------------------------

_cc_cmd_remove() {
  local dry_run=false
  local targets=()

  for arg in "$@"; do
    if [[ "$arg" == "--dry-run" ]]; then
      dry_run=true
    else
      targets+=("$arg")
    fi
  done

  if [[ ${#targets[@]} -eq 0 ]]; then
    echo "Usage: cc-router rm <model|id> [model|id...] [--dry-run]"
    echo "  Example: cc-router rm openai/gpt-5.6-sol"
    echo "           cc-router rm 2  (stable model ID)"
    echo "           cc-router rm 2 5 7  (multiple IDs)"
    return 1
  fi

  # Read all models into an array first
  _cc_read_models

  # Resolve all targets to model names
  local models_to_remove=()
  local not_found=()
  local idx found

  for target in "${targets[@]}"; do
    if [[ "$target" =~ ^[0-9]+$ ]]; then
      # Numeric ID - resolve from the array (1-indexed for both bash and zsh)
      idx=$target
      if [[ $idx -ge 1 && $idx -le ${#_cc_models[@]} ]]; then
        if [[ -n "$ZSH_VERSION" ]]; then
          models_to_remove+=("${_cc_models[$idx]}")
        else
          models_to_remove+=("${_cc_models[$((idx - 1))]}")
        fi
      else
        not_found+=("$target (ID)")
      fi
    else
      # Model name - check if exists in array
      found=false
      for m in "${_cc_models[@]}"; do
        if [[ "$m" == "$target" ]]; then
          found=true
          break
        fi
      done
      if [[ "$found" == true ]]; then
        models_to_remove+=("$target")
      else
        not_found+=("$target")
      fi
    fi
  done

  # Remove duplicates from models_to_remove
  local unique_models=()
  local seen=()
  for m in "${models_to_remove[@]}"; do
    if [[ ! " ${seen[*]} " =~ " ${m} " ]]; then
      unique_models+=("$m")
      seen+=("$m")
    fi
  done

  local pfile
  pfile=$(_cc_get_active_profile_file)
  [[ ! -f "$pfile" ]] && _cc_ensure_default_profile

  if [[ "$dry_run" == true ]]; then
    if [[ ${#unique_models[@]} -gt 0 ]]; then
      echo "[DRY-RUN] The following model(s) would be removed from $pfile:"
      for target in "${unique_models[@]}"; do
        echo "  - $target"
      done
    fi
    if [[ ${#not_found[@]} -gt 0 ]]; then
      echo "Not found: ${not_found[*]}"
    fi
    return 0
  fi

  # Remove all models at once using jq
  local removed_count=0
  if [[ ${#unique_models[@]} -gt 0 ]]; then
    if command -v jq &>/dev/null; then
      local tmp_file now_iso
      now_iso=$(date -u +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || date +"%Y-%m-%dT%H:%M:%SZ")
      tmp_file=$(mktemp)
      # Build jq filter to remove models
      local jq_filter='del(.models[] | select('
      local first=true
      for model in "${unique_models[@]}"; do
        if [[ "$first" == true ]]; then
          first=false
        else
          jq_filter+=' or '
        fi
        jq_filter+='.model == "'"$model"'"'
      done
      jq_filter+=')) | .updated_at = "'"$now_iso"'"'

      jq "$jq_filter" "$pfile" > "$tmp_file" && mv "$tmp_file" "$pfile"
      rm -f "$tmp_file"
    else
      # Fallback without jq
      local tmp_file
      tmp_file=$(mktemp)
      grep -vxF -f <(printf '%s\n' "${unique_models[@]}") "$pfile" > "$tmp_file" && mv "$tmp_file" "$pfile"
      rm -f "$tmp_file"
    fi

    for target in "${unique_models[@]}"; do
      echo "Model '$target' removed."
      ((removed_count++))
    done
  fi

  if [[ ${#not_found[@]} -gt 0 ]]; then
    echo "Not found: ${not_found[*]}"
  fi

  if [[ $removed_count -eq 0 ]]; then
    return 1
  fi
}

# ---- Subcommand: list -------------------------------------------------------

_cc_cmd_list() {
  local mode="normal"  # normal, verbose, raw
  local order_by=""    # agentic, coding, speed, price, tokens_per_sec, intelligence
  local has_analysis=0
  local idx m provider cat price tps intel coding_idx math_idx
  local score field_val id_label note
  local price_in price_out ttft tfa
  local mmlu gpqa hle lcb scicode math500 aime aime25
  local ifbench lcr tb_hard tb_v2 tau2 tau_bank
  typeset -a display_models

  # Parse flags
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --verbose|-v)  mode="verbose" ;;
      --raw|-r)      mode="raw" ;;
      --compact|-c)  mode="compact" ;;
      --order-by-agentic)       order_by="agentic" ;;
      --order-by-coding)        order_by="coding" ;;
      --order-by-speed)         order_by="speed" ;;
      --order-by-price)         order_by="price" ;;
      --order-by-tokens-per-sec) order_by="tokens_per_sec" ;;
      --order-by-intelligence)  order_by="intelligence" ;;
      *)  echo "Unknown flag: $1"; return 1 ;;
    esac
    shift
  done

  _cc_read_models

  if [[ ${#_cc_models[@]} -eq 0 ]]; then
    echo "The model list is empty. Add one with: cc-router add \"provider/model\""
    return 0
  fi

  # Try to fetch analysis data (silent — works if key is configured)
  if _cc_analysis_fetch 2>/dev/null; then
    has_analysis=1
  fi

  if [[ "$order_by" == "price" || "$order_by" == "tokens_per_sec" || "$order_by" == "intelligence" ]] && (( ! has_analysis )); then
    echo "Warning: Sorting by '$order_by' requires ArtificialAnalysis API key."
    echo "Set it with: cc-router analysis-key <your-key>"
    echo ""
  fi

  local pfile
  pfile=$(_cc_get_active_profile_file)
  [[ ! -f "$pfile" ]] && _cc_ensure_default_profile

  case "$mode" in
    raw)
      cat "$pfile"
      return 0
      ;;

    compact)
      # Compact mode: one line per model (ID + name only)
      idx=1
      echo "====================================================================="
      printf "%-5s %-35s %s\n" "ID" "MODEL" "NOTE"
      echo "---------------------------------------------------------------------"
      for m in "${_cc_models[@]}"; do
        [[ -z "$m" ]] && continue
        id_label=$(_cc_model_id "$m")

        # Show note if exists - read from active profile JSON
        note=""
        if command -v jq &>/dev/null; then
          note=$(jq -r --argjson idx "$((idx - 1))" '.models[$idx].note // ""' "$pfile" 2>/dev/null)
        fi
        if [[ -n "$note" ]]; then
          printf "%-5s %-32s  # %s\n" "$id_label" "$m" "$note"
        else
          printf "%-5s %s\n" "$id_label" "$m"
        fi
        ((idx++))
      done
      return 0
      ;;

    verbose)
      echo "Saved models ($pfile):"
      echo ""

      # If order_by is set, sort models first; otherwise use original order
      if [[ -n "$order_by" ]]; then
        _cc_sort_models "$order_by" "$has_analysis" > /tmp/cc-router-sorted.$$
        display_models=()
        while IFS= read -r line; do
          display_models+=("$line")
        done < /tmp/cc-router-sorted.$$
        rm -f /tmp/cc-router-sorted.$$
      else
        display_models=("${_cc_models[@]}")
      fi

      idx=1
      for m in "${display_models[@]}"; do
        [[ -z "$m" ]] && continue
        provider="${m%%/*}"
        id_label=$(_cc_model_id "$m")

        # Look up all available analysis fields
        price=$(_cc_analysis_lookup "$m" '.pricing.price_1m_blended_3_to_1')
        price_in=$(_cc_analysis_lookup "$m" '.pricing.price_1m_input_tokens')
        price_out=$(_cc_analysis_lookup "$m" '.pricing.price_1m_output_tokens')
        tps=$(_cc_analysis_lookup "$m" '.median_output_tokens_per_second')
        ttft=$(_cc_analysis_lookup "$m" '.median_time_to_first_token_seconds')
        tfa=$(_cc_analysis_lookup "$m" '.median_time_to_first_answer_token')
        intel=$(_cc_analysis_lookup "$m" '.evaluations.artificial_analysis_intelligence_index')
        coding_idx=$(_cc_analysis_lookup "$m" '.evaluations.artificial_analysis_coding_index')
        math_idx=$(_cc_analysis_lookup "$m" '.evaluations.artificial_analysis_math_index')
        mmlu=$(_cc_analysis_lookup "$m" '.evaluations.mmlu_pro')
        gpqa=$(_cc_analysis_lookup "$m" '.evaluations.gpqa')
        hle=$(_cc_analysis_lookup "$m" '.evaluations.hle')
        lcb=$(_cc_analysis_lookup "$m" '.evaluations.livecodebench')
        scicode=$(_cc_analysis_lookup "$m" '.evaluations.scicode')
        math500=$(_cc_analysis_lookup "$m" '.evaluations.math_500')
        aime=$(_cc_analysis_lookup "$m" '.evaluations.aime')
        aime25=$(_cc_analysis_lookup "$m" '.evaluations.aime_25')
        ifbench=$(_cc_analysis_lookup "$m" '.evaluations.ifbench')
        lcr=$(_cc_analysis_lookup "$m" '.evaluations.lcr')
        tb_hard=$(_cc_analysis_lookup "$m" '.evaluations.terminalbench_hard')
        tb_v2=$(_cc_analysis_lookup "$m" '.evaluations.terminalbench_v2_1')
        tau2=$(_cc_analysis_lookup "$m" '.evaluations.tau2')
        tau_bank=$(_cc_analysis_lookup "$m" '.evaluations.tau_banking')

        # Print model as YAML-ish indented block
        echo "  - model: ${m#*/}"
        echo "    provider: $provider"
        echo "    id: $id_label"

        if (( has_analysis )) && [[ -n "$price" ]]; then
          [[ -z "$price_in" ]] && price_in="-"
          [[ -z "$price_out" ]] && price_out="-"
          [[ -z "$tps" ]] && tps="-"
          [[ -z "$ttft" ]] && ttft="-"
          [[ -z "$tfa" ]] && tfa="-"
          [[ -z "$intel" ]] && intel="-"
          [[ -z "$coding_idx" ]] && coding_idx="-"
          [[ -z "$math_idx" ]] && math_idx="-"
          [[ -z "$mmlu" ]] && mmlu="-"
          [[ -z "$gpqa" ]] && gpqa="-"
          [[ -z "$hle" ]] && hle="-"
          [[ -z "$lcb" ]] && lcb="-"
          [[ -z "$scicode" ]] && scicode="-"
          [[ -z "$math500" ]] && math500="-"
          [[ -z "$aime" ]] && aime="-"
          [[ -z "$aime25" ]] && aime25="-"
          [[ -z "$ifbench" ]] && ifbench="-"
          [[ -z "$lcr" ]] && lcr="-"
          [[ -z "$tb_hard" ]] && tb_hard="-"
          [[ -z "$tb_v2" ]] && tb_v2="-"
          [[ -z "$tau2" ]] && tau2="-"
          [[ -z "$tau_bank" ]] && tau_bank="-"

          echo "    pricing:"
          echo "      input_price_1m: \$$price_in"
          echo "      blended_price_1m: \$$price"
          echo "      output_price_1m: \$$price_out"
          echo "    performance:"
          echo "      tokens_per_second: $tps"
          echo "      ttft_seconds: $ttft"
          echo "      tfa_seconds: $tfa"
          echo "    evaluations:"
          echo "      intelligence_index: $intel"
          echo "      coding_index: $coding_idx"
          echo "      math_index: $math_idx"
          echo "      mmlu_pro: $mmlu"
          echo "      gpqa: $gpqa"
          echo "      hle: $hle"
          echo "      livecodebench: $lcb"
          echo "      scicode: $scicode"
          echo "      math_500: $math500"
          echo "      aime: $aime"
          echo "      aime_2025: $aime25"
          echo "      ifbench: $ifbench"
          echo "      lcr: $lcr"
          echo "      terminalbench_hard: $tb_hard"
          echo "      terminalbench_v2_1: $tb_v2"
          echo "      tau_2: $tau2"
          echo "      tau_banking: $tau_bank"
        fi

        # Show note if exists
        note=""
        if command -v jq &>/dev/null; then
          note=$(jq -r --argjson idx "$((idx - 1))" '.models[$idx].note // ""' "$pfile" 2>/dev/null)
        fi
        if [[ -n "$note" ]]; then
          echo "    note: $note"
        fi

        echo ""
        ((idx++))
      done
      ;;

    normal)
      echo "Saved models ($pfile):"
      if (( has_analysis )); then
        echo "====================================================================================================="
        printf "%-4s %-24s %-12s %-10s %-10s %-10s %-12s %s\n" \
          "ID" "MODEL" "PROVIDER" "PRICE/M" "TOK/S" "INTEL" "CODING" "NOTE"
        echo "-----------------------------------------------------------------------------------------------------"

        # If order_by is set, sort the models first
        if [[ -n "$order_by" ]]; then
          _cc_sort_models "$order_by" "$has_analysis" > /tmp/cc-router-sorted.$$
          display_models=()
          while IFS= read -r line; do
            display_models+=("$line")
          done < /tmp/cc-router-sorted.$$
          rm -f /tmp/cc-router-sorted.$$
        else
          display_models=("${_cc_models[@]}")
        fi

        idx=1
        for m in "${display_models[@]}"; do
          [[ -z "$m" ]] && continue
          provider="${m%%/*}"
          price=$(_cc_analysis_lookup "$m" '.pricing.price_1m_blended_3_to_1')
          tps=$(_cc_analysis_lookup "$m" '.median_output_tokens_per_second')
          intel=$(_cc_analysis_lookup "$m" '.evaluations.artificial_analysis_intelligence_index')
          coding_idx=$(_cc_analysis_lookup "$m" '.evaluations.artificial_analysis_coding_index')
          id_label=$(_cc_model_id "$m")
          [[ -z "$price" ]] && price="—"
          [[ -z "$tps" ]] && tps="—"
          [[ -z "$intel" ]] && intel="—"
          [[ -z "$coding_idx" ]] && coding_idx="—"

          # Show note if exists - read from active profile JSON
          note=""
          if command -v jq &>/dev/null; then
            note=$(jq -r --argjson idx "$((idx - 1))" '.models[$idx].note // ""' "$pfile" 2>/dev/null)
          fi
          if [[ -n "$note" ]]; then
            printf "%-4s %-24s %-12s %-10s %-10s %-10s %-12s # %s\n" \
              "$id_label" "${m#*/}" "$provider" "$price" "$tps" "$intel" "$coding_idx" "$note"
          else
            printf "%-4s %-24s %-12s %-10s %-10s %-10s %-10s\n" \
              "$id_label" "${m#*/}" "$provider" "$price" "$tps" "$intel" "$coding_idx"
          fi
          ((idx++))
        done
      else
        echo "====================================================================================================="
        printf "%-10s %-40s %-15s %-10s %-10s\n" "ID" "MODEL" "PROVIDER" "CATEGORY" "COMMENTS"
        echo "-----------------------------------------------------------------------------------------------------"

        idx=1
        for m in "${_cc_models[@]}"; do
          [[ -z "$m" ]] && continue
          provider="${m%%/*}"
          cat=$(_cc_model_category "$m")
          id_label=$(_cc_model_id "$m")

          # Show note if exists - read from active profile JSON
          note=""
          if command -v jq &>/dev/null; then
            note=$(jq -r --argjson idx "$((idx - 1))" '.models[$idx].note // ""' "$pfile" 2>/dev/null)
          fi
          if [[ -n "$note" ]]; then
            printf "%-10s %-40s %-15s %-10s  %s\n" "$id_label" "${m#*/}" "$provider" "$cat" "$note"
          else
            printf "%-10s %-40s %-15s %-10s\n" "$id_label" "${m#*/}" "$provider" "$cat"
          fi
          ((idx++))
        done
      fi
      ;;
  esac
}

# ---- Subcommand: default ------------------------------------------------

_cc_cmd_default() {
  local category="global"
  local model=""
  local dir_mode=false
  local dry_run=false

  # Parse flags
  while [[ $# -gt 0 ]]; do
    # Skip empty arguments
    [[ -z "$1" ]] && { shift; continue; }

    case "$1" in
      --opus)     category="opus" ;;
      --sonnet)   category="sonnet" ;;
      --haiku)    category="haiku" ;;
      --subagent) category="subagent" ;;
      --fast)     category="fast" ;;
      --dir)      dir_mode=true ;;
      --dry-run)  dry_run=true ;;
      *)
        # If it looks like a model (contains /), treat it as the model value
        if [[ "$1" =~ / ]]; then
          model="$1"
        else
          echo "Unknown flag: $1"
          return 1
        fi
        ;;
    esac
    shift
  done

  # If no model provided, show current defaults
  if [[ -z "$model" ]]; then
    echo "Current defaults:"
    _cc_read_defaults
    echo "  global:   $_cc_defaults_global"
    echo "  opus:     $_cc_defaults_opus"
    echo "  sonnet:   $_cc_defaults_sonnet"
    echo "  haiku:    $_cc_defaults_haiku"
    echo "  subagent: $_cc_defaults_subagent"
    echo "  fast:     $_cc_defaults_fast"
    if [[ -f "$PWD/.cc-router" ]]; then
      echo "  directory: $(cat "$PWD/.cc-router")"
    fi
    echo ""
    echo "Usage: cc-router default [--opus|--sonnet|--haiku|--subagent|--fast|--dir] [--dry-run] <provider/model>"
    return 0
  fi

  # Validate model exists in the list
  local pfile
  pfile=$(_cc_get_active_profile_file)
  if ! (command -v jq &>/dev/null && jq -e --arg model "$model" '.models[] | select(.model == $model)' "$pfile" >/dev/null 2>&1); then
    echo "Warning: '$model' is not in the model list. Add it first with: cc-router add \"$model\""
  fi

  if [[ "$dry_run" == true ]]; then
    if [[ "$dir_mode" == true ]]; then
      echo "[DRY-RUN] Directory default ($PWD/.cc-router) would be set to: $model"
    else
      echo "[DRY-RUN] Default for '$category' in $pfile would be set to: $model"
    fi
    return 0
  fi

  if [[ "$dir_mode" == true ]]; then
    # Write to .cc-router file in current directory
    echo "$model" > "$PWD/.cc-router"
    echo "Directory default set to: $model (saved in $PWD/.cc-router)"
  else
    _cc_set_default "$category" "$model"
    echo "Default for '$category' set to: $model"
  fi
}

# ---- Subcommand: max-output -------------------------------------------------

_cc_cmd_max_output() {
  local tokens="$1"

  if [[ -z "$tokens" ]]; then
    local current
    current=$(_cc_get_config "MAX-OUTPUT-TOKENS")
    if [[ -n "$current" ]]; then
      echo "Current max output tokens: $current"
    else
      echo "No max output set (Claude default applies)."
    fi
    return 0
  fi

  if [[ ! "$tokens" =~ ^[0-9]+$ ]]; then
    echo "Error: max-output must be a number (e.g., 32000)."
    return 1
  fi

  # If analysis data is available, check against the default model's limits
  if _cc_analysis_fetch 2>/dev/null; then
    local default_model
    default_model=$(_cc_get_default "global")
    if [[ -n "$default_model" ]]; then
      local max_out
      max_out=$(_cc_analysis_lookup "$default_model" '.context_window // .max_output_tokens // empty')
      if [[ -n "$max_out" ]] && (( tokens > max_out )); then
        echo "Warning: $tokens tokens exceeds $default_model's max output ($max_out)."
        echo "Set anyway? (y/N): "
        read -r confirm
        [[ "$confirm" != "y" && "$confirm" != "Y" ]] && return 1
      fi
    fi
  fi

  _cc_set_config "MAX-OUTPUT-TOKENS" "$tokens"
  echo "Max output tokens set to: $tokens"
}

# ---- Subcommand: models ----------------------------------------------------

# List the latest models per provider from the Artificial Analysis API.
# Outputs YAML-like format grouped by provider.
# Usage: cc-router models [-c <number>] [--add <number>]
_cc_cmd_models() {
  local count=3
  local show_all=0
  local add_model=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      -c) count="$2"; shift 2 ;;
      --all) show_all=1; shift ;;
      --add|-a) add_model="$2"; shift 2 ;;
      *) echo "Unknown flag: $1"; return 1 ;;
    esac
  done

  if ! _cc_analysis_fetch 2>/dev/null; then
    echo "Error: Requires ArtificialAnalysis API key."
    echo "Set it first with: cc-router analysis-key <your-key>"
    return 1
  fi

  if [[ -z "${_cc_analysis_json:-}" ]]; then
    echo "Error: no analysis data available."
    return 1
  fi

  local tmp_output
  tmp_output=$(mktemp)

  # Build jq filter for provider selection
  local prov_filter
  if (( show_all )); then
    prov_filter='true'
  else
    prov_filter='IN("anthropic","openai","google","deepseek","kimi","alibaba")'
  fi

  echo "$_cc_analysis_json" | jq -r --argjson count "$count" '
    [.data[] | select(.release_date != null)]
    | group_by(.model_creator.slug)
    | sort_by(.[0].model_creator.name)
    | .[]
    | sort_by(.release_date)
    | unique_by(.slug | gsub("-high$|-low$|-medium$|-xhigh$|-thinking$|-non-reasoning$|-adaptive$";""))
    | reverse[:($count)]
    | select(.[0].model_creator.slug | '"$prov_filter"')
    | .[0].model_creator.name as $provider
    | "PROVIDER:" + $provider,
      (.[] | "MODEL:" + (.slug | gsub("-high$|-low$|-medium$|-xhigh$|-thinking$|-non-reasoning$|-adaptive$";"")))
  ' 2>/dev/null > "$tmp_output"

  local current_provider=""
  local raw_slug clean prev_clean=""
  local model_index=0
  local models_list=()
  local full_slug=""
  
  while IFS= read -r line; do
    case "$line" in
      PROVIDER:*)
        current_provider="${line#PROVIDER:}"
        prev_clean=""
        echo ""
        echo "$current_provider:"
        ;;
      MODEL:*)
        raw_slug="${line#MODEL:}"
        # Restore dots in version numbers (e.g. "gpt-5-6-luna" → "gpt-5.6-luna")
        clean=$(echo "$raw_slug" | sed 's/\([0-9]\)-\([0-9]\)/\1.\2/g')
        # Skip if this is the same as the previous cleaned name (shouldn't happen now, but safety)
        [[ "$clean" == "$prev_clean" ]] && continue
        ((model_index++))
        models_list+=("$clean")
        if [[ -n "$add_model" && "$add_model" == "$model_index" ]]; then
          # Add this model to the saved list using proper add command
          full_slug="$(echo "$current_provider" | tr '[:upper:]' '[:lower:]' | sed 's/ /-/g')/$clean"
          _cc_cmd_add "$full_slug"
        else
          echo "    $model_index) $clean"
        fi
        prev_clean="$clean"
        ;;
    esac
  done < "$tmp_output"

  rm -f "$tmp_output"
}

# ---- Subcommand: compare ----------------------------------------------------

_cc_cmd_compare() {
  local model1="$1"
  local model2="$2"
  local field="" jq_filter="" label="" val1="" val2=""

  if [[ -z "$model1" || -z "$model2" ]]; then
    echo "Usage: cc-router compare <model1> <model2>"
    echo "Example: cc-router compare anthropic/claude-opus-5 openai/gpt-5.6-sol"
    return 1
  fi

  if ! _cc_analysis_fetch 2>/dev/null; then
    echo "Error: Requires ArtificialAnalysis API key."
    echo "Set it first with: cc-router analysis-key <your-key>"
    return 1
  fi

  if [[ -z "${_cc_analysis_json:-}" ]]; then
    echo "Error: no analysis data available."
    return 1
  fi

  echo "Comparing: $model1 vs $model2"
  echo ""

  local fields=(
    "pricing.price_1m_blended_3_to_1:Price/M (blended)"
    "pricing.price_1m_input_tokens:Price/M (input)"
    "pricing.price_1m_output_tokens:Price/M (output)"
    "median_output_tokens_per_second:Tokens/sec"
    "median_time_to_first_token_seconds:TTFT (sec)"
    "evaluations.artificial_analysis_intelligence_index:Intelligence Index"
    "evaluations.artificial_analysis_coding_index:Coding Index"
    "evaluations.artificial_analysis_math_index:Math Index"
    "evaluations.mmlu_pro:MMLU Pro"
    "evaluations.gpqa:GPQA"
    "evaluations.hle:HLE"
    "evaluations.livecodebench:LiveCodeBench"
    "evaluations.scicode:SciCode"
    "evaluations.math_500:Math 500"
    "evaluations.aime:AIME"
    "evaluations.aime_25:AIME 2025"
    "evaluations.ifbench:IFBench"
    "evaluations.lcr:LCR"
    "evaluations.terminalbench_hard:TerminalBench Hard"
    "evaluations.terminalbench_v2_1:TerminalBench v2.1"
    "evaluations.tau2:TAU 2"
    "evaluations.tau_banking:TAU Banking"
  )

  printf "%-35s %-20s %-20s\n" "METRIC" "$model1" "$model2"
  printf "%-35s %-20s %-20s\n" "------" "------" "------"

  for field in "${fields[@]}"; do
    jq_filter="${field%%:*}"
    label="${field##*:}"
    val1=$(_cc_analysis_lookup "$model1" "$jq_filter")
    val2=$(_cc_analysis_lookup "$model2" "$jq_filter")
    [[ -z "$val1" ]] && val1="—"
    [[ -z "$val2" ]] && val2="—"
    printf "%-35s %-20s %-20s\n" "$label" "$val1" "$val2"
  done
}

# ---- Subcommand: cost -------------------------------------------------------

_cc_cmd_cost() {
  local tokens=""
  local model=""
  local price_in="" price_out=""
  local input_tokens=0 output_tokens=0
  local input_cost="" output_cost="" total_model_cost=""
  local total_input=0 total_output=0 total_cost=0

  # Parse flags
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --tokens|-t) tokens="$2"; shift 2 ;;
      *) echo "Unknown flag: $1"; return 1 ;;
    esac
  done

  if [[ -z "$tokens" ]]; then
    echo "Usage: cc-router cost --tokens <number>"
    echo "Example: cc-router cost --tokens 50000"
    return 1
  fi

  if [[ ! "$tokens" =~ ^[0-9]+$ ]]; then
    echo "Error: tokens must be a number."
    return 1
  fi

  if ! _cc_analysis_fetch 2>/dev/null; then
    echo "Error: Requires ArtificialAnalysis API key."
    echo "Set it first with: cc-router analysis-key <your-key>"
    return 1
  fi

  if [[ -z "${_cc_analysis_json:-}" ]]; then
    echo "Error: no analysis data available."
    return 1
  fi

  _cc_read_models

  if [[ ${#_cc_models[@]} -eq 0 ]]; then
    echo "The model list is empty. Add one with: cc-router add \"provider/model\""
    return 0
  fi

  echo "Estimated cost for $tokens tokens (input + output, 3:1 ratio):"
  echo ""

  printf "%-40s %-15s %-15s %-15s\n" "MODEL" "INPUT COST" "OUTPUT COST" "TOTAL COST"
  printf "%-40s %-15s %-15s %-15s\n" "-----" "----------" "-----------" "----------"

  for model in "${_cc_models[@]}"; do
    [[ -z "$model" ]] && continue

    price_in=$(_cc_analysis_lookup "$model" '.pricing.price_1m_input_tokens')
    price_out=$(_cc_analysis_lookup "$model" '.pricing.price_1m_output_tokens')

    if [[ -z "$price_in" || -z "$price_out" ]]; then
      printf "%-40s %-15s %-15s %-15s\n" "${model#*/}" "—" "—" "—"
      continue
    fi

    # Calculate costs: 75% input, 25% output (3:1 ratio)
    input_tokens=$(( tokens * 3 / 4 ))
    output_tokens=$(( tokens / 4 ))

    input_cost=$(awk "BEGIN { printf \"%.4f\", $input_tokens * $price_in / 1000000 }")
    output_cost=$(awk "BEGIN { printf \"%.4f\", $output_tokens * $price_out / 1000000 }")
    total_model_cost=$(awk "BEGIN { printf \"%.4f\", $input_cost + $output_cost }")

    printf "%-40s \$%-14s \$%-14s \$%-14s\n" "${model#*/}" "$input_cost" "$output_cost" "$total_model_cost"
  done
}

# ---- Subcommand: history ----------------------------------------------------

_cc_cmd_history() {
  local limit=20
  local show_all=false

  # Parse flags
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -n|--limit) limit="$2"; shift 2 ;;
      --all) show_all=true; shift ;;
      *) echo "Unknown flag: $1"; return 1 ;;
    esac
  done

  if [[ ! -f "$CC_HISTORY_FILE" ]]; then
    echo "No history file found at $CC_HISTORY_FILE"
    return 0
  fi

  echo "========================================================================================"
  echo "      Datetime      |          Model           |                 Script"
  echo "----------------------------------------------------------------------------------------"

  if command -v jq &>/dev/null; then
    if [[ "$show_all" == true ]]; then
      jq -r '.[] | "\(.timestamp) | \(.model) | \(.cwd)"' "$CC_HISTORY_FILE" 2>/dev/null || cat "$CC_HISTORY_FILE"
    else
      # Use jq to get the last N entries
      jq -r '. | reverse | .[:'$limit'] | reverse | .[] | "\(.timestamp) | \(.model) | \(.cwd)"' "$CC_HISTORY_FILE" 2>/dev/null || cat "$CC_HISTORY_FILE" | tail -n "$limit"
    fi
  else
    # Fallback to plain text
    if [[ "$show_all" == true ]]; then
      cat "$CC_HISTORY_FILE"
    else
      tail -n "$limit" "$CC_HISTORY_FILE"
    fi
  fi
}

# ---- Subcommand: note -------------------------------------------------------

# Manage notes for models. Notes are stored in the models.json file.
# Usage: cc-router note [list|add|remove] [id] [note text]
_cc_cmd_note() {
  local action="add"
  local model_id=""
  local note_text=""

  # Parse arguments
  while [[ $# -gt 0 ]]; do
    case "$1" in
      list|add|remove|rm|delete)
        action="$1"
        shift
        ;;
      *)
        if [[ -z "$model_id" && "$1" =~ ^[0-9]+$ ]]; then
          model_id="$1"
        elif [[ -z "$note_text" ]]; then
          note_text="$1"
        else
          note_text="$note_text $1"
        fi
        shift
        ;;
    esac
  done

  if [[ -z "$model_id" && -z "$note_text" ]]; then
    action="list"
  fi

  # Ensure models file exists
  _cc_ensure_models_file

  case "$action" in
    list)
      _cc_read_models
      if [[ ${#_cc_models[@]} -eq 0 ]]; then
        echo "The model list is empty. Add one with: cc-router add \"provider/model\""
        return 0
      fi

      local pfile
      pfile=$(_cc_get_active_profile_file)
      [[ ! -f "$pfile" ]] && _cc_ensure_default_profile

      echo "Model notes:"
      echo "----------------------------------------"
      local idx=1
      local note=""
      for model in "${_cc_models[@]}"; do
        [[ -z "$model" ]] && continue
        note=""
        if command -v jq &>/dev/null; then
          note=$(jq -r --argjson idx "$((idx - 1))" '.models[$idx].note // ""' "$pfile" 2>/dev/null)
        fi
        if [[ -n "$note" ]]; then
          printf "  %d) %s\n      Note: %s\n" "$idx" "$model" "$note"
        else
          printf "  %d) %s\n      (no note)\n" "$idx" "$model"
        fi
        ((idx++))
      done
      ;;

    add)
      if [[ -z "$model_id" ]]; then
        echo "Usage: cc-router note add <id> <note text>"
        echo "Example: cc-router note add 3 \"good for TypeScript refactoring\""
        return 1
      fi

      if [[ -z "$note_text" ]]; then
        echo "Usage: cc-router note add <id> <note text>"
        return 1
      fi

      _cc_read_models
      if [[ $model_id -lt 1 || $model_id -gt ${#_cc_models[@]} ]]; then
        echo "Invalid model ID: $model_id"
        return 1
      fi

      local pfile
      pfile=$(_cc_get_active_profile_file)
      [[ ! -f "$pfile" ]] && _cc_ensure_default_profile

      # Update note in JSON file
      if command -v jq &>/dev/null; then
        local tmp_file now_iso
        now_iso=$(date -u +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || date +"%Y-%m-%dT%H:%M:%SZ")
        tmp_file=$(mktemp)
        jq --argjson idx "$((model_id - 1))" --arg note "$note_text" --arg now "$now_iso" '
          .models[$idx].note = $note | .updated_at = $now
        ' "$pfile" > "$tmp_file" && mv "$tmp_file" "$pfile"
      else
        echo "Error: jq is required for JSON manipulation. Please install jq."
        return 1
      fi

      echo "Note added for model $model_id (${_cc_models[$((model_id - 1))]}): $note_text"
      ;;

    remove|rm|delete)
      if [[ -z "$model_id" ]]; then
        echo "Usage: cc-router note remove <id>"
        return 1
      fi

      _cc_read_models
      if [[ $model_id -lt 1 || $model_id -gt ${#_cc_models[@]} ]]; then
        echo "Invalid model ID: $model_id"
        return 1
      fi

      local pfile
      pfile=$(_cc_get_active_profile_file)
      [[ ! -f "$pfile" ]] && _cc_ensure_default_profile

      # Clear note in JSON file
      if command -v jq &>/dev/null; then
        local tmp_file now_iso
        now_iso=$(date -u +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || date +"%Y-%m-%dT%H:%M:%SZ")
        tmp_file=$(mktemp)
        jq --argjson idx "$((model_id - 1))" --arg now "$now_iso" '
          .models[$idx].note = "" | .updated_at = $now
        ' "$pfile" > "$tmp_file" && mv "$tmp_file" "$pfile"
      else
        echo "Error: jq is required for JSON manipulation. Please install jq."
        return 1
      fi

      echo "Note removed for model '${_cc_models[$((model_id - 1))]}'"
      ;;

    *)
      echo "Usage: cc-router note [list|add|remove] [id] [note text]"
      echo "  cc-router note list                    # List all notes"
      echo "  cc-router note add 3 \"good for TS\"     # Add note to model ID 3"
      echo "  cc-router note remove 3                # Remove note from model ID 3"
      return 1
      ;;
  esac
}

# ---- Subcommand: fav --------------------------------------------------------

# Manage favorite models. Favorites are stored in the models.json file.
# Usage: cc-router fav [list|add|remove|toggle] [id|provider/model]
_cc_cmd_fav() {
  local action="list"
  local model_spec=""

  # Parse arguments
  while [[ $# -gt 0 ]]; do
    case "$1" in
      list|add|remove|rm|delete|toggle)
        action="$1"
        shift
        ;;
      *)
        if [[ -z "$model_spec" ]]; then
          model_spec="$1"
        fi
        shift
        ;;
    esac
  done

  # If no model_spec and not explicitly list, default to list
  if [[ -z "$model_spec" && "$action" == "list" ]]; then
    # Show list
    _cc_read_models
    if [[ ${#_cc_models[@]} -eq 0 ]]; then
      echo "The model list is empty. Add one with: cc-router add \"provider/model\""
      return 0
    fi

    local pfile
    pfile=$(_cc_get_active_profile_file)

    echo "Favorite models:"
    echo "----------------------------------------"
    local idx=1
    local has_favorites=0
    local favorite="" note=""
    for model in "${_cc_models[@]}"; do
      [[ -z "$model" ]] && continue
      favorite=""
      note=""
      if command -v jq &>/dev/null && [[ -f "$pfile" ]]; then
        favorite=$(jq -r --argjson idx "$((idx - 1))" '.models[$idx].favorite // false' "$pfile" 2>/dev/null)
      fi
      if [[ "$favorite" == "true" ]]; then
        has_favorites=1
        if command -v jq &>/dev/null && [[ -f "$pfile" ]]; then
          note=$(jq -r --argjson idx "$((idx - 1))" '.models[$idx].note // ""' "$pfile" 2>/dev/null)
        fi
        if [[ -n "$note" ]]; then
          printf "  %d) %s  # %s\n" "$idx" "$model" "$note"
        else
          printf "  %d) %s\n" "$idx" "$model"
        fi
      fi
      ((idx++))
    done
    if [[ $has_favorites -eq 0 ]]; then
      echo "  (none)"
    fi
    return 0
  fi

  # If model_spec is provided without action, default to add
  if [[ -n "$model_spec" && "$action" == "list" ]]; then
    action="add"
  fi

  # Ensure profiles exist
  _cc_ensure_default_profile

  # Resolve model_spec to model_id (number) or model name
  local model_id=""
  local model_name=""

  if [[ -n "$model_spec" ]]; then
    if [[ "$model_spec" =~ ^[0-9]+$ ]]; then
      # It's a numeric ID
      model_id="$model_spec"
    else
      # It's a provider/model name - find its ID
      _cc_read_models
      local idx=1
      for model in "${_cc_models[@]}"; do
        if [[ "$model" == "$model_spec" ]]; then
          model_id="$idx"
          model_name="$model"
          break
        fi
        ((idx++))
      done
      if [[ -z "$model_id" ]]; then
        echo "Model '$model_spec' not found in the list. Add it first with: cc-router add \"$model_spec\""
        return 1
      fi
    fi
  fi

  local pfile
  pfile=$(_cc_get_active_profile_file)

  case "$action" in
    add)
      if [[ -z "$model_id" ]]; then
        echo "Usage: cc-router fav <id|provider/model>"
        return 1
      fi

      _cc_read_models
      if [[ $model_id -lt 1 || $model_id -gt ${#_cc_models[@]} ]]; then
        echo "Invalid model ID: $model_id"
        return 1
      fi

      # Update favorite in JSON file
      if command -v jq &>/dev/null; then
        local tmp_file
        tmp_file=$(mktemp)
        jq --argjson idx "$((model_id - 1))" '.models[$idx].favorite = true' "$pfile" > "$tmp_file" && mv "$tmp_file" "$pfile"
      else
        echo "Error: jq is required for JSON manipulation. Please install jq."
        return 1
      fi

      model_name="${_cc_models[$((model_id - 1))]}"
      echo "Model '$model_name' added to favorites"
      ;;

    toggle)
      if [[ -z "$model_id" ]]; then
        echo "Usage: cc-router fav toggle <id|provider/model>"
        return 1
      fi

      _cc_read_models
      if [[ $model_id -lt 1 || $model_id -gt ${#_cc_models[@]} ]]; then
        echo "Invalid model ID: $model_id"
        return 1
      fi

      # Toggle favorite in JSON file
      if command -v jq &>/dev/null; then
        local tmp_file
        tmp_file=$(mktemp)
        jq --argjson idx "$((model_id - 1))" '.models[$idx].favorite = (.models[$idx].favorite | not)' "$pfile" > "$tmp_file" && mv "$tmp_file" "$pfile"
      else
        echo "Error: jq is required for JSON manipulation. Please install jq."
        return 1
      fi

      model_name="${_cc_models[$((model_id - 1))]}"
      local new_fav=$(jq -r --argjson idx "$((model_id - 1))" '.models[$idx].favorite' "$pfile" 2>/dev/null)
      if [[ "$new_fav" == "true" ]]; then
        echo "Model '$model_name' added to favorites"
      else
        echo "Model '$model_name' removed from favorites"
      fi
      ;;

    remove|rm|delete)
      if [[ -z "$model_id" ]]; then
        echo "Usage: cc-router fav remove <id|provider/model>"
        return 1
      fi

      _cc_read_models
      if [[ $model_id -lt 1 || $model_id -gt ${#_cc_models[@]} ]]; then
        echo "Invalid model ID: $model_id"
        return 1
      fi

      # Clear favorite in JSON file
      if command -v jq &>/dev/null; then
        local tmp_file
        tmp_file=$(mktemp)
        jq --argjson idx "$((model_id - 1))" '.models[$idx].favorite = false' "$pfile" > "$tmp_file" && mv "$tmp_file" "$pfile"
      else
        echo "Error: jq is required for JSON manipulation. Please install jq."
        return 1
      fi

      model_name="${_cc_models[$((model_id - 1))]}"
      echo "Model '$model_name' removed from favorites"
      ;;

    *)
      echo "Usage: cc-router fav [list|add|remove|toggle] [id|provider/model]"
      echo "  cc-router fav                              # List all favorites"
      echo "  cc-router fav <id|provider/model>          # Add model to favorites"
      echo "  cc-router fav add 3                        # Add model ID 3 to favorites"
      echo "  cc-router fav remove 3                     # Remove model ID 3 from favorites"
      echo "  cc-router fav toggle 3                     # Toggle favorite status"
      return 1
      ;;
  esac
}

# ---- Subcommand: tag --------------------------------------------------------

# Manage tags for models. Tags are stored in the active profile file.
# Usage: cc-router tag [list|add|remove] [id|provider/model] [tag...]
_cc_cmd_tag() {
  local action="list"
  local model_id=""
  local tags=()

  # If no arguments, default to list
  if [[ $# -eq 0 ]]; then
    action="list"
  else
    # Check if first argument is a subcommand
    case "$1" in
      list|add|remove|rm|delete)
        action="$1"
        shift
        ;;
      *)
        # If first arg looks like a model ID or provider/model, default to "add"
        # but only if there's at least a second argument (the tag)
        if [[ $# -ge 2 ]]; then
          action="add"
        else
          # Only one arg and it's not a subcommand - could be list with model filter, but we'll treat as list
          action="list"
        fi
        ;;
    esac
  fi

  # Parse remaining arguments
  while [[ $# -gt 0 ]]; do
    case "$1" in
      list|add|remove|rm|delete)
        action="$1"
        shift
        ;;
      *)
        # Check if this looks like a model identifier (numeric ID or provider/model)
        if [[ -z "$model_id" && ( "$1" =~ ^[0-9]+$ || "$1" == */* ) ]]; then
          model_id="$1"
        else
          tags+=("$1")
        fi
        shift
        ;;
    esac
  done

  # Ensure profile exists
  _cc_ensure_default_profile

  local pfile
  pfile=$(_cc_get_active_profile_file)

  # Resolve model_id if it's a provider/model string
  if [[ -n "$model_id" && "$model_id" == */* ]]; then
    _cc_read_models
    local found_id=""
    local idx=1
    for model in "${_cc_models[@]}"; do
      [[ -z "$model" ]] && continue
      if [[ "$model" == "$model_id" ]]; then
        found_id="$idx"
        break
      fi
      ((idx++))
    done
    if [[ -n "$found_id" ]]; then
      model_id="$found_id"
    else
      echo "Model not found: $model_id"
      return 1
    fi
  fi

  case "$action" in
    list)
      _cc_read_models
      if [[ ${#_cc_models[@]} -eq 0 ]]; then
        echo "The model list is empty. Add one with: cc-router add \"provider/model\""
        return 0
      fi

      echo "Model tags:"
      echo "----------------------------------------"
      local idx=1
      local model_tags=""
      for model in "${_cc_models[@]}"; do
        [[ -z "$model" ]] && continue
        model_tags=""
        if command -v jq &>/dev/null && [[ -f "$pfile" ]]; then
          model_tags=$(jq -r --argjson idx "$((idx - 1))" '.models[$idx].tags // [] | join(", ")' "$pfile" 2>/dev/null)
        fi
        if [[ -n "$model_tags" ]]; then
          printf "  %d) %s\n      Tags: %s\n" "$idx" "$model" "$model_tags"
        else
          printf "  %d) %s\n      (no tags)\n" "$idx" "$model"
        fi
        ((idx++))
      done
      ;;

    add)
      if [[ -z "$model_id" ]]; then
        echo "Usage: cc-router tag <id|provider/model> <tag> [tag...]"
        echo "       cc-router tag add <id|provider/model> <tag> [tag...]"
        return 1
      fi
      if [[ ${#tags[@]} -eq 0 ]]; then
        echo "Usage: cc-router tag <id|provider/model> <tag> [tag...]"
        echo "       cc-router tag add <id|provider/model> <tag> [tag...]"
        return 1
      fi

      _cc_read_models
      if [[ $model_id -lt 1 || $model_id -gt ${#_cc_models[@]} ]]; then
        echo "Invalid model ID: $model_id"
        return 1
      fi

      # Update tags in JSON file
      if command -v jq &>/dev/null; then
        local tmp_file
        tmp_file=$(mktemp)
        # Build jq filter to add tags
        local jq_filter='.models[$idx].tags += $tags | .models[$idx].tags |= unique'
        jq --argjson idx "$((model_id - 1))" --argjson tags "$(printf '%s\n' "${tags[@]}" | jq -R . | jq -s .)" "$jq_filter" "$pfile" > "$tmp_file" && mv "$tmp_file" "$pfile"
      else
        echo "Error: jq is required for JSON manipulation. Please install jq."
        return 1
      fi

      # Get model name for display (zsh arrays are 1-indexed, bash 0-indexed)
      local model_name
      if [[ -n "$ZSH_VERSION" ]]; then
        model_name="${_cc_models[$model_id]}"
      else
        model_name="${_cc_models[$((model_id - 1))]}"
      fi
      echo "Tags added to model ${model_id} (${model_name}): ${tags[*]}"
      ;;

    remove|rm|delete)
      if [[ -z "$model_id" ]]; then
        echo "Usage: cc-router tag remove <id|provider/model> <tag> [tag...]"
        return 1
      fi
      if [[ ${#tags[@]} -eq 0 ]]; then
        echo "Usage: cc-router tag remove <id|provider/model> <tag> [tag...]"
        return 1
      fi

      _cc_read_models
      if [[ $model_id -lt 1 || $model_id -gt ${#_cc_models[@]} ]]; then
        echo "Invalid model ID: $model_id"
        return 1
      fi

      # Remove tags from JSON file
      if command -v jq &>/dev/null; then
        local tmp_file
        tmp_file=$(mktemp)
        local jq_filter='.models[$idx].tags -= $tags'
        jq --argjson idx "$((model_id - 1))" --argjson tags "$(printf '%s\n' "${tags[@]}" | jq -R . | jq -s .)" "$jq_filter" "$pfile" > "$tmp_file" && mv "$tmp_file" "$pfile"
      else
        echo "Error: jq is required for JSON manipulation. Please install jq."
        return 1
      fi

      # Get model name for display (zsh arrays are 1-indexed, bash 0-indexed)
      local model_name
      if [[ -n "$ZSH_VERSION" ]]; then
        model_name="${_cc_models[$model_id]}"
      else
        model_name="${_cc_models[$((model_id - 1))]}"
      fi
      echo "Tags removed from model ${model_id} (${model_name}): ${tags[*]}"
      ;;

    *)
      echo "Usage: cc-router tag [list|add|remove] [id|provider/model] [tag...]"
      echo "  cc-router tag                              # List all tags"
      echo "  cc-router tag <id|provider/model> <tag>    # Add tag to model"
      echo "  cc-router tag add 3 refactor               # Add 'refactor' tag to model ID 3"
      echo "  cc-router tag add 3 refactor coding        # Add multiple tags"
      echo "  cc-router tag remove 3 refactor            # Remove 'refactor' tag from model ID 3"
      return 1
      ;;
  esac
}

# ---- Subcommand: bench ------------------------------------------------------

_cc_cmd_bench() {
  local prompt="Write a simple hello world function in Python"
  local iterations=3
  local model=""

  # Parse flags
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -p|--prompt) prompt="$2"; shift 2 ;;
      -n|--iterations) iterations="$2"; shift 2 ;;
      -m|--model) model="$2"; shift 2 ;;
      *) echo "Unknown flag: $1"; return 1 ;;
    esac
  done

  if [[ -z "$model" ]]; then
    echo "Usage: cc-router bench -m <provider/model> [-p \"prompt\"] [-n iterations]"
    echo "Example: cc-router bench -m anthropic/claude-opus-5 -p \"Write a fibonacci function\" -n 5"
    return 1
  fi

  local pfile
  pfile=$(_cc_get_active_profile_file)

  if ! (command -v jq &>/dev/null && [[ -f "$pfile" ]] && jq -e --arg model "$model" '.models[] | select(.model == $model)' "$pfile" >/dev/null 2>&1); then
    echo "Model '$model' not found in the list. Add it first with: cc-router add \"$model\""
    return 1
  fi

  local openrouter_key="${OPENROUTER_API_KEY:-}"
  [[ -z "$openrouter_key" ]] && openrouter_key=$(_cc_get_config "OPENROUTER-API-KEY")
  [[ -z "$openrouter_key" ]] && openrouter_key=$(_cc_get_config "openrouter-api-key")

  if [[ -z "$openrouter_key" ]]; then
    echo "Error: Requires OpenRouter API key to benchmark models with Claude Code."
    echo "Set it first with: cc-router api-key <your-key>"
    return 1
  fi

  if ! _cc_analysis_fetch 2>/dev/null; then
    echo "Warning: Requires ArtificialAnalysis API key for comparison metrics. Running benchmark without comparison data."
    echo "Set it with: cc-router analysis-key <your-key>"
    echo ""
  fi

  echo "Running benchmark for: $model"
  echo "Prompt: $prompt"
  echo "Iterations: $iterations"
  echo ""

  local total_latency=0
  local total_tokens=0
  local successful=0
  local start_time output end_time latency tokens

  for i in $(seq 1 "$iterations"); do
    echo "Run $i/$iterations..."
    
    start_time=$(date +%s.%N)
    
    # Run claude with the prompt and capture output
    output=$(echo "$prompt" | ANTHROPIC_BASE_URL="https://openrouter.ai/api" \
      ANTHROPIC_AUTH_TOKEN="${openrouter_key}" \
      ANTHROPIC_API_KEY="" \
      ANTHROPIC_MODEL="$model" \
      claude -p 2>&1)
    
    end_time=$(date +%s.%N)
    
    latency=$(awk "BEGIN { printf \"%.3f\", $end_time - $start_time }")
    
    # Extract token count from output if available
    tokens=0
    if echo "$output" | grep -q "tokens"; then
      tokens=$(echo "$output" | grep -oE '[0-9]+ tokens?' | head -1 | grep -oE '[0-9]+' || echo 0)
    fi
    
    echo "  Latency: ${latency}s, Tokens: $tokens"
    
    total_latency=$(awk "BEGIN { printf \"%.3f\", $total_latency + $latency }")
    total_tokens=$((total_tokens + tokens))
    successful=$((successful + 1))
  done

  if [[ $successful -eq 0 ]]; then
    echo "All runs failed."
    return 1
  fi

  local avg_latency
  avg_latency=$(awk "BEGIN { printf \"%.3f\", $total_latency / $successful }")
  local avg_tokens
  avg_tokens=$((total_tokens / successful))
  local tokens_per_sec
  tokens_per_sec=$(awk "BEGIN { if ($avg_latency > 0) printf \"%.1f\", $avg_tokens / $avg_latency; else print 0 }")

  echo ""
  echo "=== Benchmark Results ==="
  echo "Model: $model"
  echo "Successful runs: $successful/$iterations"
  echo "Average latency: ${avg_latency}s"
  echo "Average tokens: $avg_tokens"
  echo "Tokens/second: $tokens_per_sec"

  # Compare with Artificial Analysis data if available
  if [[ -n "${_cc_analysis_json:-}" ]]; then
    local aa_tps
    aa_tps=$(_cc_analysis_lookup "$model" '.median_output_tokens_per_second')
    if [[ -n "$aa_tps" ]]; then
      echo "Artificial Analysis median tokens/sec: $aa_tps"
      local diff_pct
      diff_pct=$(awk "BEGIN { printf \"%.1f\", (($tokens_per_sec - $aa_tps) / $aa_tps) * 100 }")
      echo "Difference: ${diff_pct}%"
    fi
  fi
}

# ---- Helper: profile management ---------------------------------------------

_cc_save_profile_file() {
  local name="$1"
  local description="${2:-}"
  local target_file="$CC_PROFILES_DIR/${name}.json"
  mkdir -p "$CC_PROFILES_DIR"

  local current_pfile
  current_pfile=$(_cc_get_active_profile_file)
  local now_iso
  now_iso=$(date -u +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || date +"%Y-%m-%dT%H:%M:%SZ")

  if [[ -f "$current_pfile" ]]; then
    if command -v jq &>/dev/null; then
      local tmp_file
      tmp_file=$(mktemp)
      if [[ -n "$description" ]]; then
        jq --arg desc "$description" --arg now "$now_iso" '.description = $desc | .updated_at = $now' "$current_pfile" > "$tmp_file" && mv "$tmp_file" "$target_file"
      else
        jq --arg now "$now_iso" '.updated_at = $now' "$current_pfile" > "$tmp_file" && mv "$tmp_file" "$target_file"
      fi
    else
      cp "$current_pfile" "$target_file"
    fi
  else
    _cc_ensure_default_profile
    cp "$CC_PROFILES_DIR/default.json" "$target_file"
  fi
}

_cc_load_profile_file() {
  local name="$1"
  local source_file="$CC_PROFILES_DIR/${name}.json"

  if [[ ! -f "$source_file" ]]; then
    return 1
  fi

  _cc_set_active_profile "$name"
  return 0
}

# ---- Subcommand: profile ----------------------------------------------------

_cc_cmd_profile() {
  _cc_ensure_profiles_dir

  local action="list"
  local profile_name=""
  local extra_arg=""
  local dry_run=false

  local pos_args=()
  for arg in "$@"; do
    if [[ "$arg" == "--dry-run" ]]; then
      dry_run=true
    else
      pos_args+=("$arg")
    fi
  done

  if [[ ${#pos_args[@]} -gt 0 ]]; then
    case "${pos_args[0]}" in
      list|ls)
        action="list"
        ;;
      save|create|new)
        action="save"
        profile_name="${pos_args[1]:-}"
        extra_arg="${pos_args[2]:-}"
        ;;
      load|switch|use)
        action="load"
        profile_name="${pos_args[1]:-}"
        ;;
      show|view|info)
        action="show"
        profile_name="${pos_args[1]:-}"
        ;;
      rm|delete|del|remove)
        action="delete"
        profile_name="${pos_args[1]:-}"
        ;;
      current|status)
        action="current"
        ;;
      rename|mv)
        action="rename"
        profile_name="${pos_args[1]:-}"
        extra_arg="${pos_args[2]:-}"
        ;;
      copy|cp|clone)
        action="copy"
        profile_name="${pos_args[1]:-}"
        extra_arg="${pos_args[2]:-}"
        ;;
      -h|--help|help)
        echo "Usage: cc-router profile [command] [args...]"
        echo ""
        echo "Commands:"
        echo "  cc-router profile [list]             List all saved profiles"
        echo "  cc-router profile <name>             Switch to profile <name>"
        echo "  cc-router profile load <name>        Switch to profile <name>"
        echo "  cc-router profile save <name> [desc] Save current setup as profile <name>"
        echo "  cc-router profile show [name]        Display models & defaults for profile"
        echo "  cc-router profile rm <name>          Delete a profile"
        echo "  cc-router profile current            Show active profile name"
        echo "  cc-router profile rename <old> <new> Rename a profile"
        echo "  cc-router profile copy <src> <dest>  Duplicate a profile"
        return 0
        ;;
      *)
        # If argument does not match a keyword, treat it as a profile name to switch to
        action="load"
        profile_name="${pos_args[0]}"
        ;;
    esac
  fi

  case "$action" in
    list)
      local active_prof
      active_prof=$(_cc_get_active_profile)

      echo "Available profiles (* = active):"
      echo "========================================================================="
      printf "%-3s %-20s %-12s %s\n" "" "PROFILE" "MODELS" "GLOBAL DEFAULT"
      echo "-------------------------------------------------------------------------"

      local found_any=false
      local pname marker m_count g_def
      for pfile in "$CC_PROFILES_DIR"/*.json; do
        [[ -f "$pfile" ]] || continue
        found_any=true
        pname="$(basename "$pfile" .json)"
        marker=" "
        [[ "$pname" == "$active_prof" ]] && marker="*"

        m_count="0"
        g_def="—"
        if command -v jq &>/dev/null; then
          m_count=$(jq -r '.models | length // 0' "$pfile" 2>/dev/null || echo "0")
          g_def=$(jq -r '.defaults.global // "—"' "$pfile" 2>/dev/null || echo "—")
          [[ -z "$g_def" || "$g_def" == "null" ]] && g_def="—"
        fi

        printf " %s  %-20s %-12s %s\n" "$marker" "$pname" "$m_count models" "$g_def"
      done

      if [[ "$found_any" == false ]]; then
        echo "  (No profiles saved yet. Run 'cc-router profile save <name>' to create one)"
      fi
      ;;

    current)
      local active_prof
      active_prof=$(_cc_get_active_profile)
      echo "Active profile: $active_prof"
      ;;

    save)
      if [[ -z "$profile_name" ]]; then
        echo "Usage: cc-router profile save <name> [description]"
        echo "  Example: cc-router profile save work \"Work-related coding models\""
        return 1
      fi
      # Sanitize name
      profile_name=$(echo "$profile_name" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9_-]/_/g')
      if [[ "$dry_run" == true ]]; then
        echo "========================================================================="
        echo " [DRY-RUN] cc-router profile save simulation"
        echo "========================================================================="
        echo "Profile Name:       $profile_name"
        echo "Description:        ${extra_arg:-none}"
        echo "Target File:        $CC_PROFILES_DIR/${profile_name}.json"
        echo "Models to Save:     ${#_cc_models[@]}"
        echo "Global Default:     ${_cc_defaults_global:-none}"
        echo "(No files written, active profile unchanged)"
        echo "========================================================================="
        return 0
      fi
      _cc_save_profile_file "$profile_name" "$extra_arg"
      _cc_set_active_profile "$profile_name"
      echo "Profile '$profile_name' saved and activated."
      ;;

    load)
      if [[ -z "$profile_name" ]]; then
        echo "Usage: cc-router profile load <name>"
        echo "  Example: cc-router profile load work"
        return 1
      fi
      profile_name=$(echo "$profile_name" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9_-]/_/g')
      local target_pfile="$CC_PROFILES_DIR/${profile_name}.json"
      if [[ ! -f "$target_pfile" ]]; then
        echo "Error: Profile '$profile_name' not found in $CC_PROFILES_DIR."
        echo "Use 'cc-router profile list' to see available profiles, or"
        echo "'cc-router profile save $profile_name' to create it from current settings."
        return 1
      fi

      if [[ "$dry_run" == true ]]; then
        local m_count="0" g_def="—"
        if command -v jq &>/dev/null; then
          m_count=$(jq -r '.models | length // 0' "$target_pfile" 2>/dev/null || echo "0")
          g_def=$(jq -r '.defaults.global // "—"' "$target_pfile" 2>/dev/null || echo "—")
          [[ -z "$g_def" || "$g_def" == "null" ]] && g_def="none"
        fi
        echo "========================================================================="
        echo " [DRY-RUN] cc-router profile switch simulation"
        echo "========================================================================="
        echo "Target Profile:     $profile_name"
        echo "Profile File:       $target_pfile"
        echo "Models Count:       $m_count"
        echo "Global Default:     $g_def"
        echo "(No files modified, active profile unchanged)"
        echo "========================================================================="
        return 0
      fi

      if _cc_load_profile_file "$profile_name"; then
        _cc_read_defaults
        local g_def="${_cc_defaults_global:-}"
        [[ -z "$g_def" ]] && g_def="none"
        echo "Switched to profile '$profile_name'."
        echo "Active global default: $g_def"
      else
        echo "Error: Could not load profile '$profile_name'."
        return 1
      fi
      ;;

    show)
      [[ -z "$profile_name" ]] && profile_name=$(_cc_get_active_profile)
      profile_name=$(echo "$profile_name" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9_-]/_/g')
      local pfile="$CC_PROFILES_DIR/${profile_name}.json"
      if [[ ! -f "$pfile" ]]; then
        echo "Error: Profile '$profile_name' not found."
        return 1
      fi

      echo "=== Profile: $profile_name ==="
      if command -v jq &>/dev/null; then
        local desc updated
        desc=$(jq -r '.description // empty' "$pfile" 2>/dev/null)
        updated=$(jq -r '.updated_at // empty' "$pfile" 2>/dev/null)
        [[ -n "$desc" ]] && echo "Description: $desc"
        [[ -n "$updated" ]] && echo "Updated:     $updated"
        echo ""
        echo "Saved models:"
        echo "----------------------------------------"
        local idx=1
        local model_lines
        model_lines=$(jq -r '.models[]? | "\(.model)\(if .favorite == true then " *" else "" end)\(if (.note // "") != "" then " # " + .note else "" end)"' "$pfile" 2>/dev/null)
        while IFS= read -r mline; do
          [[ -z "$mline" ]] && continue
          echo "  $idx) $mline"
          ((idx++))
        done <<< "$model_lines"
        if [[ $idx -eq 1 ]]; then
          echo "  (no models saved in this profile)"
        fi
        echo ""
        echo "Default categories:"
        echo "----------------------------------------"
        jq -r '.defaults | to_entries[]? | "  \(.key): \(.value)"' "$pfile" 2>/dev/null
      else
        cat "$pfile"
      fi
      ;;

    delete)
      if [[ -z "$profile_name" ]]; then
        echo "Usage: cc-router profile rm <name>"
        return 1
      fi
      profile_name=$(echo "$profile_name" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9_-]/_/g')
      local active_prof
      active_prof=$(_cc_get_active_profile)
      if [[ "$profile_name" == "$active_prof" ]]; then
        echo "Error: Cannot delete the active profile '$profile_name'."
        echo "Switch to another profile first: cc-router profile <other>"
        return 1
      fi
      local target_pfile="$CC_PROFILES_DIR/${profile_name}.json"
      if [[ ! -f "$target_pfile" ]]; then
        echo "Profile '$profile_name' does not exist."
        return 1
      fi
      if [[ "$dry_run" == true ]]; then
        echo "========================================================================="
        echo " [DRY-RUN] cc-router profile rm simulation"
        echo "========================================================================="
        echo "Target Profile:     $profile_name"
        echo "Target File:        $target_pfile"
        echo "(File not deleted)"
        echo "========================================================================="
        return 0
      fi
      rm -f "$target_pfile"
      echo "Profile '$profile_name' deleted."
      ;;

    rename)
      if [[ -z "$profile_name" || -z "$extra_arg" ]]; then
        echo "Usage: cc-router profile rename <old-name> <new-name>"
        return 1
      fi
      profile_name=$(echo "$profile_name" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9_-]/_/g')
      extra_arg=$(echo "$extra_arg" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9_-]/_/g')
      local src_file="$CC_PROFILES_DIR/${profile_name}.json"
      local dst_file="$CC_PROFILES_DIR/${extra_arg}.json"
      if [[ ! -f "$src_file" ]]; then
        echo "Profile '$profile_name' does not exist."
        return 1
      fi
      if [[ -f "$dst_file" ]]; then
        echo "Profile '$extra_arg' already exists."
        return 1
      fi
      if [[ "$dry_run" == true ]]; then
        echo "========================================================================="
        echo " [DRY-RUN] cc-router profile rename simulation"
        echo "========================================================================="
        echo "Source:             $src_file"
        echo "Destination:        $dst_file"
        echo "(No files renamed)"
        echo "========================================================================="
        return 0
      fi
      mv "$src_file" "$dst_file"
      local active_prof
      active_prof=$(_cc_get_active_profile)
      if [[ "$active_prof" == "$profile_name" ]]; then
        _cc_set_active_profile "$extra_arg"
      fi
      echo "Profile '$profile_name' renamed to '$extra_arg'."
      ;;

    copy)
      if [[ -z "$profile_name" || -z "$extra_arg" ]]; then
        echo "Usage: cc-router profile copy <source-name> <dest-name>"
        return 1
      fi
      profile_name=$(echo "$profile_name" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9_-]/_/g')
      extra_arg=$(echo "$extra_arg" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9_-]/_/g')
      local src_file="$CC_PROFILES_DIR/${profile_name}.json"
      local dst_file="$CC_PROFILES_DIR/${extra_arg}.json"
      if [[ ! -f "$src_file" ]]; then
        echo "Profile '$profile_name' does not exist."
        return 1
      fi
      if [[ -f "$dst_file" ]]; then
        echo "Profile '$extra_arg' already exists."
        return 1
      fi
      if [[ "$dry_run" == true ]]; then
        echo "========================================================================="
        echo " [DRY-RUN] cc-router profile copy simulation"
        echo "========================================================================="
        echo "Source:             $src_file"
        echo "Destination:        $dst_file"
        echo "(No files copied)"
        echo "========================================================================="
        return 0
      fi
      cp "$src_file" "$dst_file"
      echo "Profile '$profile_name' copied to '$extra_arg'."
      ;;
  esac
}

# ---- Subcommand: export -----------------------------------------------------

_cc_cmd_export() {
  local output_file=""

  # Parse flags
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -o|--output) output_file="$2"; shift 2 ;;
      *) echo "Unknown flag: $1"; return 1 ;;
    esac
  done

  _cc_read_models
  _cc_read_defaults

  local pfile
  pfile=$(_cc_get_active_profile_file)

  # Build JSON output - models from active profile
  local json="{"
  json+="\"models\": ["
  local first=true
  local note="" idx=0
  for model in "${_cc_models[@]}"; do
    [[ -z "$model" ]] && continue
    # Find note for this model
    note=""
    if command -v jq &>/dev/null && [[ -f "$pfile" ]]; then
      idx=0
      for m in "${_cc_models[@]}"; do
        if [[ "$m" == "$model" ]]; then
          note=$(jq -r --argjson idx "$idx" '.models[$idx].note // ""' "$pfile" 2>/dev/null)
          break
        fi
        ((idx++))
      done
    fi
    if [[ "$first" == true ]]; then
      first=false
    else
      json+=","
    fi
    json+="{\"model\": \"$model\", \"note\": \"$note\"}"
  done
  json+="],"

  # Add config values
  json+="\"config\": {"
  local first_config=true
  local openrouter_key=$(_cc_get_config "OPENROUTER-API-KEY")
  local analysis_key=$(_cc_get_config "ARTIFICIALANALYSIS-API-KEY")
  local max_tokens=$(_cc_get_config "MAX-OUTPUT-TOKENS")
  local analysis_ttl=$(_cc_get_config "ANALYSIS-CACHE-TTL")

  [[ -n "$openrouter_key" ]] && { json+="\"OPENROUTER-API-KEY\": \"$openrouter_key\""; first_config=false; }
  [[ -n "$analysis_key" ]] && { [[ "$first_config" == false ]] && json+=","; json+="\"ARTIFICIALANALYSIS-API-KEY\": \"$analysis_key\""; first_config=false; }
  [[ -n "$max_tokens" ]] && { [[ "$first_config" == false ]] && json+=","; json+="\"MAX-OUTPUT-TOKENS\": \"$max_tokens\""; first_config=false; }
  [[ -n "$analysis_ttl" ]] && { [[ "$first_config" == false ]] && json+=","; json+="\"ANALYSIS-CACHE-TTL\": \"$analysis_ttl\""; first_config=false; }
  json+="},"

  # Add defaults from active profile (including last-model)
  json+="\"defaults\": {"
  local first_default=true
  [[ -n "$_cc_defaults_global" ]]       && { json+="\"global\": \"$_cc_defaults_global\""; first_default=false; }
  [[ -n "$_cc_defaults_opus" ]]         && { [[ "$first_default" == false ]] && json+=","; json+="\"opus\": \"$_cc_defaults_opus\""; first_default=false; }
  [[ -n "$_cc_defaults_sonnet" ]]       && { [[ "$first_default" == false ]] && json+=","; json+="\"sonnet\": \"$_cc_defaults_sonnet\""; first_default=false; }
  [[ -n "$_cc_defaults_haiku" ]]        && { [[ "$first_default" == false ]] && json+=","; json+="\"haiku\": \"$_cc_defaults_haiku\""; first_default=false; }
  [[ -n "$_cc_defaults_subagent" ]]     && { [[ "$first_default" == false ]] && json+=","; json+="\"subagent\": \"$_cc_defaults_subagent\""; first_default=false; }
  [[ -n "$_cc_defaults_fast" ]]         && { [[ "$first_default" == false ]] && json+=","; json+="\"fast\": \"$_cc_defaults_fast\""; first_default=false; }
  [[ -n "$_cc_defaults_last_model" ]]   && { [[ "$first_default" == false ]] && json+=","; json+="\"last-model\": \"$_cc_defaults_last_model\""; first_default=false; }
  json+="}}"

  if [[ -n "$output_file" ]]; then
    echo "$json" | jq . > "$output_file"
    echo "Configuration exported to $output_file"
  else
    echo "$json" | jq .
  fi
}

# ---- Subcommand: import -----------------------------------------------------

_cc_cmd_import() {
  local input_file=""

  # Parse flags
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -i|--input) input_file="$2"; shift 2 ;;
      *) echo "Unknown flag: $1"; return 1 ;;
    esac
  done

  if [[ -z "$input_file" ]]; then
    echo "Usage: cc-router import -i <file>"
    return 1
  fi

  if [[ ! -f "$input_file" ]]; then
    echo "File not found: $input_file"
    return 1
  fi

  local json
  json=$(cat "$input_file")

  # Validate JSON
  if ! echo "$json" | jq . >/dev/null 2>&1; then
    echo "Invalid JSON file"
    return 1
  fi

  _cc_ensure_default_profile
  local pfile
  pfile=$(_cc_get_active_profile_file)

  # Import models
  local models
  models=$(echo "$json" | jq -r '.models[]?.model // empty' 2>/dev/null)
  if [[ -n "$models" ]]; then
    local note tmp_file
    while IFS= read -r model; do
      [[ -z "$model" ]] && continue
      if ! (command -v jq &>/dev/null && [[ -f "$pfile" ]] && jq -e --arg model "$model" '.models[] | select(.model == $model)' "$pfile" >/dev/null 2>&1); then
        # Add model with note if present
        note=$(echo "$json" | jq -r --arg model "$model" '.models[] | select(.model == $model) | .note // ""' 2>/dev/null)
        if command -v jq &>/dev/null && [[ -f "$pfile" ]]; then
          tmp_file=$(mktemp)
          jq --arg model "$model" --arg note "$note" '.models += [{"model": $model, "note": $note, "favorite": false, "tags": []}]' "$pfile" > "$tmp_file" && mv "$tmp_file" "$pfile"
        fi
        echo "Added model: $model"
      fi
    done <<< "$models"
  fi

  # Import config
  local openrouter_key=$(echo "$json" | jq -r '.config."OPENROUTER-API-KEY" // empty' 2>/dev/null)
  local analysis_key=$(echo "$json" | jq -r '.config."ARTIFICIALANALYSIS-API-KEY" // empty' 2>/dev/null)
  local max_tokens=$(echo "$json" | jq -r '.config."MAX-OUTPUT-TOKENS" // empty' 2>/dev/null)
  local analysis_ttl=$(echo "$json" | jq -r '.config."ANALYSIS-CACHE-TTL" // empty' 2>/dev/null)

  [[ -n "$openrouter_key" && "$openrouter_key" != "null" ]] && _cc_set_config "OPENROUTER-API-KEY" "$openrouter_key" && echo "Set config: OPENROUTER-API-KEY"
  [[ -n "$analysis_key" && "$analysis_key" != "null" ]] && _cc_set_config "ARTIFICIALANALYSIS-API-KEY" "$analysis_key" && echo "Set config: ARTIFICIALANALYSIS-API-KEY"
  [[ -n "$max_tokens" && "$max_tokens" != "null" ]] && _cc_set_config "MAX-OUTPUT-TOKENS" "$max_tokens" && echo "Set config: MAX-OUTPUT-TOKENS"
  [[ -n "$analysis_ttl" && "$analysis_ttl" != "null" ]] && _cc_set_config "ANALYSIS-CACHE-TTL" "$analysis_ttl" && echo "Set config: ANALYSIS-CACHE-TTL"

  # Import defaults (including last-model)
  local global=$(echo "$json" | jq -r '.defaults.global // empty' 2>/dev/null)
  local opus=$(echo "$json" | jq -r '.defaults.opus // empty' 2>/dev/null)
  local sonnet=$(echo "$json" | jq -r '.defaults.sonnet // empty' 2>/dev/null)
  local haiku=$(echo "$json" | jq -r '.defaults.haiku // empty' 2>/dev/null)
  local subagent=$(echo "$json" | jq -r '.defaults.subagent // empty' 2>/dev/null)
  local fast=$(echo "$json" | jq -r '.defaults.fast // empty' 2>/dev/null)
  local last_model=$(echo "$json" | jq -r '.defaults."last-model" // empty' 2>/dev/null)

  [[ -n "$global" && "$global" != "null" ]] && _cc_set_default "global" "$global" && echo "Set default: global=$global"
  [[ -n "$opus" && "$opus" != "null" ]] && _cc_set_default "opus" "$opus" && echo "Set default: opus=$opus"
  [[ -n "$sonnet" && "$sonnet" != "null" ]] && _cc_set_default "sonnet" "$sonnet" && echo "Set default: sonnet=$sonnet"
  [[ -n "$haiku" && "$haiku" != "null" ]] && _cc_set_default "haiku" "$haiku" && echo "Set default: haiku=$haiku"
  [[ -n "$subagent" && "$subagent" != "null" ]] && _cc_set_default "subagent" "$subagent" && echo "Set default: subagent=$subagent"
  [[ -n "$fast" && "$fast" != "null" ]] && _cc_set_default "fast" "$fast" && echo "Set default: fast=$fast"
  [[ -n "$last_model" && "$last_model" != "null" ]] && _cc_set_default "last-model" "$last_model" && echo "Set default: last-model=$last_model"

  echo "Import completed successfully"
}

_cc_cmd_help() {
  cat << 'HELP'
cc-router — OpenRouter model selector & launcher for Claude Code

USAGE:
  cc-router [--dry-run]                                         Interactive model picker → launch
  cc-router <provider/model|id> [args...] [--dry-run]           Launch directly with the given model or ID
  cc-router add <provider/model> [flags]                        Add a model (--no-validate, --note, --fav, --tag, --dry-run)
  cc-router rm  <model|id...> [--dry-run]                       Remove model(s) by name or ID
  cc-router list [flags]                                        List saved models (--verbose, --compact, --raw, --order-by-*)
  cc-router api-key [<key>]                                     View or set the OpenRouter API key
  cc-router analysis-key [<key>]                                View or set the Artificial Analysis API key
  cc-router cache-ttl [<seconds>]                               View or set cache TTL for analysis data
  cc-router default [flags] [model]                             View or set default models per category (--opus, --sonnet, --dir, etc.)
  cc-router max-output [<tokens>]                               View or set max output tokens
  cc-router models [-c <n>] [--all] [-a <idx>]                  List latest models per provider (Artificial Analysis)
  cc-router cost [--tokens <n>]                                 Estimate cost for N tokens across all models
  cc-router history [-n <n>|--all]                              Show model usage history
  cc-router last [--dry-run]                                    Relaunch the last used model
  cc-router export [-o <file>]                                  Export configuration to JSON
  cc-router import -i <file>                                    Import configuration from JSON
  cc-router save [--force|-f|--show|-s|--dry-run]               Write env vars to shell config (.zshrc/.bashrc/config.fish)
  cc-router note [list|add|remove] [id] [text]                  Manage notes for models
  cc-router fav [list|add|remove|toggle] [id|provider/model]    Manage favorites
  cc-router tag [list|add|remove] [id|provider/model] <tag...>  Manage tags for models
  cc-router bench -m <model> [-p <prompt>] [-n <runs>]          Run benchmark measuring latency and tokens/sec
  cc-router compare <model1> <model2>                           Side-by-side comparison of 2 models
  cc-router profile [list|load|save|show|rm|rename|copy]        Manage isolated context profiles
  cc-router check-models                                        Check for newly released AI models (Artificial Analysis)
  cc-router update                                              Pull latest changes from git repository
  cc-router purge [--force|-f] [--dry-run]                      Reset all configurations, profiles, and API keys to factory defaults
  cc-router help                                                Show this help message

GLOBAL FLAGS:
  --dry-run                                                     Simulate model resolution/command execution without running claude

LIST FLAGS:
  --verbose, -v                                                 Show full metric columns (price, speed, intelligence, coding)
  --compact, -c                                                 Show compact one-line format
  --raw, -r                                                     Print raw model list (slugs only)
  --order-by-agentic                                            Sort by intelligence/agentic index
  --order-by-coding                                             Sort by coding capability index
  --order-by-speed                                              Sort by generation speed (tokens/sec)
  --order-by-price                                              Sort by cheapest blended price/1M tokens
  --order-by-tokens-per-sec                                     Sort by fastest output tokens/sec
  --order-by-intelligence                                       Sort by Artificial Analysis intelligence index

DEFAULT FLAGS:
  (no flag)                                                     Set the global default model
  --opus                                                        Set the Opus-tier default alias
  --sonnet                                                      Set the Sonnet-tier default alias
  --haiku                                                       Set the Haiku-tier default alias
  --subagent                                                    Set the subagent default model
  --fast                                                        Set the fast/cheap default model
  --dir                                                         Set directory-specific default (.cc-router file)
  --dry-run                                                     Simulate default setting without writing files

EXAMPLES:
  cc-router                                                     # launch Claude Code interactively
  cc-router openai/gpt-5.6-sol                                  # launch directly
  cc-router 2                                                   # launch model ID 2
  cc-router add anthropic/claude-opus-5 --note "dev" --fav      # save a new model with note and favorite
  cc-router rm 3                                                # remove model with id=3
  cc-router models -c 5                                         # top 5 per provider
  cc-router list --compact                                      # compact one-line format
  cc-router cost --tokens 50000                                 # estimate cost for 50k tokens
  cc-router compare anthropic/claude-opus-5 openai/gpt-5.6-sol  # compare 2 models
  cc-router profile save work "Work models"                     # save current setup as 'work' profile
  cc-router profile load work                                   # switch to 'work' profile
  cc-router last                                                # relaunch last used model
  cc-router purge                                               # factory reset with confirmation
HELP
}

# ---- Interactive model picker -----------------------------------------------

# Prompts the user to select a model from the saved list.
# Sets the global variable `_cc_selected_model` to the chosen model.
# Supports fuzzy search: type to filter, press Enter to re-filter, or enter a number to select.
# Favorites are marked with "*" in a flat list.
_cc_interactive_select() {
  set +x  # Ensure xtrace is off
  _cc_read_models

  if [[ ${#_cc_models[@]} -eq 0 ]]; then
    echo "The model list is empty. Add one with: cc-router add \"provider/model\""
    return 1
  fi

  # Build favorites list
  local favorite_models=()
  local fav_start fav_end fav i
  local pfile
  pfile=$(_cc_get_active_profile_file)

  if command -v jq &>/dev/null; then
    # Shell-aware array iteration bounds
    if [[ -n "$ZSH_VERSION" ]]; then
      fav_start=1
      fav_end=${#_cc_models[@]}
    else
      fav_start=0
      fav_end=$((${#_cc_models[@]} - 1))
    fi
    for ((i=fav_start; i<=fav_end; i++)); do
      fav=""
      if [[ -f "$pfile" ]]; then
        fav=$(jq -r --argjson idx "$((i-1))" '.models[$idx].favorite // false' "$pfile" 2>/dev/null)
      fi
      if [[ "$fav" == "true" ]]; then
        favorite_models+=("${_cc_models[$i]}")
      fi
    done
  fi

  local filter=""
  local display_models=()
  local original_indices=()
  local idx model match
  local start_idx end_idx model_start model_end
  local is_fav selected_orig_idx choice note

  while true; do
    # Build display_models based on filter
    if [[ -n "$filter" ]]; then
      display_models=()
      original_indices=()
      # Iterate over array indices (zsh 1-indexed, bash 0-indexed)
      if [[ -n "$ZSH_VERSION" ]]; then
        start_idx=1
        end_idx=${#_cc_models[@]}
      else
        start_idx=0
        end_idx=$((${#_cc_models[@]} - 1))
      fi
      for ((i=start_idx; i<=end_idx; i++)); do
        model="${_cc_models[$i]}"
        match=0

        # Filter by name using fuzzy matching
        if _cc_fuzzy_match "$filter" "$model"; then
          match=1
        fi

        if [[ $match -eq 1 ]]; then
          display_models+=("$model")
          # Store 1-based index for consistency
          if [[ -n "$ZSH_VERSION" ]]; then
            original_indices+=("$i")
          else
            original_indices+=("$((i+1))")
          fi
        fi
      done

      if [[ ${#display_models[@]} -eq 0 ]]; then
        echo "No models match '$filter'. Press Enter to clear filter."
        read -r
        filter=""
        continue
      fi
    else
      # No filter: show all models in order
      display_models=()
      original_indices=()

      # Shell-aware array iteration bounds
      if [[ -n "$ZSH_VERSION" ]]; then
        model_start=1
        model_end=${#_cc_models[@]}
      else
        model_start=0
        model_end=$((${#_cc_models[@]} - 1))
      fi

      for ((i=model_start; i<=model_end; i++)); do
        display_models+=("${_cc_models[$i]}")
        original_indices+=("$i")
      done
    fi

    # Clear screen and show header
    clear
    echo "Select a model (type to filter, Enter to re-filter, number to select):"
    if [[ -n "$filter" ]]; then
      echo "Filter: $filter"
    fi
    echo "----------------------------------------"

    # Display models in a flat list - favorites marked with *
    idx=1
    for model in "${display_models[@]}"; do
      [[ -n "$model" ]] || continue

      # Check if this model is a favorite
      is_fav=0
      for fav in "${favorite_models[@]}"; do
        [[ "$fav" == "$model" ]] && is_fav=1 && break
      done

      # Use regular variable (not local) to avoid zsh printing assignment
      note=""
      if command -v jq &>/dev/null && [[ -f "$pfile" ]]; then
        _orig_idx_val=0
        if [[ -n "$ZSH_VERSION" ]]; then
          _orig_idx_val="${original_indices[$idx]}"
          # zsh: 1-based array index, JSON is 0-based
          _json_idx=$((_orig_idx_val - 1))
        else
          _orig_idx_val="${original_indices[$((idx-1))]}"
          # bash: 0-based array index, JSON is 0-based
          _json_idx=$_orig_idx_val
        fi
        note=$(jq -r --argjson idx "$_json_idx" '.models[$idx].note // ""' "$pfile" 2>/dev/null)
      fi

      # Format: ID) provider/model * note
      if [[ $is_fav -eq 1 ]]; then
        if [[ -n "$note" ]]; then
          printf "  %d) %s * %s\n" "$idx" "$model" "$note"
        else
          printf "  %d) %s *\n" "$idx" "$model"
        fi
      else
        if [[ -n "$note" ]]; then
          printf "  %d) %s  # %s\n" "$idx" "$model" "$note"
        else
          printf "  %d) %s\n" "$idx" "$model"
        fi
      fi
      ((idx++))
    done

    echo ""
    if [[ -n "$filter" ]]; then
      printf "Option (1-%d) or filter: " "${#display_models[@]}"
    else
      printf "Option (1-%d): " "${#display_models[@]}"
    fi
    read -r choice

    # Empty input with filter = clear filter
    if [[ -z "$choice" && -n "$filter" ]]; then
      filter=""
      continue
    fi

    # If input contains non-digits, treat as filter
    if [[ ! "$choice" =~ ^[0-9]+$ ]]; then
      filter="$choice"
      continue
    fi

    # Validate numeric input within range
    if (( choice < 1 || choice > ${#display_models[@]} )); then
      echo "Invalid option. Try again."
      sleep 1
      continue
    fi

    # Get the original model index from the filtered selection
    if [[ -n "$ZSH_VERSION" ]]; then
      selected_orig_idx="${original_indices[$choice]}"
    else
      selected_orig_idx="${original_indices[$((choice - 1))]}"
    fi

    # Use the stored array index directly (1-based for zsh, 0-based for bash)
    _cc_selected_model="${_cc_models[$selected_orig_idx]}"
    return 0
  done
}

# ---- Launch Claude Code via OpenRouter --------------------------------------

# Sets the required environment variables so the `claude` CLI routes through
# OpenRouter, then launches it with any extra arguments forwarded.
# Supports --dry-run to simulate model selection and inspect environment variables.
_cc_launch() {
  local selected_model="$1"
  local is_default="$2"
  local is_dir_default="$3"
  shift 3  # remaining args are passed to claude

  local dry_run=false
  local claude_args=()
  for arg in "$@"; do
    if [[ "$arg" == "--dry-run" ]]; then
      dry_run=true
    else
      claude_args+=("$arg")
    fi
  done

  # Load config for API key and max tokens
  _cc_load_config
  _cc_read_defaults

  local api_url="https://openrouter.ai/api"
  local api_key="${OPENROUTER_API_KEY:-}"
  [[ -z "$api_key" ]] && api_key=$(_cc_get_config "OPENROUTER-API-KEY")
  [[ -z "$api_key" ]] && api_key=$(_cc_get_config "openrouter-api-key")

  local active_prof
  active_prof=$(_cc_get_active_profile)

  local origin="manual selection / parameter"
  if [[ "$is_default" == true ]]; then
    origin="global default ($(_cc_get_active_profile_file))"
  elif [[ "$is_dir_default" == true ]]; then
    origin="directory default ($PWD/.cc-router)"
  fi

  if [[ "$dry_run" == true ]]; then
    local masked_key="none"
    if [[ -n "$api_key" ]]; then
      if (( ${#api_key} > 12 )); then
        masked_key="${api_key:0:8}...${api_key: -4}"
      else
        masked_key="***"
      fi
    fi

    echo "========================================================================="
    echo " [DRY-RUN] cc-router simulation (no changes applied, claude not launched)"
    echo "========================================================================="
    echo "Active Profile:        $active_prof"
    echo "Selected Model:        $selected_model"
    echo "Resolution Origin:     $origin"
    echo "Working Directory:     $(pwd)"
    echo ""
    echo "Environment Variables:"
    echo "  export ANTHROPIC_BASE_URL=\"$api_url\""
    echo "  export ANTHROPIC_AUTH_TOKEN=\"$masked_key\""
    echo "  export ANTHROPIC_API_KEY=\"\""
    echo "  export ANTHROPIC_MODEL=\"$selected_model\""
    [[ -n "${CC_MAX_OUTPUT_TOKENS:-}" ]] && echo "  export ANTHROPIC_MAX_OUTPUT_TOKENS=\"$CC_MAX_OUTPUT_TOKENS\""
    [[ -n "${_cc_defaults_opus:-}" ]] && echo "  export ANTHROPIC_DEFAULT_OPUS_MODEL=\"$_cc_defaults_opus\""
    [[ -n "${_cc_defaults_sonnet:-}" ]] && echo "  export ANTHROPIC_DEFAULT_SONNET_MODEL=\"$_cc_defaults_sonnet\""
    [[ -n "${_cc_defaults_haiku:-}" ]] && echo "  export ANTHROPIC_DEFAULT_HAIKU_MODEL=\"$_cc_defaults_haiku\""
    [[ -n "${_cc_defaults_subagent:-}" ]] && echo "  export ANTHROPIC_DEFAULT_SUBAGENT_MODEL=\"$_cc_defaults_subagent\""
    [[ -n "${_cc_defaults_fast:-}" ]] && echo "  export ANTHROPIC_DEFAULT_FAST_MODEL=\"$_cc_defaults_fast\""
    echo ""
    if [[ ${#claude_args[@]} -gt 0 ]]; then
      echo "Target Command Execution:"
      echo "  claude ${claude_args[*]}"
    else
      echo "Target Command Execution:"
      echo "  claude"
    fi
    echo "========================================================================="
    return 0
  fi

  clear
  export ANTHROPIC_BASE_URL="$api_url"
  export ANTHROPIC_AUTH_TOKEN="${api_key}"
  export ANTHROPIC_API_KEY=""
  export ANTHROPIC_MODEL="$selected_model"

  # Apply max output tokens if configured
  if [[ -n "${CC_MAX_OUTPUT_TOKENS:-}" ]]; then
    export ANTHROPIC_MAX_OUTPUT_TOKENS="$CC_MAX_OUTPUT_TOKENS"
  fi

  # Apply default model aliases if configured
  [[ -n "${_cc_defaults_opus:-}" ]] && export ANTHROPIC_DEFAULT_OPUS_MODEL="$_cc_defaults_opus"
  [[ -n "${_cc_defaults_sonnet:-}" ]] && export ANTHROPIC_DEFAULT_SONNET_MODEL="$_cc_defaults_sonnet"
  [[ -n "${_cc_defaults_haiku:-}" ]] && export ANTHROPIC_DEFAULT_HAIKU_MODEL="$_cc_defaults_haiku"
  [[ -n "${_cc_defaults_subagent:-}" ]] && export ANTHROPIC_DEFAULT_SUBAGENT_MODEL="$_cc_defaults_subagent"
  [[ -n "${_cc_defaults_fast:-}" ]] && export ANTHROPIC_DEFAULT_FAST_MODEL="$_cc_defaults_fast"

  # Save as last used model in active profile
  _cc_set_last_model "$selected_model"

  # Log to history file (JSON format)
  local timestamp
  timestamp=$(date -u '+%Y-%m-%dT%H:%M:%SZ')
  local cwd
  cwd=$(pwd)
  mkdir -p "$(dirname "$CC_HISTORY_FILE")"

  if command -v jq &>/dev/null; then
    local tmp_file
    tmp_file=$(mktemp)
    # Read existing history, append new entry, write back
    jq --arg ts "$timestamp" --arg model "$selected_model" --arg cwd "$cwd" \
      '. + [{"timestamp": $ts, "model": $model, "cwd": $cwd}]' "$CC_HISTORY_FILE" 2>/dev/null > "$tmp_file" || \
      echo '[{"timestamp": "'"$timestamp"'", "model": "'"$selected_model"'", "cwd": "'"$cwd"'"}]' > "$tmp_file"
    mv "$tmp_file" "$CC_HISTORY_FILE"
  else
    # Fallback: append as JSON line
    echo "{\"timestamp\": \"$timestamp\", \"model\": \"$selected_model\", \"cwd\": \"$cwd\"}" >> "$CC_HISTORY_FILE"
  fi

  echo ""
  echo "-> Connected to OpenRouter"
  if [[ -z "$api_key" ]]; then
    echo "Warning: Requires OpenRouter API key. Requests to Claude Code via OpenRouter may fail."
    echo "Set it with: cc-router api-key <your-key>"
  fi
  if [[ -n "${ANTHROPIC_MODEL:-}" ]]; then
    if $is_default; then
      echo "-> Active model: $ANTHROPIC_MODEL (default)"
    elif $is_dir_default; then
      echo "-> Active model: $ANTHROPIC_MODEL (dir default)"
    else
      echo "-> Active model: $ANTHROPIC_MODEL"
    fi
  fi
  [[ -n "${CC_MAX_OUTPUT_TOKENS:-}" ]] && echo "-> Max output tokens: $CC_MAX_OUTPUT_TOKENS"
  echo ""

  claude "${claude_args[@]}"
}

# ---- Subcommand: last -------------------------------------------------------

_cc_cmd_last() {
  local last_model
  last_model=$(_cc_get_last_model)

  if [[ -z "$last_model" ]]; then
    echo "No previous model found. Run 'cc-router' first to select a model."
    return 1
  fi

  # If the stored value is a numeric ID, resolve it to the actual model
  if [[ "$last_model" =~ ^[0-9]+$ ]]; then
    _cc_read_models
    if [[ -n "$ZSH_VERSION" ]]; then
      last_model="${_cc_models[$last_model]}"
    else
      last_model="${_cc_models[$((last_model - 1))]}"
    fi
    if [[ -z "$last_model" ]]; then
      echo "No model with ID $last_model found."
      return 1
    fi
  fi

  local pfile
  pfile=$(_cc_get_active_profile_file)

  # Verify the model still exists in the list
  if ! (command -v jq &>/dev/null && [[ -f "$pfile" ]] && jq -e --arg model "$last_model" '.models[] | select(.model == $model)' "$pfile" >/dev/null 2>&1); then
    echo "Warning: Last model '$last_model' is no longer in the model list."
    echo "Launching anyway..."
  fi

  _cc_launch "$last_model" false false "$@"
}

# ---- Subcommand: save --------------------------------------------------------
# Saves cc-router environment variables to the user's shell configuration file
# so they persist across sessions. Supports zsh (.zshrc), bash (.bashrc), and fish.

_cc_cmd_save() {
  local force=false
  local show_only=false
  local dry_run=false

  # Parse flags
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --force|-f) force=true ;;
      --show|-s) show_only=true ;;
      --dry-run) dry_run=true ;;
      *) echo "Unknown flag: $1"; return 1 ;;
    esac
    shift
  done

  # Load current configuration
  _cc_load_config
  _cc_read_defaults

  # Determine the default model to use
  local default_model="${_cc_defaults_global:-}"
  [[ -z "$default_model" ]] && default_model="${CC_LAST_MODEL:-}"
  [[ -z "$default_model" ]] && default_model=$(_cc_get_config "LAST_MODEL")

  # Get the OpenRouter API key
  local api_key="${OPENROUTER_API_KEY:-}"
  [[ -z "$api_key" ]] && api_key=$(_cc_get_config "OPENROUTER-API-KEY")
  [[ -z "$api_key" ]] && api_key=$(_cc_get_config "OPENROUTER_API_KEY")

  if [[ -z "$api_key" && "$show_only" == false && "$dry_run" == false ]]; then
    echo "Warning: Requires OpenRouter API key. Saving shell configuration without OpenRouter API key."
    echo "Set it with: cc-router api-key <your-key>"
    echo ""
  fi

  # Get max output tokens
  local max_tokens="${CC_MAX_OUTPUT_TOKENS:-}"
  [[ -z "$max_tokens" ]] && max_tokens=$(_cc_get_config "MAX_OUTPUT_TOKENS")

  # Get defaults for model aliases (opus, sonnet, haiku, etc.)
  local opus_model="${_cc_defaults_opus:-}"
  local sonnet_model="${_cc_defaults_sonnet:-}"
  local haiku_model="${_cc_defaults_haiku:-}"
  local subagent_model="${_cc_defaults_subagent:-}"
  local fast_model="${_cc_defaults_fast:-}"

  # Build the environment variable exports
  local exports=""

  # Core OpenRouter routing variables
  exports+="export ANTHROPIC_BASE_URL=\"https://openrouter.ai/api\"\n"
  exports+="export ANTHROPIC_AUTH_TOKEN=\"${api_key}\"\n"
  exports+="export ANTHROPIC_API_KEY=\"\"\n"

  # Default model
  if [[ -n "$default_model" ]]; then
    exports+="export ANTHROPIC_MODEL=\"${default_model}\"\n"
  fi

  # Max output tokens
  if [[ -n "$max_tokens" ]]; then
    exports+="export ANTHROPIC_MAX_OUTPUT_TOKENS=\"${max_tokens}\"\n"
  fi

  # Model alias defaults (if set)
  if [[ -n "$opus_model" ]]; then
    exports+="export ANTHROPIC_DEFAULT_OPUS_MODEL=\"${opus_model}\"\n"
  fi
  if [[ -n "$sonnet_model" ]]; then
    exports+="export ANTHROPIC_DEFAULT_SONNET_MODEL=\"${sonnet_model}\"\n"
  fi
  if [[ -n "$haiku_model" ]]; then
    exports+="export ANTHROPIC_DEFAULT_HAIKU_MODEL=\"${haiku_model}\"\n"
  fi
  if [[ -n "$subagent_model" ]]; then
    exports+="export ANTHROPIC_DEFAULT_SUBAGENT_MODEL=\"${subagent_model}\"\n"
  fi
  if [[ -n "$fast_model" ]]; then
    exports+="export ANTHROPIC_DEFAULT_FAST_MODEL=\"${fast_model}\"\n"
  fi

  # Detect shell and config file
  local shell_name=""
  local config_file=""
  local marker_start="# --- cc-router environment variables ---"
  local marker_end="# --- end cc-router environment variables ---"

  if [[ -n "$ZSH_VERSION" ]] || [[ "$SHELL" == */zsh ]]; then
    shell_name="zsh"
    config_file="$HOME/.zshrc"
  elif [[ -n "$BASH_VERSION" ]] || [[ "$SHELL" == */bash ]]; then
    shell_name="bash"
    config_file="$HOME/.bashrc"
  elif [[ -n "$FISH_VERSION" ]] || [[ "$SHELL" == */fish ]]; then
    shell_name="fish"
    config_file="$HOME/.config/fish/config.fish"
    marker_start="# --- cc-router environment variables ---"
    marker_end="# --- end cc-router environment variables ---"
  else
    # Default to bash if we can't detect
    shell_name="bash"
    config_file="$HOME/.bashrc"
  fi

  # For fish, use set -gx instead of export
  if [[ "$shell_name" == "fish" ]]; then
    exports=$(echo -e "$exports" | sed 's/^export /set -gx /')
  fi

  # If --show flag, just output the exports
  if [[ "$show_only" == true ]]; then
    echo -e "$exports"
    return 0
  fi

  # Dry-run mode
  if [[ "$dry_run" == true ]]; then
    local masked_exports
    masked_exports=$(echo -e "$exports" | sed -E 's/(AUTH_TOKEN=")[^"]*(")/\1***\2/; s/(set -gx ANTHROPIC_AUTH_TOKEN )[^\n]*/\1***/')
    echo "========================================================================="
    echo " [DRY-RUN] cc-router save simulation (no files modified)"
    echo "========================================================================="
    echo "Detected Shell:     $shell_name"
    echo "Target Config:      $config_file"
    echo ""
    echo "Section to write:"
    echo "$marker_start"
    echo "$masked_exports"
    echo "$marker_end"
    echo "========================================================================="
    return 0
  fi

  # Check if config file exists
  if [[ ! -f "$config_file" ]]; then
    echo "Config file $config_file does not exist. Create it first or use --show to see the variables."
    return 1
  fi

  # Check if cc-router section already exists
  if grep -qF "$marker_start" "$config_file" 2>/dev/null; then
    if [[ "$force" != true ]]; then
      echo "cc-router environment variables already exist in $config_file."
      echo "Use --force to overwrite, or --show to see what would be written."
      return 0
    fi
    # Remove existing section
    if [[ "$(uname -s)" == "Darwin" ]]; then
      sed -i '' "/$marker_start/,/$marker_end/d" "$config_file"
    else
      sed -i "/$marker_start/,/$marker_end/d" "$config_file"
    fi
  fi

  # Append the new section
  {
    echo ""
    echo "$marker_start"
    echo -e "$exports"
    echo "$marker_end"
  } >> "$config_file"

  echo "cc-router environment variables written to $config_file ($shell_name)"
  echo "Run 'exec \$SHELL' or restart your terminal to apply changes."
}

# ---- Subcommand: purge ------------------------------------------------------
# Completely resets cc-router to original factory defaults:
# 1. Removes custom profiles and resets default.json to initial models and defaults
# 2. Resets states.json (active_profile=default, seen_models=[], last_model_check=0)
# 3. Resets config.yaml (clearing saved OpenRouter and Artificial Analysis API keys)
# 4. Clears history.json, analysis.json, and any local .cc-router directory defaults
# 5. Removes environment variable blocks from shell config files (.zshrc, .bashrc, config.fish)
# 6. Unsets runtime environment variables in the active shell
# Requires explicit interactive confirmation (y/N) unless --force is provided.
# Supports --dry-run to simulate the purge without modifying any files.
_cc_cmd_purge() {
  local force=false
  local dry_run=false

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --force|-f) force=true ;;
      --dry-run)  dry_run=true ;;
      -h|--help)
        echo "Usage: cc-router purge [--force|-f] [--dry-run]"
        echo "Completely resets cc-router to factory default state."
        echo ""
        echo "Flags:"
        echo "  -f, --force    Bypass interactive confirmation"
        echo "  --dry-run      Simulate purge without deleting any files or variables"
        return 0
        ;;
      *)
        echo "Unknown flag: $1"
        return 1
        ;;
    esac
    shift
  done

  if [[ "$dry_run" == true ]]; then
    echo "========================================================================="
    echo " [DRY-RUN] cc-router purge simulation (no files modified)"
    echo "========================================================================="
    echo "Actions that would be performed:"
    echo "  1. Reset configuration in $CC_CONFIG_DIR:"
    echo "     - Remove all custom profiles in $CC_PROFILES_DIR/ (preserve reset default.json)"
    echo "     - Reset profiles/default.json to original 5 default models and defaults"
    echo "     - Reset states.json (active_profile='default', seen_models=[], last_model_check=0)"
    echo "     - Reset config.yaml (clear all API keys and custom settings)"
    echo "     - Clear history.json and analysis.json cache"
    echo "  2. Clean shell configuration files (remove cc-router environment block):"
    echo "     - $HOME/.zshrc, $HOME/.zprofile, $HOME/.bashrc, $HOME/.bash_profile, $HOME/.profile"
    echo "     - $HOME/.config/fish/config.fish"
    echo "  3. Unset runtime environment variables in current shell:"
    echo "     - OPENROUTER_API_KEY, ARTIFICIALANALYSIS_API_KEY, CC_ANALYSIS_API_KEY"
    echo "     - ANTHROPIC_BASE_URL, ANTHROPIC_AUTH_TOKEN, ANTHROPIC_MODEL, etc."
    echo "========================================================================="
    return 0
  fi

  if [[ "$force" != true ]]; then
    echo "========================================================================="
    echo " ⚠️  WARNING: CC-ROUTER FACTORY RESET (PURGE)"
    echo "========================================================================="
    echo "This operation will permanently delete:"
    echo "  • All custom profiles, notes, tags, and favorites"
    echo "  • Saved API keys (OpenRouter and Artificial Analysis)"
    echo "  • Execution history and analysis cache"
    echo "  • Persisted environment variables from your shell configuration files"
    echo ""
    printf "Are you sure you want to proceed? [y/N]: "
    read -r confirmation
    case "$confirmation" in
      [yY]|[yY][eE][sS])
        ;;
      *)
        echo "Purge cancelled. No changes were made."
        return 0
        ;;
    esac
  fi

  echo ""
  echo "Purging cc-router configuration..."

  # 1. Reset profiles directory: delete all json except default.json, then reinitialize default.json
  mkdir -p "$CC_PROFILES_DIR"
  for pfile in "$CC_PROFILES_DIR"/*.json; do
    [[ -f "$pfile" ]] && rm -f "$pfile"
  done

  local now_iso
  now_iso=$(date -u +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || date +"%Y-%m-%dT%H:%M:%SZ")
  cat > "$CC_PROFILES_DIR/default.json" << EOF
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

  # 2. Reset states.json
  cat > "$CC_STATES_FILE" << EOF
{
  "active_profile": "default",
  "seen_models": [],
  "last_model_check": 0
}
EOF

  # 3. Reset config.yaml
  cat > "$CC_CONFIG_FILE" << 'EOF'
openrouter-api-key:
artificialanalysis-api-key:
EOF

  # 4. Clear history.json, analysis.json, and legacy files
  echo "[]" > "$CC_HISTORY_FILE"
  echo "{}" > "$CC_ANALYSIS_CACHE"
  rm -f "$CC_CONFIG_DIR/models.json" "$CC_CONFIG_DIR/default.json" "$CC_CONFIG_DIR/seen_models.json" "$CC_CONFIG_DIR/active-profile" "$CC_CONFIG_DIR/last_model_check"

  # 5. Remove persisted environment variable block from shell configs
  local shell_configs=(
    "$HOME/.zshrc"
    "$HOME/.zprofile"
    "$HOME/.bashrc"
    "$HOME/.bash_profile"
    "$HOME/.profile"
    "$HOME/.config/fish/config.fish"
  )
  local marker_start="# --- cc-router environment variables ---"
  local marker_end="# --- end cc-router environment variables ---"

  for cfg in "${shell_configs[@]}"; do
    if [[ -f "$cfg" ]] && grep -qF "$marker_start" "$cfg" 2>/dev/null; then
      if [[ "$(uname -s)" == "Darwin" ]]; then
        sed -i '' "/$marker_start/,/$marker_end/d" "$cfg" 2>/dev/null || true
      else
        sed -i "/$marker_start/,/$marker_end/d" "$cfg" 2>/dev/null || true
      fi
    fi
  done

  # 6. Unset runtime environment variables
  unset OPENROUTER_API_KEY
  unset ARTIFICIALANALYSIS_API_KEY
  unset CC_ANALYSIS_API_KEY
  unset CC_ANALYSIS_CACHE_TTL
  unset CC_MAX_OUTPUT_TOKENS
  unset ANTHROPIC_BASE_URL
  unset ANTHROPIC_AUTH_TOKEN
  unset ANTHROPIC_API_KEY
  unset ANTHROPIC_MODEL
  unset ANTHROPIC_MAX_OUTPUT_TOKENS
  unset ANTHROPIC_DEFAULT_OPUS_MODEL
  unset ANTHROPIC_DEFAULT_SONNET_MODEL
  unset ANTHROPIC_DEFAULT_HAIKU_MODEL
  unset ANTHROPIC_DEFAULT_SUBAGENT_MODEL
  unset ANTHROPIC_DEFAULT_FAST_MODEL
  unset _cc_analysis_json

  # 7. Reload internal caches
  _cc_read_models
  _cc_read_defaults

  echo "✓ Purge completed successfully."
  echo "  • Configuration and profiles restored to original factory defaults."
  echo "  • API keys, history, and cache have been cleared."
  echo "  • Shell configuration files have been cleaned."
}

function cc-router() {
  _cc_ensure_models_file
  _cc_ensure_defaults_file
  _cc_ensure_history_file
  _cc_ensure_profiles_dir
  _cc_load_config

  # Periodic verification of new models from Artificial Analysis
  _cc_check_new_models "$@"

  local action="${1:-}"
  [[ $# -gt 0 ]] && shift

  case "$action" in
    api-key)
      _cc_cmd_api_key "$@"
      ;;

    analysis-key)
      _cc_cmd_analysis_key "$@"
      ;;

    check-models|check-new|check-updates|alert)
      _cc_cmd_check_models "$@"
      ;;

    add)
      _cc_cmd_add "$@"
      ;;

    rm|del|remove)
      _cc_cmd_remove "$@"
      ;;

    list|ls)
      _cc_cmd_list "$@"
      ;;

    default)
      _cc_cmd_default "$@"
      ;;

    max-output)
      _cc_cmd_max_output "$1"
      ;;

    models)
      _cc_cmd_models "$@"
      ;;

    cache-ttl)
      _cc_cmd_cache_ttl "$1"
      ;;

    update)
      _cc_cmd_update
      ;;

    compare)
      _cc_cmd_compare "$@"
      ;;

    cost)
      _cc_cmd_cost "$@"
      ;;

    bench)
      _cc_cmd_bench "$@"
      ;;

    profile|profiles)
      _cc_cmd_profile "$@"
      ;;

    export)
      _cc_cmd_export "$@"
      ;;

    import)
      _cc_cmd_import "$@"
      ;;

    history)
      _cc_cmd_history "$@"
      ;;

    note)
      _cc_cmd_note "$@"
      ;;

    fav)
      _cc_cmd_fav "$@"
      ;;

    tag|tags)
      _cc_cmd_tag "$@"
      ;;

    last)
      _cc_cmd_last "$@"
      ;;

    save)
      _cc_cmd_save "$@"
      ;;

    purge|reset)
      _cc_cmd_purge "$@"
      ;;

    help|h|--help|-h)
      _cc_cmd_help
      ;;

    *)
      # Fallback branch: model parameter, ID, flags or default launch
      local raw_args=()
      [[ -n "$action" ]] && raw_args+=("$action")
      raw_args+=("$@")

      local dry_run=false
      local target_model_arg=""
      local forward_args=()

      for arg in "${raw_args[@]}"; do
        if [[ "$arg" == "--dry-run" ]]; then
          dry_run=true
        elif [[ -z "$target_model_arg" && ("$arg" =~ ^[0-9]+$ || "$arg" == */*) ]]; then
          target_model_arg="$arg"
        else
          forward_args+=("$arg")
        fi
      done

      local selected_model=""
      local is_default=false
      local is_dir_default=false

      if [[ -n "$target_model_arg" ]]; then
        if [[ "$target_model_arg" =~ ^[0-9]+$ ]]; then
          _cc_read_models
          if [[ -n "$ZSH_VERSION" ]]; then
            selected_model="${_cc_models[$target_model_arg]}"
          else
            selected_model="${_cc_models[$((target_model_arg - 1))]}"
          fi
          if [[ -z "$selected_model" ]]; then
            echo "No model with ID $target_model_arg."
            return 1
          fi
        elif [[ "$target_model_arg" == */* ]]; then
          selected_model="$target_model_arg"
        fi
      else
        # If there are unknown non-flag arguments and no model matched
        if [[ -n "$action" && "$action" != "--dry-run" && ! "$action" =~ ^[0-9]+$ && "$action" != */* && "$action" != -* ]]; then
          echo "Unknown command: $action"
          echo "Run 'cc-router help' for usage."
          return 1
        fi

        # Check for a directory-specific default first (.cc-router file)
        local dir_default
        if [[ -f "$PWD/.cc-router" ]]; then
          dir_default=$(cat "$PWD/.cc-router")
          if [[ -n "$dir_default" ]]; then
            selected_model="$dir_default"
            is_dir_default=true
          fi
        fi

        # If no directory default, check for global default in defaults file
        if [[ -z "$selected_model" ]]; then
          local default_model
          default_model=$(_cc_get_default "global")
          if [[ -n "$default_model" ]]; then
            selected_model="$default_model"
            is_default=true
          else
            _cc_interactive_select
            selected_model="$_cc_selected_model"
            [[ -z "$selected_model" ]] && return 1
          fi
        fi
      fi

      local launch_flags=()
      [[ "$dry_run" == true ]] && launch_flags+=("--dry-run")
      _cc_launch "$selected_model" "$is_default" "$is_dir_default" "${launch_flags[@]}" "${forward_args[@]}"
      ;;
  esac
}

# ---- Autocompletion for Zsh (Native) and Bash ------------------------------

# Native Zsh completion implementation
_cc_router_zsh() {
  local curcontext="$curcontext" state line
  typeset -A opt_args

  local -a subcommands
  subcommands=(
    'add:Add a model to the saved list'
    'rm:Remove a model by name or ID'
    'remove:Remove a model by name or ID'
    'del:Remove a model by name or ID'
    'list:List saved models'
    'ls:List saved models'
    'default:Set or show default models per category'
    'api-key:Set or view OpenRouter API key'
    'analysis-key:Set or view Artificial Analysis API key'
    'cache-ttl:Set or view cache TTL for analysis data'
    'max-output:Set or view max output tokens'
    'models:List latest models per provider'
    'cost:Estimate cost for token usage'
    'history:View model usage history'
    'last:Relaunch last used model'
    'export:Export configuration to JSON'
    'import:Import configuration from JSON'
    'save:Save env vars to shell configuration'
    'note:Manage model notes'
    'fav:Manage favorite models'
    'tag:Manage tags per model'
    'tags:Manage tags per model'
    'bench:Benchmark active or specified model'
    'compare:Side-by-side comparison of 2 models'
    'profile:Manage isolated context profiles'
    'profiles:Manage isolated context profiles'
    'check-models:Check for newly released models from Artificial Analysis'
    'update:Pull latest changes from git'
    'purge:Reset all configurations and profiles to factory defaults'
    'help:Show help message'
  )

  _cc_zsh_models() {
    _cc_read_models
    local -a m_list
    for m in "${_cc_models[@]}"; do
      [[ -n "$m" ]] && m_list+=("$m")
    done
    _describe -t models 'saved models' m_list
  }

  _cc_zsh_profiles() {
    local -a p_list
    if [[ -d "$CC_PROFILES_DIR" ]]; then
      for f in "$CC_PROFILES_DIR"/*.json; do
        [[ -f "$f" ]] && p_list+=("$(basename "$f" .json)")
      done
    fi
    _describe -t profiles 'profiles' p_list
  }

  _cc_zsh_tags() {
    local -a t_list
    local pfile
    pfile=$(_cc_get_active_profile_file)
    if [[ -f "$pfile" ]] && command -v jq &>/dev/null; then
      t_list=("${(@f)$(jq -r '.models[].tags[]?' "$pfile" 2>/dev/null | sort -u)}")
    fi
    _describe -t tags 'tags' t_list
  }

  _arguments -C \
    '--dry-run[Simulate command without executing]' \
    '(-h --help)'{-h,--help}'[Show help message]' \
    '1: :->cmd' \
    '*:: :->args' && return 0

  case "$state" in
    cmd)
      _describe -t subcommands 'commands' subcommands
      _cc_zsh_models
      _cc_zsh_profiles
      ;;
    args)
      case "$words[1]" in
        add)
          _arguments \
            '--no-validate[Skip OpenRouter validation]' \
            '--note[Attach a note]:note text:' \
            '--fav[Mark as favorite]' \
            '--tag[Add tag]:tag name:' \
            '--dry-run[Simulate adding model]' \
            '*:model slug:'
          ;;
        rm|remove|del)
          _arguments \
            '--dry-run[Simulate removing model]' \
            '*:saved model:_cc_zsh_models'
          ;;
        list|ls)
          _arguments \
            '(-v --verbose)'{-v,--verbose}'[Show full metric columns]' \
            '(-c --compact)'{-c,--compact}'[Compact one-line format]' \
            '(-r --raw)'{-r,--raw}'[Raw JSON output]' \
            '--order-by-agentic[Sort by agentic capabilities]' \
            '--order-by-coding[Sort by coding score]' \
            '--order-by-speed[Sort by speed]' \
            '--order-by-price[Sort by cheapest price/M tokens]' \
            '--order-by-tokens-per-sec[Sort by output speed]' \
            '--order-by-intelligence[Sort by intelligence index]'
          ;;
        default)
          _arguments \
            '--opus[Set default Opus-tier model]' \
            '--sonnet[Set default Sonnet-tier model]' \
            '--haiku[Set default Haiku-tier model]' \
            '--subagent[Set default subagent model]' \
            '--fast[Set default fast model]' \
            '--dir[Set directory default in .cc-router]' \
            '--dry-run[Simulate setting default]' \
            '*:model:_cc_zsh_models'
          ;;
        compare)
          _arguments \
            '1:first model:_cc_zsh_models' \
            '2:second model:_cc_zsh_models'
          ;;
        bench)
          _arguments \
            '(-m --model)'{-m,--model}'[Model to benchmark]:model:_cc_zsh_models' \
            '(-p --prompt)'{-p,--prompt}'[Prompt text]:prompt string:' \
            '(-n --iterations)'{-n,--iterations}'[Iteration count]:number of runs:'
          ;;
        cost)
          _arguments \
            '(-t --tokens)'{-t,--tokens}'[Estimate cost for token count]:tokens:'
          ;;
        history)
          _arguments \
            '(-n --limit)'{-n,--limit}'[Limit number of entries]:limit:' \
            '--all[Show full history]'
          ;;
        last)
          _arguments \
            '--dry-run[Simulate launching last model]'
          ;;
        save)
          _arguments \
            '(-f --force)'{-f,--force}'[Overwrite existing configuration]' \
            '(-s --show)'{-s,--show}'[Preview what would be written]' \
            '--dry-run[Simulate saving configuration]'
          ;;
        profile|profiles)
          local -a prof_actions
          prof_actions=(
            'list:List all saved profiles'
            'load:Switch to profile'
            'switch:Switch to profile'
            'save:Save current setup as profile'
            'show:Display models and defaults for profile'
            'rm:Delete a profile'
            'delete:Delete a profile'
            'current:Show active profile name'
            'rename:Rename a profile'
            'copy:Duplicate a profile'
          )
          if (( CURRENT == 2 )); then
            _describe -t prof_actions 'profile actions' prof_actions
            _cc_zsh_profiles
          else
            case "$words[2]" in
              load|switch|show|rm|delete|del|remove|use)
                _cc_zsh_profiles
                ;;
              rename|mv|copy|cp|clone)
                _cc_zsh_profiles
                ;;
            esac
          fi
          ;;
        fav)
          local -a fav_actions
          fav_actions=('list:List favorite models' 'add:Add model to favorites' 'remove:Remove model from favorites' 'rm:Remove model from favorites' 'delete:Remove model from favorites' 'toggle:Toggle favorite status')
          if (( CURRENT == 2 )); then
            _describe -t fav_actions 'favorite actions' fav_actions
            _cc_zsh_models
          else
            _cc_zsh_models
          fi
          ;;
        note)
          local -a note_actions
          note_actions=('list:List model notes' 'add:Add or update note' 'remove:Remove note' 'rm:Remove note' 'delete:Remove note')
          if (( CURRENT == 2 )); then
            _describe -t note_actions 'note actions' note_actions
          fi
          ;;
        tag|tags)
          local -a tag_actions
          tag_actions=('list:List model tags' 'add:Add tags to model' 'remove:Remove tags from model' 'rm:Remove tags from model' 'delete:Remove tags from model')
          if (( CURRENT == 2 )); then
            _describe -t tag_actions 'tag actions' tag_actions
            _cc_zsh_models
          elif (( CURRENT == 3 )); then
            _cc_zsh_models
          else
            _cc_zsh_tags
          fi
          ;;
        models)
          _arguments \
            '-c[Count per provider]:number:' \
            '--all[Show all providers]' \
            '(-a --add)'{-a,--add}'[Add model by index]:index:'
          ;;
        purge|reset)
          _arguments \
            '(-f --force)'{-f,--force}'[Bypass confirmation]' \
            '--dry-run[Simulate purge]'
          ;;
        export)
          _arguments \
            '(-o --output)'{-o,--output}'[Output file]:file:_files'
          ;;
        import)
          _arguments \
            '(-i --input)'{-i,--input}'[Input JSON file]:file:_files'
          ;;
        *)
          _cc_zsh_models
          ;;
      esac
      ;;
  esac
}

# Bash completion implementation (compgen fallback)
_cc_router_completions() {
  local cur prev words cword
  cur="${COMP_WORDS[COMP_CWORD]}"
  prev="${COMP_WORDS[COMP_CWORD-1]}"
  cword=$COMP_CWORD

  local commands=(
    "add" "rm" "remove" "del" "list" "ls" "default" "api-key"
    "analysis-key" "cache-ttl" "max-output" "models" "cost"
    "history" "last" "export" "import" "save" "note" "fav"
    "tag" "tags" "bench" "compare" "profile" "profiles" "check-models" "update" "purge" "help"
  )

  # Helper to retrieve saved models
  _cc_comp_models() {
    _cc_read_models
    printf '%s\n' "${_cc_models[@]}"
  }

  # Helper to retrieve profiles
  _cc_comp_profiles() {
    if [[ -d "$CC_PROFILES_DIR" ]]; then
      for f in "$CC_PROFILES_DIR"/*.json; do
        [[ -f "$f" ]] && basename "$f" .json
      done
    fi
  }

  # Helper to retrieve tags
  _cc_comp_tags() {
    local pfile
    pfile=$(_cc_get_active_profile_file)
    if [[ -f "$pfile" ]] && command -v jq &>/dev/null; then
      jq -r '.models[].tags[]?' "$pfile" 2>/dev/null | sort -u
    fi
  }

  # 1. First argument: subcommands, direct model slug, profile, or flags
  if (( cword == 1 )); then
    local candidates=("${commands[@]}" "$(_cc_comp_models)" "$(_cc_comp_profiles)" "--dry-run" "--help" "-h")
    COMPREPLY=( $(compgen -W "${candidates[*]}" -- "$cur") )
    return 0
  fi

  local main_cmd="${COMP_WORDS[1]}"

  case "$main_cmd" in
    add)
      if [[ "$cur" == -* ]]; then
        COMPREPLY=( $(compgen -W "--no-validate --note --fav --tag --dry-run" -- "$cur") )
      fi
      ;;

    rm|del|remove)
      if [[ "$cur" == -* ]]; then
        COMPREPLY=( $(compgen -W "--dry-run" -- "$cur") )
      else
        COMPREPLY=( $(compgen -W "$(_cc_comp_models) --dry-run" -- "$cur") )
      fi
      ;;

    list|ls)
      COMPREPLY=( $(compgen -W "--verbose -v --raw -r --compact -c --order-by-agentic --order-by-coding --order-by-speed --order-by-price --order-by-tokens-per-sec --order-by-intelligence" -- "$cur") )
      ;;

    default)
      if [[ "$cur" == -* ]]; then
        COMPREPLY=( $(compgen -W "--opus --sonnet --haiku --subagent --fast --dir --dry-run" -- "$cur") )
      else
        COMPREPLY=( $(compgen -W "$(_cc_comp_models) --dry-run" -- "$cur") )
      fi
      ;;

    compare)
      COMPREPLY=( $(compgen -W "$(_cc_comp_models)" -- "$cur") )
      ;;

    bench)
      case "$prev" in
        -m|--model)
          COMPREPLY=( $(compgen -W "$(_cc_comp_models)" -- "$cur") )
          ;;
        *)
          if [[ "$cur" == -* ]]; then
            COMPREPLY=( $(compgen -W "-m --model -p --prompt -n --iterations" -- "$cur") )
          else
            COMPREPLY=( $(compgen -W "$(_cc_comp_models)" -- "$cur") )
          fi
          ;;
      esac
      ;;

    cost)
      COMPREPLY=( $(compgen -W "--tokens -t" -- "$cur") )
      ;;

    history)
      COMPREPLY=( $(compgen -W "-n --limit --all" -- "$cur") )
      ;;

    last)
      COMPREPLY=( $(compgen -W "--dry-run" -- "$cur") )
      ;;

    save)
      COMPREPLY=( $(compgen -W "--force -f --show -s --dry-run" -- "$cur") )
      ;;

    profile|profiles)
      local prof_subcmds="list load switch save show rm delete current rename copy"
      case "$prev" in
        load|switch|use|show|view|info|rm|delete|del|remove)
          COMPREPLY=( $(compgen -W "$(_cc_comp_profiles) --dry-run" -- "$cur") )
          ;;
        rename|mv|copy|cp|clone)
          COMPREPLY=( $(compgen -W "$(_cc_comp_profiles) --dry-run" -- "$cur") )
          ;;
        *)
          COMPREPLY=( $(compgen -W "$prof_subcmds $(_cc_comp_profiles) --dry-run" -- "$cur") )
          ;;
      esac
      ;;

    note)
      COMPREPLY=( $(compgen -W "list add remove" -- "$cur") )
      ;;

    fav)
      COMPREPLY=( $(compgen -W "list add remove rm delete toggle $(_cc_comp_models)" -- "$cur") )
      ;;

    tag|tags)
      COMPREPLY=( $(compgen -W "list add remove $(_cc_comp_models) $(_cc_comp_tags)" -- "$cur") )
      ;;

    models)
      COMPREPLY=( $(compgen -W "-c --all -a --add" -- "$cur") )
      ;;

    purge|reset)
      COMPREPLY=( $(compgen -W "--force -f --dry-run" -- "$cur") )
      ;;

    export)
      COMPREPLY=( $(compgen -W "-o --output" -- "$cur") )
      ;;

    import)
      case "$prev" in
        -i|--input)
          COMPREPLY=( $(compgen -f -- "$cur") )
          ;;
        *)
          COMPREPLY=( $(compgen -W "-i --input" -- "$cur") )
          ;;
      esac
      ;;
  esac
}

# Auto-register shell completions on source
if [[ -n "$ZSH_VERSION" ]]; then
  if ! (( $+functions[compdef] )); then
    autoload -Uz compinit && compinit -u -C 2>/dev/null || compinit -u 2>/dev/null || compinit 2>/dev/null
  fi
  if (( $+functions[compdef] )); then
    compdef _cc_router_zsh cc-router 2>/dev/null || true
  fi
elif [[ -n "$BASH_VERSION" ]]; then
  complete -F _cc_router_completions cc-router 2>/dev/null || true
fi