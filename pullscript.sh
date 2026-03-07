#!/bin/bash

# PullScript - Recursively find git repos and perform git operations
# Usage: ./pullscript.sh /path/to/scan [flags]

set -o pipefail

# Default settings
VERBOSE=0
DRY_RUN=0
AUTO_MODE=1
PUSH_MODE=0
PULL_MODE=0
QUIET=0

# Counters
TOTAL_REPOS=0
SUCCESS_COUNT=0
FAILURE_COUNT=0

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Print verbose message
log_verbose() {
    if [[ $VERBOSE -gt 0 ]]; then
        echo -e "${BLUE}[DEBUG]${NC} $1"
    fi
}

# Print info message (skipped if quiet)
log_info() {
    if [[ $QUIET -eq 0 ]]; then
        echo -e "$1"
    fi
}

# Print error message
log_error() {
    echo -e "${RED}[ERROR]${NC} $1" >&2
}

# Print success message
log_success() {
    log_info "${GREEN}[SUCCESS]${NC} $1"
}

# Print warning message
log_warning() {
    log_info "${YELLOW}[WARNING]${NC} $1"
}

# Print info message with arrow
log_arrow() {
    log_info "${BLUE}=>${NC} $1"
}

# Show help message
show_help() {
    cat << 'EOF'
Usage: ./pullscript.sh /path/to/scan [flags]

Recursively finds git repositories and performs git operations.

Arguments:
  path              Directory path to scan for git repositories

Flags:
  -p, --push        Push instead of pull (default: auto mode)
  -a, --auto        Push if dirty, pull if clean (default)
  -q, --quiet       Reduce verbosity (suppress info messages)
  -v, --verbose     Increase verbosity (debug mode)
  -d, --dry-run     Show what would be done without executing
  -h, --help        Show this help message

Examples:
  ./pullscript.sh /path/to/scan              # Auto mode (default)
  ./pullscript.sh /path/to/scan --push       # Push all repos
  ./pullscript.sh /path/to/scan --auto       # Explicit auto mode
  ./pullscript.sh /path/to/scan --dry-run    # Show what would happen

EOF
}

# Check if a directory is a git repository
is_git_repo() {
    local dir="$1"
    git -C "$dir" rev-parse --git-dir >/dev/null 2>&1
}

# Check if working tree is dirty
is_dirty() {
    local dir="$1"
    git -C "$dir" status --porcelain 2>/dev/null | grep -q . || return 1
    return 0
}

# Get current branch name
get_current_branch() {
    local dir="$1"
    git -C "$dir" rev-parse --abbrev-ref HEAD 2>/dev/null
}

# Get remote URL
get_remote_url() {
    local dir="$1"
    git -C "$dir" remote get-url origin 2>/dev/null || echo "unknown"
}

# Perform git pull
do_pull() {
    local dir="$1"
    local branch="$2"

    log_arrow "Pulling from origin/$branch..."

    if [[ $DRY_RUN -eq 1 ]]; then
        log_info "${YELLOW}[DRY-RUN]${NC} Would execute: git pull origin $branch"
        return 0
    fi

    if git -C "$dir" pull --ff-only 2>&1; then
        return 0
    else
        return 1
    fi
}

# Perform git push
do_push() {
    local dir="$1"
    local branch="$2"

    log_arrow "Pushing to origin/$branch..."

    if [[ $DRY_RUN -eq 1 ]]; then
        log_info "${YELLOW}[DRY-RUN]${NC} Would execute: git push origin $branch"
        return 0
    fi

    if git -C "$dir" push origin "$branch" 2>&1; then
        return 0
    else
        return 1
    fi
}

