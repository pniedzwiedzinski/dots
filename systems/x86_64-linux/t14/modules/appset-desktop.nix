{ pkgs, ... }:
{
  environment.systemPackages = with pkgs; [
    tuba
    yt-dlp
    karere
    telegram-desktop
  ];
}
