# =============================================================================
# Fish shell completions for cc-router
# Place in ~/.config/fish/completions/cc-router.fish
# =============================================================================

function __fish_cc_router_needs_command
    set -l cmd (commandline -opc)
    if test (count $cmd) -eq 1
        return 0
    end
    return 1
end

function __fish_cc_router_using_command
    set -l cmd (commandline -opc)
    if test (count $cmd) -gt 1
        for arg in $argv
            if test "$cmd[2]" = "$arg"
                return 0
            end
        end
    end
    return 1
end

function __fish_cc_router_subcommand_is
    set -l cmd (commandline -opc)
    if test (count $cmd) -gt 2
        for arg in $argv
            if test "$cmd[3]" = "$arg"
                return 0
            end
        end
    end
    return 1
end

function __fish_cc_router_models
    set -l states_file "$HOME/.config/cc-router/states.json"
    set -l active_prof "default"
    if test -f "$states_file"; and type -q jq
        set -l prof (jq -r '.active_profile // "default"' "$states_file" 2>/dev/null)
        if test -n "$prof"; and test "$prof" != "null"
            set active_prof "$prof"
        end
    end
    set -l profile_file "$HOME/.config/cc-router/profiles/$active_prof.json"
    if test -f "$profile_file"
        if type -q jq
            jq -r '.models[].model' "$profile_file" 2>/dev/null
        else
            grep -o '"model": "[^"]*"' "$profile_file" 2>/dev/null | sed 's/"model": "//;s/"//'
        end
    end
end