# Process a single repository
process_repo() {
    local dir="$1"
    local repo_name="$dir"

    log_verbose "Processing repository: $repo_name"

    # Change to repository directory
    cd "$dir" || {
        log_error "Failed to change to directory: $dir"
        return 1
    }

    # Check if this is actually a git repository
    if ! is_git_repo "$dir"; then
        log_verbose "Skipping non-git directory: $dir"
        cd - >/dev/null
        return 0
    fi

    # Get repository info
    local remote_url
    local current_branch
    remote_url=$(get_remote_url "$dir")
    current_branch=$(get_current_branch "$dir")

    log_verbose "Repo: $repo_name | Branch: $current_branch | Remote: $remote_url"

    # Determine operation based on mode
    local operation=""
    local should_run=0

    if [[ $PUSH_MODE -eq 1 ]]; then
        operation="push"
        should_run=1
    elif [[ $PULL_MODE -eq 1 ]]; then
        operation="pull"
        should_run=1
    elif [[ $AUTO_MODE -eq 1 ]]; then
        if is_dirty "$dir"; then
            operation="push"
            log_verbose "Repository is dirty, will push"
        else
            operation="pull"
            log_verbose "Repository is clean, will pull"
        fi
        should_run=1
    fi

    if [[ $should_run -eq 0 ]]; then
        cd - >/dev/null
        return 0
    fi

    # Execute operation
    log_info "${BLUE}[$repo_name]${NC} Performing $operation on branch $current_branch"

    if [[ $operation == "push" ]]; then
        if do_push "$dir" "$current_branch"; then
            log_success "[$repo_name] Pushed to $remote_url"
            ((SUCCESS_COUNT++))
        else
            log_error "[$repo_name] Push failed"
            ((FAILURE_COUNT++))
        fi
    else
        if do_pull "$dir" "$current_branch"; then
            log_success "[$repo_name] Pulled from $remote_url"
            ((SUCCESS_COUNT++))
        else
            log_error "[$repo_name] Pull failed"
            ((FAILURE_COUNT++))
        fi
    fi

    cd - >/dev/null
    return 0
}

# Find and process all git repositories
find_and_process_repos() {
    local base_path="$1"

    log_verbose "Scanning for git repositories in: $base_path"

    # Use find to locate all .git directories
    while IFS= read -r git_dir; do
        # git_dir will be like "/path/to/repo/.git"
        # We want the parent directory
        local repo_dir="${git_dir%/.git}"

        if [[ -d "$repo_dir" ]]; then
            ((TOTAL_REPOS++))
            process_repo "$repo_dir"
        fi
    done < <(find "$base_path" -type d -name ".git" 2>/dev/null)
}

# Parse command line arguments
parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -p|--push)
                PUSH_MODE=1
                AUTO_MODE=0
                PULL_MODE=0
                shift
                ;;
            -a|--auto)
                AUTO_MODE=1
                PUSH_MODE=0
                PULL_MODE=0
                shift
                ;;
            -q|--quiet)
                QUIET=1
                VERBOSE=0
                shift
                ;;
            -v|--verbose)
                VERBOSE=1
                QUIET=0
                shift
                ;;
            -d|--dry-run)
                DRY_RUN=1
                shift
                ;;
            -h|--help)
                show_help
                exit 0
                ;;
            -*)
                log_error "Unknown option: $1"
                show_help
                exit 1
                ;;
            *)
                # Positional argument - the path to scan
                if [[ -z "$SCAN_PATH" ]]; then
                    SCAN_PATH="$1"
                fi
                shift
                ;;
        esac
    done
}

# Validate the scan path
validate_path() {
    if [[ -z "$SCAN_PATH" ]]; then
        log_error "No path specified"
        show_help
        exit 1
    fi

    if [[ ! -d "$SCAN_PATH" ]]; then
        log_error "Path is not a directory: $SCAN_PATH"
        exit 1
    fi
}

# Main function
main() {
    parse_args "$@"
    validate_path

    # Convert to absolute path
    SCAN_PATH=$(cd "$SCAN_PATH" && pwd)

    # Print startup message
    if [[ $QUIET -eq 0 ]]; then
        echo "========================================"
        echo "       PullScript - Git Manager       "
        echo "========================================"

        local mode_desc="auto"
        [[ $PUSH_MODE -eq 1 ]] && mode_desc="push"
        [[ $PULL_MODE -eq 1 ]] && mode_desc="pull"

        echo "Mode: $mode_desc"
        echo "Path: $SCAN_PATH"
        [[ $DRY_RUN -eq 1 ]] && echo "Dry-run: enabled"
        echo "========================================"
        echo ""
    fi

    # Process repositories
    find_and_process_repos "$SCAN_PATH"

    # Print summary
    if [[ $QUIET -eq 0 ]]; then
        echo ""
        echo "========================================"
        echo "           Summary Report               "
        echo "========================================"
        echo "Total repositories: $TOTAL_REPOS"
        echo -e "Successful: ${GREEN}$SUCCESS_COUNT${NC}"
        echo -e "Failed: ${RED}$FAILURE_COUNT${NC}"
        echo "========================================"
    fi

    log_verbose "Processing complete"

    # Exit with error if any failures
    if [[ $FAILURE_COUNT -gt 0 ]]; then
        exit 1
    fi

    exit 0
}

# Run main function
main "$@"