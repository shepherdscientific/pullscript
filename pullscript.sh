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
PARALLEL=0
PARALLEL_JOBS=8
STATUS_MODE=0

# Counters
TOTAL_REPOS=0
SUCCESS_COUNT=0
FAILURE_COUNT=0
DIRTY_COUNT=0
CLEAN_COUNT=0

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
  -s, --status      Show status of all repos without performing any operation
  -q, --quiet       Reduce verbosity (suppress info messages)
  -v, --verbose     Increase verbosity (debug mode)
  -d, --dry-run     Show what would be done without executing
  -P, --parallel [N] Run operations in parallel (default: 8 jobs)
  -h, --help        Show this help message

Examples:
  ./pullscript.sh /path/to/scan              # Auto mode (default)
  ./pullscript.sh /path/to/scan --push       # Push all repos
  ./pullscript.sh /path/to/scan --auto       # Explicit auto mode
  ./pullscript.sh /path/to/scan --status     # Show status of all repos
  ./pullscript.sh /path/to/scan --dry-run    # Show what would happen
  ./pullscript.sh /path/to/scan --parallel   # Pull all repos in parallel
  ./pullscript.sh /path/to/scan -P 4         # Parallel with 4 jobs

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

# Get ahead/behind counts relative to tracking branch
get_ahead_behind() {
    local dir="$1"
    local branch="$2"
    # Fetch silently so counts are current; ignore errors (no network etc.)
    git -C "$dir" fetch --quiet 2>/dev/null || true
    git -C "$dir" rev-list --left-right --count \
        "${branch}...origin/${branch}" 2>/dev/null || echo "0	0"
}

# Show status of a single repo (no git operations)
do_status() {
    local dir="$1"
    local branch="$2"

    local porcelain dirty_files ahead behind
    porcelain=$(git -C "$dir" status --porcelain 2>/dev/null)

    local ahead_behind
    ahead_behind=$(get_ahead_behind "$dir" "$branch")
    ahead=$(echo "$ahead_behind" | cut -f1)
    behind=$(echo "$ahead_behind" | cut -f2)

    # Build status line
    local state_label
    if [[ -n "$porcelain" ]]; then
        state_label="${RED}dirty${NC}"
    else
        state_label="${GREEN}clean${NC}"
    fi

    local sync_label=""
    if [[ "$ahead" -gt 0 && "$behind" -gt 0 ]]; then
        sync_label=" ${YELLOW}↑${ahead} ↓${behind} (diverged)${NC}"
    elif [[ "$ahead" -gt 0 ]]; then
        sync_label=" ${YELLOW}↑${ahead} ahead${NC}"
    elif [[ "$behind" -gt 0 ]]; then
        sync_label=" ${BLUE}↓${behind} behind${NC}"
    else
        sync_label=" ${GREEN}up to date${NC}"
    fi

    log_info "${BLUE}[$dir]${NC}  branch: ${BOLD}${branch}${NC}  state: ${state_label}${sync_label}"

    # Print dirty file list in verbose mode
    if [[ $VERBOSE -gt 0 ]] && [[ -n "$porcelain" ]]; then
        while IFS= read -r line; do
            log_verbose "  $line"
        done <<< "$porcelain"
    fi

    if [[ -n "$porcelain" ]]; then
        return 1   # signal dirty so caller can count it
    fi
    return 0
}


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
# In parallel mode, writes buffered output to a tmp file and signals
# success/failure via exit code; the parent reads and prints it atomically.
process_repo() {
    local dir="$1"
    local repo_name="$dir"

    log_verbose "Processing repository: $repo_name"

    if ! is_git_repo "$dir"; then
        log_verbose "Skipping non-git directory: $dir"
        return 0
    fi

    local remote_url current_branch
    remote_url=$(get_remote_url "$dir")
    current_branch=$(get_current_branch "$dir")

    log_verbose "Repo: $repo_name | Branch: $current_branch | Remote: $remote_url"

    # Status-only mode — no git operations
    if [[ $STATUS_MODE -eq 1 ]]; then
        if do_status "$dir" "$current_branch"; then
            (( CLEAN_COUNT++ )) || true
        else
            (( DIRTY_COUNT++ )) || true
        fi
        return 0
    fi

    local operation=""

    if [[ $PUSH_MODE -eq 1 ]]; then
        operation="push"
    elif [[ $PULL_MODE -eq 1 ]]; then
        operation="pull"
    elif [[ $AUTO_MODE -eq 1 ]]; then
        if is_dirty "$dir"; then
            operation="push"
            log_verbose "Repository is dirty, will push"
        else
            operation="pull"
            log_verbose "Repository is clean, will pull"
        fi
    fi

    log_info "${BLUE}[$repo_name]${NC} Performing $operation on branch $current_branch"

    if [[ $operation == "push" ]]; then
        if do_push "$dir" "$current_branch"; then
            log_success "[$repo_name] Pushed to $remote_url"
            return 0
        else
            log_error "[$repo_name] Push failed"
            return 1
        fi
    else
        if do_pull "$dir" "$current_branch"; then
            log_success "[$repo_name] Pulled from $remote_url"
            return 0
        else
            log_error "[$repo_name] Pull failed"
            return 1
        fi
    fi
}

