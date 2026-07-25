#!/usr/bin/env bash
# =============================================================================
# cc-router — OpenRouter model selector & launcher for Claude Code
# =============================================================================
# This script lets you manage a list of OpenRouter models and launch Claude
# Code (the `claude` CLI) routed through OpenRouter with the selected model.
#
# Usage:
#   cc-router                        Interactive model picker, then launch
#   cc-router <model> [args...]      Launch directly with the given model
#   cc-router add <provider/model>   Add a model to the saved list
#   cc-router rm  <model|id>         Remove a model by name or list ID
#   cc-router list [flags]           List saved models (shows stable IDs)
#   cc-router api-key <key>          Set the OpenRouter API key
#   cc-router analysis-key <key>     Set the Artificial Analysis API key
#   cc-router default [flags]    Set default models per category
#   cc-router max-output <tokens>    Set max output tokens for Claude
#   cc-router help                   Show this help message
#
# Dependencies: claude (Claude Code CLI)
# =============================================================================

# ---- Configuration ----------------------------------------------------------

# Config file for persistent settings (API key, defaults, max tokens)
export CC_CONFIG_FILE="$HOME/.config/cc-router.conf"

# Path to the file where saved model identifiers are stored
export CC_MODELS_FILE="$HOME/.config/openrouter-models.txt"

# Cache for Artificial Analysis API data (avoids rate-limiting)
if [[ -z "${CC_ANALYSIS_CACHE:-}" ]]; then
  CC_ANALYSIS_CACHE="$HOME/.config/cc-router-analysis.json"
  readonly CC_ANALYSIS_CACHE
fi
if [[ -z "${CC_ANALYSIS_CACHE_TTL:-}" ]]; then
  CC_ANALYSIS_CACHE_TTL=600  # 10 minutes in seconds
  readonly CC_ANALYSIS_CACHE_TTL
fi

# Default models that are seeded on first run
if [[ -z "${CC_DEFAULT_MODELS:-}" ]]; then
  CC_DEFAULT_MODELS=(
    "anthropic/claude-fable-5"
    "anthropic/claude-opus-5"
    "openai/gpt-5.6-sol"
    "openai/gpt-5.6-terra"
    "openrouter/auto"
  )
  readonly CC_DEFAULT_MODELS
fi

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

# ---- Config file helpers ----------------------------------------------------

# Load config file into shell variables (simple KEY=VALUE format).
# Skips comments and blank lines.
_cc_load_config() {
  if [[ -f "$CC_CONFIG_FILE" ]]; then
    # Source the config file safely (only allows KEY=VALUE lines)
    set -a
    # shellcheck source=/dev/null
    source "$CC_CONFIG_FILE"
    set +a
  fi
}

# Write a key=value pair to the config file, updating if it exists.
_cc_set_config() {
  local key="$1" value="$2"
  mkdir -p "$(dirname "$CC_CONFIG_FILE")"
  if [[ -f "$CC_CONFIG_FILE" ]] && grep -q "^${key}=" "$CC_CONFIG_FILE" 2>/dev/null; then
    # Update existing key (cross-platform sed)
    if [[ "$(uname -s)" == "Darwin" ]]; then
      sed -i '' "s|^${key}=.*|${key}=${value}|" "$CC_CONFIG_FILE"
    else
      sed -i "s|^${key}=.*|${key}=${value}|" "$CC_CONFIG_FILE"
    fi
  else
    echo "${key}=${value}" >> "$CC_CONFIG_FILE"
  fi
}

# Get a config value by key.
_cc_get_config() {
  local key="$1"
  if [[ -f "$CC_CONFIG_FILE" ]]; then
    grep "^${key}=" "$CC_CONFIG_FILE" 2>/dev/null | head -1 | cut -d= -f2-
  fi
}

# ---- Artificial Analysis API integration ------------------------------------

# Dependencies: curl, jq (for JSON parsing)

