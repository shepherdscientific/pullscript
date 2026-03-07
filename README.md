# PullScript

A utility script that recursively walks a directory tree, finds git repositories, and performs git operations (pull/push) based on repository state and command-line flags.

## Features

- **Auto mode (default)**: Push if dirty, pull if clean
- **Push mode**: Always push
- **Pull mode**: Always pull
- **Dry-run mode**: Preview operations without executing
- **Recursive scanning**: Finds all git repos in subdirectories
- **Error handling**: Continues processing if individual repos fail
- **Summary report**: Shows success/failure counts

## Requirements

- Bash 4.0+
- Git 2.0+

## Installation

```bash
# Clone or copy the script
cp pullscript.sh /usr/local/bin/pullscript
chmod +x /usr/local/bin/pullscript
```

## Usage

```bash
./pullscript.sh /path/to/scan [flags]
```

### Arguments

| Argument | Description |
|----------|-------------|
| `path` | Directory path to scan for git repositories (required) |

### Flags

| Flag | Description |
|------|-------------|
| `-p, --push` | Push instead of pull |
| `-a, --auto` | Push if dirty, pull if clean (default) |
| `-q, --quiet` | Reduce verbosity |
| `-v, --verbose` | Increase verbosity (debug mode) |
| `-d, --dry-run` | Show what would be done without executing |
| `-h, --help` | Show help message |

### Examples

```bash
# Auto mode (default) - push dirty repos, pull clean ones
./pullscript.sh ~/projects

# Push all repositories
./pullscript.sh ~/projects --push

# Dry run to see what would happen
./pullscript.sh ~/projects --dry-run

# Quiet mode for scripting
./pullscript.sh ~/projects --quiet

# Verbose mode for debugging
./pullscript.sh ~/projects --verbose
```

## Exit Codes

| Code | Meaning |
|------|---------|
| 0 | All repositories processed successfully |
| 1 | One or more repositories failed |

## Algorithm

1. Validate path argument
2. Find all git repositories (directories containing `.git`)
3. For each repo:
   - Change to repo directory
   - Check if working tree is dirty
   - Determine operation based on flags:
     - **Auto mode**: push if dirty, pull if clean
     - **Push mode**: always push
     - **Pull mode**: always pull
   - Execute operation
   - Log result (success/failure)
4. Report summary

## Key Git Commands

| Check | Command |
|-------|---------|
| Is dirty? | `git status --porcelain \| grep -q .` |
| Current branch | `git rev-parse --abbrev-ref HEAD` |
| Remote URL | `git remote get-url origin` |
| Pull | `git pull --ff-only` |
| Push | `git push origin $(branch)` |

## License

MIT