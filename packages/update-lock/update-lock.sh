# Usage: update-lock [summary-file]  (run in the repository root)
#
# Runs `nix flake update` and writes a Markdown summary of the updated inputs
# to summary-file (default: stdout), usable as a commit message or PR body.
# Appends changed=true|false to $UPDATE_LOCK_OUTPUT if set (e.g. $GITHUB_OUTPUT).

summary="${1:-/dev/stdout}"
output="${UPDATE_LOCK_OUTPUT:-/dev/null}"

[[ -f flake.lock ]] || {
  echo "update-lock: run it in the repository root (no flake.lock here)" >&2
  exit 1
}

log=$(mktemp)
trap 'rm -f "$log"' EXIT

nix flake update 2>&1 | tee "$log"

if git diff --quiet -- flake.lock; then
  echo "flake.lock is already up to date."
  printf 'changed=false\n' >> "$output"
  exit 0
fi

{
  echo "Automated \`nix flake update\`."
  echo
  echo "Updated inputs:"
  echo
  echo '```'
  # Lines like: • Updated input 'nixpkgs':
  #               'github:...' (2026-11-27)
  #             → 'github:...' (2026-11-29)
  grep -A 2 -E "^• (Updated|Added|Removed) input" "$log" | grep -v -- '^--$'
  echo '```'
} > "$summary"

printf 'changed=true\n' >> "$output"
