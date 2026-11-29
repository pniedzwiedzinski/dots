{ pkgs, ... }:
{
  environment.systemPackages = with pkgs; [
    busybox
    vscode
    vim
    jq
    python3
    python3Packages.pip
    nodejs
    nixfmt
  ];

  virtualisation.docker.enable = true;
  users.users.pn.extraGroups = [ "docker" ];
}
