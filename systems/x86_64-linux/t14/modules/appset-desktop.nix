{ pkgs, ... }:
{
  # yt-dlp defaults to deno for YouTube's JavaScript challenges, but deno
  # (rusty-v8) is not in the binary cache for 26.05 and building V8 fails in
  # CI. Use Node.js instead (cached, already installed for development). An
  # overlay also covers packages that depend on yt-dlp, such as celluloid.
  nixpkgs.overlays = [
    (final: prev: { yt-dlp = prev.yt-dlp.override { jsRuntime = final.nodejs; }; })
  ];

  # yt-dlp only enables deno by default; select the runtime it was built with.
  environment.etc."yt-dlp.conf".text = ''
    --js-runtimes node
  '';

  environment.systemPackages = with pkgs; [
    tuba
    yt-dlp
    karere
    telegram-desktop
  ];
}
