{
  config,
  lib,
  ...
}:
let
  cfg = config.dots.backup;
in
{
  options.dots.backup = {
    enable = lib.mkEnableOption "Borg backup jobs for srv3 data";
  };

  config = lib.mkIf cfg.enable {
    services.borgbackup.jobs = {
      "borgbase" = {
        paths = [ "/srv" ];
        exclude = [
          "/srv/immich"
          "/srv/www"
        ];
        repo = "ssh://p2958493@p2958493.repo.borgbase.com/./repo";
        encryption = {
          mode = "repokey-blake2";
          passCommand = "cat /persist/srv3_borgbase_backup_password";
        };
        environment.BORG_RSH = "ssh -i /persist/srv3_borgbase_backup";
        compression = "auto,lzma";
        startAt = "daily";
        # $exitStatus is set by the NixOS borgbackup module before postHook
        # runs; $? would always be 0 here.
        postHook = ''
          if [[ $exitStatus -eq 0 ]]; then
            ${config.dots.status.pushCommand} backups_${config.networking.hostName}-borgbase true || true
          else
            ${config.dots.status.pushCommand} backups_${config.networking.hostName}-borgbase false "borg exited with $exitStatus" || true
          fi
        '';
      };

      "backup" = {
        paths = [
          "/persist/etc"
          "/persist/home"
          "/persist/srv"
          "/persist/var"
        ];
        exclude = [
          "/persist/var/lib/docker"
          "/persist/var/lib/systemd"
          "/persist/srv/immich/thumbs"
          "/persist/srv/immich/encoded-video"
          "/persist/srv/postgres-immich"
          "/persist/srv/to-remove-immich-postgres"
        ];
        prune.keep = {
          within = "1d";
          daily = 7;
        };
        repo = "borg@backup:.";
        encryption = {
          mode = "repokey-blake2";
          passCommand = "cat /persist/srv3_backup_passphrase";
        };
        environment.BORG_RSH = "ssh -i /persist/srv3_backup_ssh_key";
        compression = "auto,lzma";
        startAt = "daily";
        # $exitStatus is set by the NixOS borgbackup module before postHook
        # runs; $? would always be 0 here.
        postHook = ''
          if [[ $exitStatus -eq 0 ]]; then
            ${config.dots.status.pushCommand} backups_${config.networking.hostName}-backup true || true
          else
            ${config.dots.status.pushCommand} backups_${config.networking.hostName}-backup false "borg exited with $exitStatus" || true
          fi
        '';
      };
    };

    programs.ssh.knownHosts = {
      "backup" = {
        hostNames = [ "backup" ];
        publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKJMMICV34JhvF5SO7Ldg+0v3W/B6hXBbnvmeYW5+Qmw";
      };
    };
  };
}
