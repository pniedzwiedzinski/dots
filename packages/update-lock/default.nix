{
  pkgs ? import <nixpkgs> { },
}:

# `nix flake update` with a summary of changed inputs (see the script).
# Used by .github/workflows/update.yml; runs the same anywhere:
#   nix run .#update-lock -- summary.md
pkgs.writeShellApplication {
  name = "update-lock";

  # `nix` itself is taken from the caller's PATH.
  runtimeInputs = with pkgs; [
    coreutils
    git
    gnugrep
  ];

  text = builtins.readFile ./update-lock.sh;
}