# Fetch the Artificial Analysis models JSON, caching for 10 minutes.
# Sets the global variable `_cc_analysis_json` to the raw JSON string.
# Returns 0 on success, 1 on failure (API key missing, network error, etc.).
_cc_analysis_fetch() {
  local api_key
  api_key=$(_cc_get_config "CC_ANALYSIS_API_KEY")

  if [[ -z "$api_key" ]]; then
    return 1  # No API key configured — silent fail, caller decides what to do
  fi

  # Check cache freshness
  if [[ -f "$CC_ANALYSIS_CACHE" ]]; then
    local cache_age now
    now=$(date +%s)
    if [[ "$(uname -s)" == "Darwin" ]]; then
      cache_age=$(( now - $(stat -f %m "$CC_ANALYSIS_CACHE" 2>/dev/null || echo 0) ))
    else
      cache_age=$(( now - $(stat -c %Y "$CC_ANALYSIS_CACHE" 2>/dev/null || echo 0) ))
    fi
    if (( cache_age < CC_ANALYSIS_CACHE_TTL )); then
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

  # Use jq to find the model whose slug contains the normalized name,
  # then extract the requested field.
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
    current=$(_cc_get_config "CC_ANALYSIS_API_KEY")
    if [[ -n "$current" ]]; then
      echo "Current analysis API key: ${current:0:12}...${current: -4}"
    else
      echo "No analysis API key set."
      echo "Usage: cc-router analysis-key <your-api-key>"
      echo "Get a key at: https://artificialanalysis.ai"
    fi
    return 0
  fi

  _cc_set_config "CC_ANALYSIS_API_KEY" "$key"
  # Invalidate cache so next fetch uses the new key
  rm -f "$CC_ANALYSIS_CACHE"
  echo "Analysis API key saved. Cache cleared."
}

# ---- Helper: ensure the models file exists ----------------------------------

_cc_ensure_models_file() {
  if [[ -f "$CC_MODELS_FILE" ]]; then
    return 0
  fi

  mkdir -p "$(dirname "$CC_MODELS_FILE")"

  # Write default models to the file
  printf '%s\n' "${CC_DEFAULT_MODELS[@]}" > "$CC_MODELS_FILE"
}

# ---- Helper: read models file into an array (cross-shell) -------------------

# Reads $CC_MODELS_FILE into the global array `_cc_models`, skipping blank lines.
_cc_read_models() {
  _cc_models=()

  if [[ -n "$ZSH_VERSION" ]]; then
    _cc_models=("${(@f)$(< "$CC_MODELS_FILE")}")
  else
    while IFS= read -r line; do
      _cc_models+=("$line")
    done < "$CC_MODELS_FILE"
  fi
}

# ---- Persistent model ID management -----------------------------------------
# Each model's ID is simply its line number in $CC_MODELS_FILE.
# This is stable per-session and user-editable by reordering the file.

# Get the stable numeric ID (1-based line number) for a model slug.
_cc_model_id() {
  grep -nF "$1" "$CC_MODELS_FILE" 2>/dev/null | head -1 | cut -d: -f1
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
    current=$(_cc_get_config "OPENROUTER_API_KEY")
    if [[ -n "$current" ]]; then
      echo "Current API key: ${current:0:12}...${current: -4}"
    else
      echo "No API key set. Use: cc-router api-key <your-key>"
    fi
    return 0
  fi

  _cc_set_config "OPENROUTER_API_KEY" "$key"
  export OPENROUTER_API_KEY="$key"
  echo "API key saved."
}

# ---- Subcommand: add --------------------------------------------------------

_cc_cmd_add() {
  local new_model="$1"

  if [[ -z "$new_model" ]]; then
    echo "Usage: cc-router add \"provider/model\""
    return 1
  fi

  if grep -qxF "$new_model" "$CC_MODELS_FILE"; then
    echo "Model '$new_model' is already in the list."
  else
    echo "$new_model" >> "$CC_MODELS_FILE"
    echo "Model '$new_model' added successfully."
  fi
}

# ---- Subcommand: remove -----------------------------------------------------