# ── Parallel helpers ─────────────────────────────────────────────────────────

# Temp dir for buffered output and result files (one file per repo job)
PARALLEL_TMPDIR=""

setup_parallel_tmpdir() {
    PARALLEL_TMPDIR=$(mktemp -d)
    trap 'rm -rf "$PARALLEL_TMPDIR"' EXIT
}

# Run process_repo in a subshell, buffer all stdout/stderr to a tmp file,
# then write a result marker. The parent tail-reads finished jobs in order.
run_parallel_job() {
    local dir="$1"
    local job_id="$2"
    local out_file="$PARALLEL_TMPDIR/job_${job_id}.out"
    local done_file="$PARALLEL_TMPDIR/job_${job_id}.done"

    (
        # Redirect all output inside process_repo to the buffer file
        {
            process_repo "$dir"
            echo $? > "${done_file}.rc"
        } > "$out_file" 2>&1
        touch "$done_file"   # signal completion
    ) &
}

# Wait for all background jobs, print their buffered output in arrival order,
# accumulate counters. Returns 1 if any job failed.
collect_parallel_jobs() {
    local total="$1"
    local any_failed=0

    for (( i=0; i<total; i++ )); do
        local done_file="$PARALLEL_TMPDIR/job_${i}.done"
        local out_file="$PARALLEL_TMPDIR/job_${i}.out"
        local rc_file="$PARALLEL_TMPDIR/job_${i}.done.rc"

        # Spin until this job signals completion
        while [[ ! -f "$done_file" ]]; do
            sleep 0.05
        done

        # Print buffered output atomically
        if [[ $QUIET -eq 0 ]] && [[ -s "$out_file" ]]; then
            cat "$out_file"
        fi

        # Read exit code
        local rc=0
        [[ -f "$rc_file" ]] && rc=$(cat "$rc_file")

        if [[ $rc -eq 0 ]]; then
            (( SUCCESS_COUNT++ )) || true
        else
            (( FAILURE_COUNT++ )) || true
            any_failed=1
        fi
    done

    wait   # reap any remaining background processes
    return $any_failed
}

# ── Sequential find-and-process ──────────────────────────────────────────────

find_and_process_repos_sequential() {
    local base_path="$1"
    log_verbose "Scanning for git repositories in: $base_path"

    while IFS= read -r git_dir; do
        local repo_dir="${git_dir%/.git}"
        if [[ -d "$repo_dir" ]]; then
            (( TOTAL_REPOS++ ))
            if process_repo "$repo_dir"; then
                (( SUCCESS_COUNT++ )) || true
            else
                (( FAILURE_COUNT++ )) || true
            fi
        fi
    done < <(find "$base_path" -type d -name ".git" 2>/dev/null)
}

# ── Parallel find-and-process ────────────────────────────────────────────────

