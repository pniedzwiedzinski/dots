{
  pkgs ? import <nixpkgs> { },
}:

# Detects a new NixOS release and bumps flake.nix to it (see the script).
# Used by .github/workflows/release-bump.yml; runs the same anywhere:
#   nix run .#release-bump
pkgs.writeShellApplication {
  name = "release-bump";

  # `nix` itself is taken from the caller's PATH.
  runtimeInputs = with pkgs; [
    coreutils
    curl
    git
    gnugrep
    gnused
    jq
  ];

  text = builtins.readFile ./release-bump.sh;
}
