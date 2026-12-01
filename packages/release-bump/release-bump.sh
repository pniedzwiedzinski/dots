# Usage: release-bump  (run in the repository root)
#
# Moves nixpkgs (nixos-YY.MM) and home-manager (release-YY.MM) in flake.nix to
# the newest NixOS release and re-locks them. Does nothing unless:
#   - a newer nixpkgs release tag YY.MM exists (created only when a release is
#     published, unlike the nixos-YY.MM branch at branch-off; "-beta" ignored),
#   - the release is at least MIN_RELEASE_AGE_DAYS old (default 14),
#   - home-manager has the release-YY.MM branch,
#   - the branch release-bump/nixos-YY.MM does not exist on origin yet (never
#     overwrite a bump branch that may contain manual fixes).
#
# Results are appended as key=value lines to $RELEASE_BUMP_OUTPUT if set
# (e.g. $GITHUB_OUTPUT): bump=true|false, current, latest, branch.
# GITHUB_TOKEN, if set, is used for the GitHub API (higher rate limit).

min_age_days="${MIN_RELEASE_AGE_DAYS:-14}"
output="${RELEASE_BUMP_OUTPUT:-/dev/null}"

emit() {
  printf '%s\n' "$@" >> "$output"
}

die() {
  echo "release-bump: $*" >&2
  exit 1
}

github_api() {
  local auth=()
  if [[ -n "${GITHUB_TOKEN:-}" ]]; then
    auth=(-H "Authorization: Bearer $GITHUB_TOKEN")
  fi
  curl -fsSL "${auth[@]}" "https://api.github.com/$1"
}

[[ -f flake.nix ]] || die "run it in the repository root (no flake.nix here)"

current=$(sed -nE 's#.*github:nixos/nixpkgs/nixos-([0-9]{2}\.[0-9]{2})".*#\1#Ip' flake.nix)
[[ "$current" =~ ^[0-9]{2}\.[0-9]{2}$ ]] || die "cannot find a nixpkgs nixos-YY.MM input URL in flake.nix"

latest=$(git ls-remote --tags --refs https://github.com/NixOS/nixpkgs |
  sed -nE 's#^.*refs/tags/([0-9]{2}\.[0-9]{2})$#\1#p' |
  sort -V | tail -n 1)
[[ "$latest" =~ ^[0-9]{2}\.[0-9]{2}$ ]] || die "cannot determine the latest nixpkgs release tag"

echo "Current: $current, latest release: $latest"

newest=$(printf '%s\n' "$current" "$latest" | sort -V | tail -n 1)
if [[ "$latest" == "$current" || "$newest" != "$latest" ]]; then
  echo "Already on the latest release."
  emit bump=false
  exit 0
fi

# Release date: tagger date of the annotated tag (commit date otherwise).
read -r obj_type obj_sha < <(github_api "repos/NixOS/nixpkgs/git/ref/tags/$latest" |
  jq -r '.object.type + " " + .object.sha')
if [[ "$obj_type" == "tag" ]]; then
  released=$(github_api "repos/NixOS/nixpkgs/git/tags/$obj_sha" | jq -r '.tagger.date')
else
  released=$(github_api "repos/NixOS/nixpkgs/git/commits/$obj_sha" | jq -r '.committer.date')
fi
age_days=$((($(date +%s) - $(date -d "$released" +%s)) / 86400))
echo "Release $latest published $released ($age_days days ago)"
if ((age_days < min_age_days)); then
  echo "Waiting until the release is $min_age_days days old."
  emit bump=false
  exit 0
fi

if ! git ls-remote --exit-code --heads https://github.com/nix-community/home-manager "release-$latest" > /dev/null; then
  echo "Waiting for home-manager branch release-$latest."
  emit bump=false
  exit 0
fi

branch="release-bump/nixos-$latest"
if git remote get-url origin > /dev/null 2>&1 &&
  git ls-remote --exit-code --heads origin "$branch" > /dev/null; then
  echo "Branch $branch already exists on origin; leaving it untouched."
  emit bump=false
  exit 0
fi

old="${current//./\\.}"
sed -i -E \
  -e "s#(github:nixos/nixpkgs/nixos-)${old}\"#\1${latest}\"#I" \
  -e "s#(github:nix-community/home-manager/release-)${old}\"#\1${latest}\"#I" \
  flake.nix
for pattern in "nixpkgs/nixos-$latest\"" "home-manager/release-$latest\""; do
  grep -qiF "$pattern" flake.nix || die "failed to update flake.nix input to $pattern"
done

# Re-locks only the inputs whose URL changed.
nix flake lock
git --no-pager diff --stat

emit bump=true "current=$current" "latest=$latest" "branch=$branch"
