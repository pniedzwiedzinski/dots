{
  pkgs ? import <nixpkgs> { },
}:

# Builds host system profiles (see the script). Used by the CI matrix:
#   nix run .#build-hosts -- srv3
# and locally for every host:
#   nix run .#build-hosts
pkgs.writeShellApplication {
  name = "build-hosts";

  # `nix` itself is taken from the caller's PATH.
  runtimeInputs = with pkgs; [ jq ];

  text = builtins.readFile ./build-hosts.sh;
}
