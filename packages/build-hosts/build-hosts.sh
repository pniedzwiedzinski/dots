# Usage: build-hosts [host...]  (run in the repository root)
#
# Builds the deploy-rs system profile of the given hosts (default: every
# deploy node), exactly what CI checks before merging. Pure evaluation, the
# same as `nixos-rebuild --flake` on the hosts.

[[ -f flake.nix ]] || {
  echo "build-hosts: run it in the repository root (no flake.nix here)" >&2
  exit 1
}

hosts=("$@")
if ((${#hosts[@]} == 0)); then
  mapfile -t hosts < <(nix eval --json .#deploy.nodes --apply builtins.attrNames | jq -r '.[]')
fi

failed=()
for host in "${hosts[@]}"; do
  echo "== Build $host"
  if ! nix build --no-link --print-build-logs ".#deploy.nodes.$host.profiles.system.path"; then
    failed+=("$host")
  fi
done

if ((${#failed[@]} > 0)); then
  echo "build-hosts: failed: ${failed[*]}" >&2
  exit 1
fi
echo "build-hosts: built ${hosts[*]}"