_cc_cmd_remove() {
  local target="$1"

  if [[ -z "$target" ]]; then
    echo "Usage: cc-router rm <model|id>"
    echo "  Example: cc-router rm openai/gpt-5.6-sol"
    echo "           cc-router rm 2  (stable model ID)"
    return 1
  fi

  # If target is a number, resolve it via line number in the models file
  if [[ "$target" =~ ^[0-9]+$ ]]; then
    local resolved
    resolved=$(sed -n "${target}p" "$CC_MODELS_FILE" 2>/dev/null)
    if [[ -z "$resolved" ]]; then
      echo "No model with ID $target."
      return 1
    fi
    target="$resolved"
  fi

  if ! grep -qxF "$target" "$CC_MODELS_FILE"; then
    echo "Model '$target' not found in the list."
    return 1
  fi

  local tmp_file
  tmp_file=$(mktemp)
  grep -vxF "$target" "$CC_MODELS_FILE" > "$tmp_file" \
    && mv "$tmp_file" "$CC_MODELS_FILE"
  echo "Model '$target' removed."
}

# ---- Subcommand: list -------------------------------------------------------

_cc_cmd_list() {
  local mode="normal"  # normal, verbose, raw
  local order_by=""    # agentic, coding, speed, price, tokens_per_sec, intelligence
  local has_analysis=0
  local idx m provider cat price tps intel coding_idx math_idx
  local score field_val id_label
  local price_in price_out ttft tfa
  local mmlu gpqa hle lcb scicode math500 aime aime25
  local ifbench lcr tb_hard tb_v2 tau2 tau_bank
  typeset -a display_models

  # Parse flags
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --verbose|-v)  mode="verbose" ;;
      --raw|-r)      mode="raw" ;;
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

  case "$mode" in
    raw)
      cat "$CC_MODELS_FILE"
      return 0
      ;;

    verbose)
      echo "Saved models ($CC_MODELS_FILE):"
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
        echo ""
        ((idx++))
      done
      ;;

    normal)
      echo "Saved models ($CC_MODELS_FILE):"
      if (( has_analysis )); then
        echo "====================================================================================================="
        printf "%-10s %-35s %-12s %-10s %-10s %-10s %-10s\n" \
          "ID" "MODEL" "PROVIDER" "PRICE/M" "TOK/S" "INTEL" "CODING"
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
          printf "%-10s %-35s %-12s %-10s %-10s %-10s %-10s\n" \
            "$id_label" "${m#*/}" "$provider" "$price" "$tps" "$intel" "$coding_idx"
          ((idx++))
        done
      else
        echo "=============================================================================="
        printf "%-10s %-45s %-15s %-10s\n" "ID" "MODEL" "PROVIDER" "CATEGORY"
        echo "------------------------------------------------------------------------------"

        idx=1
        for m in "${_cc_models[@]}"; do
          [[ -z "$m" ]] && continue
          provider="${m%%/*}"
          cat=$(_cc_model_category "$m")
          id_label=$(_cc_model_id "$m")
          printf "%-10s %-45s %-15s %-10s\n" "$id_label" "${m#*/}" "$provider" "$cat"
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
    echo "  global:   $(_cc_get_config "CC_DEFAULT_GLOBAL")"
    echo "  opus:     $(_cc_get_config "CC_DEFAULT_OPUS")"
    echo "  sonnet:   $(_cc_get_config "CC_DEFAULT_SONNET")"
    echo "  haiku:    $(_cc_get_config "CC_DEFAULT_HAIKU")"
    echo "  subagent: $(_cc_get_config "CC_DEFAULT_SUBAGENT")"
    echo "  fast:     $(_cc_get_config "CC_DEFAULT_FAST")"
    echo ""
    echo "Usage: cc-router default [--opus|--sonnet|--haiku|--subagent|--fast] <provider/model>"
    return 0
  fi

  # Validate model exists in the list
  if ! grep -qxF "$model" "$CC_MODELS_FILE"; then
    echo "Warning: '$model' is not in the model list. Add it first with: cc-router add \"$model\""
  fi

  local config_key
  case "$category" in
    global)   config_key="CC_DEFAULT_GLOBAL" ;;
    opus)     config_key="CC_DEFAULT_OPUS" ;;
    sonnet)   config_key="CC_DEFAULT_SONNET" ;;
    haiku)    config_key="CC_DEFAULT_HAIKU" ;;
    subagent) config_key="CC_DEFAULT_SUBAGENT" ;;
    fast)     config_key="CC_DEFAULT_FAST" ;;
  esac

  _cc_set_config "$config_key" "$model"
  echo "Default for '$category' set to: $model"
}