function __fish_cc_router_profiles
    set -l profiles_dir "$HOME/.config/cc-router/profiles"
    if test -d "$profiles_dir"
        for f in "$profiles_dir"/*.json
            if test -f "$f"
                string replace -r '\.json$' '' (basename "$f")
            end
        end
    end
end

function __fish_cc_router_tags
    set -l states_file "$HOME/.config/cc-router/states.json"
    set -l active_prof "default"
    if test -f "$states_file"; and type -q jq
        set -l prof (jq -r '.active_profile // "default"' "$states_file" 2>/dev/null)
        if test -n "$prof"; and test "$prof" != "null"
            set active_prof "$prof"
        end
    end
    set -l profile_file "$HOME/.config/cc-router/profiles/$active_prof.json"
    if test -f "$profile_file"; and type -q jq
        jq -r '.models[].tags[]?' "$profile_file" 2>/dev/null | sort -u
    end
end

# Disable default file completions unless requested
complete -c cc-router -f

# -----------------------------------------------------------------------------
# Top-level commands & models
# -----------------------------------------------------------------------------
complete -c cc-router -n '__fish_cc_router_needs_command' -a add -d 'Add a model to the saved list'
complete -c cc-router -n '__fish_cc_router_needs_command' -a rm -d 'Remove a model by name or ID'
complete -c cc-router -n '__fish_cc_router_needs_command' -a remove -d 'Remove a model by name or ID'
complete -c cc-router -n '__fish_cc_router_needs_command' -a del -d 'Remove a model by name or ID'
complete -c cc-router -n '__fish_cc_router_needs_command' -a list -d 'List saved models'
complete -c cc-router -n '__fish_cc_router_needs_command' -a ls -d 'List saved models'
complete -c cc-router -n '__fish_cc_router_needs_command' -a default -d 'Set default models per category'
complete -c cc-router -n '__fish_cc_router_needs_command' -a api-key -d 'Set or view OpenRouter API key'
complete -c cc-router -n '__fish_cc_router_needs_command' -a analysis-key -d 'Set or view Artificial Analysis API key'
complete -c cc-router -n '__fish_cc_router_needs_command' -a cache-ttl -d 'Set or view cache TTL for analysis data'
complete -c cc-router -n '__fish_cc_router_needs_command' -a max-output -d 'Set or view max output tokens'
complete -c cc-router -n '__fish_cc_router_needs_command' -a models -d 'List latest models per provider'
complete -c cc-router -n '__fish_cc_router_needs_command' -a cost -d 'Estimate cost for token usage'
complete -c cc-router -n '__fish_cc_router_needs_command' -a history -d 'View model usage history'
complete -c cc-router -n '__fish_cc_router_needs_command' -a last -d 'Relaunch last used model'
complete -c cc-router -n '__fish_cc_router_needs_command' -a export -d 'Export configuration to JSON'
complete -c cc-router -n '__fish_cc_router_needs_command' -a import -d 'Import configuration from JSON'
complete -c cc-router -n '__fish_cc_router_needs_command' -a save -d 'Save env vars to shell configuration'
complete -c cc-router -n '__fish_cc_router_needs_command' -a note -d 'Manage model notes'
complete -c cc-router -n '__fish_cc_router_needs_command' -a fav -d 'Manage favorite models'
complete -c cc-router -n '__fish_cc_router_needs_command' -a tag -d 'Manage tags per model'
complete -c cc-router -n '__fish_cc_router_needs_command' -a tags -d 'Manage tags per model'
complete -c cc-router -n '__fish_cc_router_needs_command' -a bench -d 'Benchmark active or specified model'
complete -c cc-router -n '__fish_cc_router_needs_command' -a compare -d 'Side-by-side comparison of 2 models'
complete -c cc-router -n '__fish_cc_router_needs_command' -a profile -d 'Manage isolated context profiles'
complete -c cc-router -n '__fish_cc_router_needs_command' -a profiles -d 'Manage isolated context profiles'
complete -c cc-router -n '__fish_cc_router_needs_command' -a check-models -d 'Check for newly released models from Artificial Analysis'
complete -c cc-router -n '__fish_cc_router_needs_command' -a update -d 'Pull latest changes from git'
complete -c cc-router -n '__fish_cc_router_needs_command' -a purge -d 'Reset all configurations, profiles, and API keys to factory defaults'
complete -c cc-router -n '__fish_cc_router_needs_command' -a help -d 'Show help message'

# Direct model launch & global flags
complete -c cc-router -n '__fish_cc_router_needs_command' -a '(__fish_cc_router_models)' -d 'Direct model launch'
complete -c cc-router -l dry-run -d 'Simulate model selection and launch without running claude'

# -----------------------------------------------------------------------------
# Subcommand: add
# -----------------------------------------------------------------------------
complete -c cc-router -n '__fish_cc_router_using_command add' -l no-validate -d 'Skip OpenRouter validation'
complete -c cc-router -n '__fish_cc_router_using_command add' -l note -d 'Attach a note'
complete -c cc-router -n '__fish_cc_router_using_command add' -l fav -d 'Mark as favorite'
complete -c cc-router -n '__fish_cc_router_using_command add' -l tag -d 'Add tag'
complete -c cc-router -n '__fish_cc_router_using_command add' -l dry-run -d 'Simulate adding model'

# -----------------------------------------------------------------------------
# Subcommand: rm / remove / del
# -----------------------------------------------------------------------------
complete -c cc-router -n '__fish_cc_router_using_command rm remove del' -a '(__fish_cc_router_models)' -d 'Saved model'
complete -c cc-router -n '__fish_cc_router_using_command rm remove del' -l dry-run -d 'Simulate removing model'

# -----------------------------------------------------------------------------
# Subcommand: list / ls
# -----------------------------------------------------------------------------
complete -c cc-router -n '__fish_cc_router_using_command list ls' -l verbose -s v -d 'Show full metric columns'
complete -c cc-router -n '__fish_cc_router_using_command list ls' -l compact -s c -d 'Compact one-line format'
complete -c cc-router -n '__fish_cc_router_using_command list ls' -l raw -s r -d 'Raw JSON output'
complete -c cc-router -n '__fish_cc_router_using_command list ls' -l order-by-agentic -d 'Sort by agentic capabilities'
complete -c cc-router -n '__fish_cc_router_using_command list ls' -l order-by-coding -d 'Sort by coding score'
complete -c cc-router -n '__fish_cc_router_using_command list ls' -l order-by-speed -d 'Sort by speed'
complete -c cc-router -n '__fish_cc_router_using_command list ls' -l order-by-price -d 'Sort by cheapest price/M tokens'
complete -c cc-router -n '__fish_cc_router_using_command list ls' -l order-by-tokens-per-sec -d 'Sort by output speed'
complete -c cc-router -n '__fish_cc_router_using_command list ls' -l order-by-intelligence -d 'Sort by intelligence index'

# -----------------------------------------------------------------------------
# Subcommand: default
# -----------------------------------------------------------------------------
complete -c cc-router -n '__fish_cc_router_using_command default' -l opus -d 'Set default Opus-tier model'
complete -c cc-router -n '__fish_cc_router_using_command default' -l sonnet -d 'Set default Sonnet-tier model'
complete -c cc-router -n '__fish_cc_router_using_command default' -l haiku -d 'Set default Haiku-tier model'
complete -c cc-router -n '__fish_cc_router_using_command default' -l subagent -d 'Set default subagent model'
complete -c cc-router -n '__fish_cc_router_using_command default' -l fast -d 'Set default fast model'
complete -c cc-router -n '__fish_cc_router_using_command default' -l dir -d 'Set directory default in .cc-router'
complete -c cc-router -n '__fish_cc_router_using_command default' -l dry-run -d 'Simulate setting default'
complete -c cc-router -n '__fish_cc_router_using_command default' -a '(__fish_cc_router_models)' -d 'Saved model'

# -----------------------------------------------------------------------------
# Subcommand: profile / profiles
# -----------------------------------------------------------------------------
complete -c cc-router -n '__fish_cc_router_using_command profile profiles; and not __fish_cc_router_subcommand_is list load switch save show rm delete current rename copy' -a 'list load switch save show rm delete current rename copy' -d 'Profile action'
complete -c cc-router -n '__fish_cc_router_using_command profile profiles; and not __fish_cc_router_subcommand_is list load switch save show rm delete current rename copy' -a '(__fish_cc_router_profiles)' -d 'Switch to profile'
complete -c cc-router -n '__fish_cc_router_using_command profile profiles; and __fish_cc_router_subcommand_is load switch show rm delete rename copy' -a '(__fish_cc_router_profiles)' -d 'Profile name'
complete -c cc-router -n '__fish_cc_router_using_command profile profiles' -l dry-run -d 'Simulate profile operation'

# -----------------------------------------------------------------------------
# Subcommand: compare
# -----------------------------------------------------------------------------
complete -c cc-router -n '__fish_cc_router_using_command compare' -a '(__fish_cc_router_models)' -d 'Model'

# -----------------------------------------------------------------------------
# Subcommand: bench
# -----------------------------------------------------------------------------
complete -c cc-router -n '__fish_cc_router_using_command bench' -s m -l model -a '(__fish_cc_router_models)' -d 'Model to benchmark'
complete -c cc-router -n '__fish_cc_router_using_command bench' -s p -l prompt -d 'Prompt text'
complete -c cc-router -n '__fish_cc_router_using_command bench' -s n -l iterations -d 'Iteration count'

# -----------------------------------------------------------------------------
# Subcommand: fav
# -----------------------------------------------------------------------------
complete -c cc-router -n '__fish_cc_router_using_command fav' -a 'list add remove rm delete toggle' -d 'Favorite action'
complete -c cc-router -n '__fish_cc_router_using_command fav' -a '(__fish_cc_router_models)' -d 'Model'

# -----------------------------------------------------------------------------
# Subcommand: note
# -----------------------------------------------------------------------------
complete -c cc-router -n '__fish_cc_router_using_command note' -a 'list add remove rm delete' -d 'Note action'

# -----------------------------------------------------------------------------
# Subcommand: tag / tags
# -----------------------------------------------------------------------------
complete -c cc-router -n '__fish_cc_router_using_command tag tags' -a 'list add remove rm delete' -d 'Tag action'
complete -c cc-router -n '__fish_cc_router_using_command tag tags' -a '(__fish_cc_router_models)' -d 'Model'
complete -c cc-router -n '__fish_cc_router_using_command tag tags; and __fish_cc_router_subcommand_is add remove rm delete' -a '(__fish_cc_router_tags)' -d 'Existing tag'

# -----------------------------------------------------------------------------
# Subcommand: last
# -----------------------------------------------------------------------------
complete -c cc-router -n '__fish_cc_router_using_command last' -l dry-run -d 'Simulate launching last model'

# -----------------------------------------------------------------------------
# Subcommand: save
# -----------------------------------------------------------------------------
complete -c cc-router -n '__fish_cc_router_using_command save' -s f -l force -d 'Overwrite existing shell configuration'
complete -c cc-router -n '__fish_cc_router_using_command save' -s s -l show -d 'Show variables without saving'
complete -c cc-router -n '__fish_cc_router_using_command save' -l dry-run -d 'Simulate saving shell configuration'

# -----------------------------------------------------------------------------
# Subcommand: export & import
# -----------------------------------------------------------------------------
complete -c cc-router -n '__fish_cc_router_using_command export' -s o -l output -r -d 'Output file'
complete -c cc-router -n '__fish_cc_router_using_command import' -s i -l input -r -d 'Input JSON file'

# -----------------------------------------------------------------------------
# Subcommand: history
# -----------------------------------------------------------------------------
complete -c cc-router -n '__fish_cc_router_using_command history' -s n -l limit -d 'Limit number of entries'
complete -c cc-router -n '__fish_cc_router_using_command history' -l all -d 'Show all history'

# -----------------------------------------------------------------------------
# Subcommand: models
# -----------------------------------------------------------------------------
complete -c cc-router -n '__fish_cc_router_using_command models' -s c -d 'Count per provider'
complete -c cc-router -n '__fish_cc_router_using_command models' -l all -d 'Show all providers'
complete -c cc-router -n '__fish_cc_router_using_command models' -s a -l add -d 'Add model by index'

# -----------------------------------------------------------------------------
# Subcommand: purge
# -----------------------------------------------------------------------------
complete -c cc-router -n '__fish_cc_router_using_command purge' -s f -l force -d 'Bypass interactive confirmation'
complete -c cc-router -n '__fish_cc_router_using_command purge' -l dry-run -d 'Simulate factory reset without deleting files'