find_and_process_repos_parallel() {
    local base_path="$1"
    log_verbose "Scanning for git repositories in: $base_path (parallel, max ${PARALLEL_JOBS} jobs)"

    setup_parallel_tmpdir

    # Collect all repo paths first
    local repos=()
    while IFS= read -r git_dir; do
        local repo_dir="${git_dir%/.git}"
        [[ -d "$repo_dir" ]] && repos+=("$repo_dir")
    done < <(find "$base_path" -type d -name ".git" 2>/dev/null)

    TOTAL_REPOS=${#repos[@]}
    local total=$TOTAL_REPOS
    local job_id=0
    local active=0

    for repo_dir in "${repos[@]}"; do
        run_parallel_job "$repo_dir" "$job_id"
        (( job_id++ ))
        (( active++ ))

        # Throttle: if we've hit the job cap, wait for the oldest to finish
        # before launching the next one
        if (( active >= PARALLEL_JOBS )); then
            local oldest=$(( job_id - active ))
            local oldest_done="$PARALLEL_TMPDIR/job_${oldest}.done"
            while [[ ! -f "$oldest_done" ]]; do
                sleep 0.05
            done
            (( active-- ))
        fi
    done

    # Collect all results (in submission order for readable output)
    collect_parallel_jobs "$total" || true
}

# ── Dispatcher ───────────────────────────────────────────────────────────────

find_and_process_repos() {
    local base_path="$1"
    if [[ $PARALLEL -eq 1 ]]; then
        find_and_process_repos_parallel "$base_path"
    else
        find_and_process_repos_sequential "$base_path"
    fi
}

# Parse command line arguments
parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -s|--status)
                STATUS_MODE=1
                AUTO_MODE=0
                PUSH_MODE=0
                PULL_MODE=0
                shift
                ;;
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
            -P|--parallel)
                PARALLEL=1
                # Optional numeric argument for job count
                if [[ -n "${2:-}" ]] && [[ "$2" =~ ^[0-9]+$ ]]; then
                    PARALLEL_JOBS="$2"
                    shift
                fi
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
                if [[ -z "${SCAN_PATH:-}" ]]; then
                    SCAN_PATH="$1"
                fi
                shift
                ;;
        esac
    done
}

# Validate the scan path
validate_path() {
    if [[ -z "${SCAN_PATH:-}" ]]; then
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

    SCAN_PATH=$(cd "$SCAN_PATH" && pwd)

    if [[ $QUIET -eq 0 ]]; then
        echo "========================================"
        echo "       PullScript - Git Manager       "
        echo "========================================"

        local mode_desc="auto"
        [[ $PUSH_MODE -eq 1 ]]   && mode_desc="push"
        [[ $PULL_MODE -eq 1 ]]   && mode_desc="pull"
        [[ $STATUS_MODE -eq 1 ]] && mode_desc="status"

        echo "Mode: $mode_desc"
        echo "Path: $SCAN_PATH"
        [[ $DRY_RUN -eq 1 ]]  && echo "Dry-run: enabled"
        [[ $PARALLEL -eq 1 ]] && echo "Parallel: enabled (${PARALLEL_JOBS} jobs)"
        echo "========================================"
        echo ""
    fi

    find_and_process_repos "$SCAN_PATH"

    if [[ $QUIET -eq 0 ]]; then
        echo ""
        echo "========================================"
        echo "           Summary Report               "
        echo "========================================"
        echo "Total repositories: $TOTAL_REPOS"
        if [[ $STATUS_MODE -eq 1 ]]; then
            echo -e "Clean:  ${GREEN}$CLEAN_COUNT${NC}"
            echo -e "Dirty:  ${RED}$DIRTY_COUNT${NC}"
        else
            echo -e "Successful: ${GREEN}$SUCCESS_COUNT${NC}"
            echo -e "Failed: ${RED}$FAILURE_COUNT${NC}"
        fi
        echo "========================================"
    fi

    log_verbose "Processing complete"

    if [[ $FAILURE_COUNT -gt 0 ]]; then
        exit 1
    fi

    exit 0
}

main "$@"