# ---- Subcommand: max-output -------------------------------------------------

_cc_cmd_max_output() {
  local tokens="$1"

  if [[ -z "$tokens" ]]; then
    local current
    current=$(_cc_get_config "CC_MAX_OUTPUT_TOKENS")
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
    default_model=$(_cc_get_config "CC_DEFAULT_GLOBAL")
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

  _cc_set_config "CC_MAX_OUTPUT_TOKENS" "$tokens"
  echo "Max output tokens set to: $tokens"
}

# ---- Subcommand: models ----------------------------------------------------

# List the latest models per provider from the Artificial Analysis API.
# Outputs YAML-like format grouped by provider.
# Usage: cc-router models [-c <number>]
_cc_cmd_models() {
  local count=3
  local show_all=0

  while [[ $# -gt 0 ]]; do
    case "$1" in
      -c) count="$2"; shift 2 ;;
      --all) show_all=1; shift ;;
      *) echo "Unknown flag: $1"; return 1 ;;
    esac
  done

  if ! _cc_analysis_fetch 2>/dev/null; then
    echo "Error: analysis API key not configured."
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
        echo "    - $clean"
        prev_clean="$clean"
        ;;
    esac
  done < "$tmp_output"

  rm -f "$tmp_output"
}

_cc_cmd_help() {
  cat << 'HELP'
cc-router — OpenRouter model selector & launcher for Claude Code

USAGE:
  cc-router                              Interactive model picker → launch
  cc-router <provider/model> [args...]   Launch directly with the given model
  cc-router add <provider/model>         Add a model to the saved list
  cc-router rm  <model|position>         Remove a model by name or list position
  cc-router list [flags]                 List saved models
  cc-router api-key [<key>]              View or set the OpenRouter API key
  cc-router analysis-key [<key>]         View or set the Artificial Analysis API key
  cc-router default [flags] [model]  View or set default models per category
  cc-router max-output [<tokens>]        View or set max output tokens
  cc-router models [-c <n>]              List latest N models per provider (needs analysis-key)
  cc-router help                         Show this help message

LIST FLAGS:
  --verbose                Show provider, price, speed, and intelligence columns
  --raw                    Print raw model list (no formatting)
  --order-by-agentic       Show agentic models first
  --order-by-coding        Show coding models first
  --order-by-speed         Show speed models first
  --order-by-price         Sort by cheapest price/M tokens (needs analysis-key)
  --order-by-tokens-per-sec Sort by fastest output speed (needs analysis-key)
  --order-by-intelligence  Sort by intelligence index (needs analysis-key)

DEFAULT FLAGS:
  (no flag)          Set the global default model
  --opus             Set the Opus-tier default
  --sonnet           Set the Sonnet-tier default
  --haiku            Set the Haiku-tier default
  --subagent         Set the subagent default
  --fast             Set the fast/cheap default

EXAMPLES:
  cc-router                                    # pick from a menu
  cc-router openai/gpt-5.6-sol                 # launch directly
  cc-router add anthropic/claude-opus-5        # save a new model
  cc-router rm 3                               # remove model with id=3
  cc-router models                             # top 3 per provider
  cc-router models -c 5                        # top 5 per provider
  cc-router list --order-by-price              # sort by cheapest
  cc-router list --verbose                     # detailed view with analysis data
  cc-router api-key sk-or-v1-...               # set OpenRouter API key
  cc-router analysis-key aa-...                # set Artificial Analysis API key
  cc-router default --opus anthropic/claude-opus-5    # set default opus-tier model to opus-5
  cc-router max-output 64000                   # set model's maximum output tokens
HELP
}

