{ inputs, ... }:
{
  flake.modules.nixos.btrfs-impermanence = {
    imports = [
      inputs.impermanence.nixosModules.default
    ];

    environment.persistence."/persist" = {
      enable = true;
      hideMounts = true;
      directories = [
        "/var/log"
        "/var/lib/bluetooth"
        "/var/lib/nixos"
        "/var/lib/tailscale"
        "/var/lib/systemd/coredump"
        "/etc/NetworkManager/system-connections"
        "/etc/nixos"

        {
          directory = "/etc/ssh";
          mode = "0755";
        }
      ];
      files = [
        "/etc/machine-id"
      ];
    };

    boot.initrd.systemd.services.impermanence-setup = {
      unitConfig.DefaultDependencies = false;
      wantedBy = [ "initrd.target" ];
      after = [
        "initrd-root-device.target"
        "systemd-cryptsetup@cryptroot.service"
      ];
      before = [ "initrd-fs.target" ];
      serviceConfig.Type = "oneshot";
      script = ''
        mkdir /btrfs_tmp
        mount /dev/mapper/cryptroot /btrfs_tmp
        if [[ -e /btrfs_tmp/root ]]; then
          mkdir -p /btrfs_tmp/old_roots
          timestamp=$(date "+%Y-%m-%d_%H:%M:%S")
          target="/btrfs_tmp/old_roots/$timestamp"
          suffix=1
          while [[ -e $target ]]; do
            target="/btrfs_tmp/old_roots/''${timestamp}-$suffix"
            suffix=$((suffix + 1))
          done
          mv /btrfs_tmp/root "$target"
        fi

        btrfs subvolume create /btrfs_tmp/root
        umount /btrfs_tmp
      '';
    };

    security.sudo.extraConfig = "Defaults lecture = never";
  };
}