# ---- Interactive model picker -----------------------------------------------

# Prompts the user to select a model from the saved list.
# Sets the global variable `_cc_selected_model` to the chosen model.
_cc_interactive_select() {
  _cc_read_models

  if [[ ${#_cc_models[@]} -eq 0 ]]; then
    echo "The model list is empty. Add one with: cc-router add \"provider/model\""
    return 1
  fi

  echo "Select a model:"
  echo "----------------------------------------"

  local idx=1
  for model in "${_cc_models[@]}"; do
    [[ -n "$model" ]] && printf "  %d) %s\n" "$idx" "$model"
    ((idx++))
  done

  printf "Option (1-%d): " "${#_cc_models[@]}"
  read -r choice

  # Validate numeric input within range
  if [[ ! "$choice" =~ ^[0-9]+$ ]] || (( choice < 1 || choice > ${#_cc_models[@]} )); then
    echo "Invalid option. Cancelling."
    return 1
  fi

  # Zsh arrays are 1-indexed; Bash arrays are 0-indexed
  if [[ -n "$ZSH_VERSION" ]]; then
    _cc_selected_model="${_cc_models[$choice]}"
  else
    _cc_selected_model="${_cc_models[$((choice - 1))]}"
  fi
}

# ---- Launch Claude Code via OpenRouter --------------------------------------

# Sets the required environment variables so the `claude` CLI routes through
# OpenRouter, then launches it with any extra arguments forwarded.
_cc_launch() {
  local selected_model="$1"
  local is_default="$2"
  shift 2  # remaining args are passed to claude

  # Load config for API key and max tokens
  _cc_load_config

  export ANTHROPIC_BASE_URL="https://openrouter.ai/api"
  export ANTHROPIC_AUTH_TOKEN="${OPENROUTER_API_KEY:-}"
  export ANTHROPIC_API_KEY=""
  export ANTHROPIC_MODEL="$selected_model"

  # Apply max output tokens if configured
  if [[ -n "${CC_MAX_OUTPUT_TOKENS:-}" ]]; then
    export ANTHROPIC_MAX_OUTPUT_TOKENS="$CC_MAX_OUTPUT_TOKENS"
  fi

  echo ""
  echo "-> Connected to OpenRouter"
  if [[ -n "${ANTHROPIC_MODEL:-}" ]]; then
    if $is_default; then
      echo "-> Active model: $ANTHROPIC_MODEL (default)"
    else
      echo "-> Active model: $ANTHROPIC_MODEL"
    fi
  fi
  [[ -n "${CC_MAX_OUTPUT_TOKENS:-}" ]] && echo "-> Max output tokens: $CC_MAX_OUTPUT_TOKENS"
  echo ""

  claude "$@"
}



# ---- Main entry point -------------------------------------------------------

function cc-router() {
  _cc_ensure_models_file
  _cc_load_config

  local action="${1:-}"
  [[ $# -gt 0 ]] && shift

  case "$action" in
    api-key)
      _cc_cmd_api_key "$@"
      ;;

    analysis-key)
      _cc_cmd_analysis_key "$@"
      ;;

    add)
      _cc_cmd_add "$1"
      ;;

    rm|del|remove)
      _cc_cmd_remove "$1"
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

    help|--help|-h)
      _cc_cmd_help
      ;;

    *)
      # If the first argument looks like a model (contains a '/'), use it
      # directly. Otherwise, check for a default model, then launch the interactive picker.
      local selected_model=""
      local is_default=false

      if [[ -n "$action" ]]; then
        selected_model="$action"
      else
        # Check for a default model first
        local default_model
        default_model=$(_cc_get_config "CC_DEFAULT_GLOBAL")
        if [[ -n "$default_model" ]]; then
          selected_model="$default_model"
          is_default=true
        else
          _cc_interactive_select
          selected_model="$_cc_selected_model"
          [[ -z "$selected_model" ]] && return 1
        fi
      fi

      _cc_launch "$selected_model" "$is_default" "$@"
      ;;
  esac
}