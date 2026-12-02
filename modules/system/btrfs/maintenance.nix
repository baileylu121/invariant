_:
{
  flake.modules.nixos.btrfs-maintenance =
    { pkgs, lib, ... }:
    let
      retainedDays = 30;
      minimumUnallocatedBytes = 1024 * 1024 * 1024;
      topLevelMountPoint = "/run/btrfs-top";
      encryptedDevice = "/dev/mapper/cryptroot";

      metadataUsageAwkProgram = builtins.readFile ./metadata-usage.awk;

      pruneOldRoots = pkgs.writeShellApplication {
        name = "prune-old-root-subvolumes";
        inheritPath = false;
        runtimeInputs = [
          pkgs.btrfs-progs
          pkgs.coreutils
          pkgs.util-linux
        ];
        text = ''
          retained_days=${toString retainedDays}
          mount_point=${topLevelMountPoint}
          encrypted_device=${encryptedDevice}
          old_roots_directory="$mount_point/old_roots"

          live_root_id=$(btrfs inspect-internal rootid /)

          mkdir --parents "$mount_point"
          chmod 0700 "$mount_point"
          mounted_here=0
          if ! mountpoint --quiet "$mount_point"; then
            mount --options subvolid=5,nosuid,nodev \
              "$encrypted_device" "$mount_point"
            mounted_here=1
          fi
          trap 'if [ "$mounted_here" -eq 1 ]; then umount "$mount_point"; fi' EXIT

          mount_type=$(findmnt --noheadings --output FSTYPE --target "$mount_point")
          mount_root=$(findmnt --noheadings --output FSROOT --target "$mount_point")
          if [ "$mount_type" != "btrfs" ] || [ "$mount_root" != "/" ]; then
            echo "unexpected filesystem at $mount_point" >&2
            exit 1
          fi

          for subvolume_path in "$old_roots_directory"/*/; do
            subvolume_path=''${subvolume_path%/}
            if [ -L "$subvolume_path" ] || [ ! -d "$subvolume_path" ]; then
              continue
            fi
            if ! btrfs subvolume show "$subvolume_path" >/dev/null 2>&1; then
              continue
            fi

            subvolume_name=$(basename "$subvolume_path")
            candidate_root_id=$(btrfs inspect-internal rootid "$subvolume_path")
            if [ "$candidate_root_id" = "$live_root_id" ]; then
              continue
            fi

            creation_epoch=$(stat --format=%W "$subvolume_path")
            if [ "$creation_epoch" -le 0 ]; then
              echo "skip entry without birth time: $subvolume_name" >&2
              continue
            fi

            age_days=$(( ($(date +%s) - creation_epoch) / 86400 ))
            if [ "$age_days" -lt "$retained_days" ]; then
              continue
            fi

            btrfs subvolume delete --recursive "$subvolume_path"
          done
        '';
      };

      reportUsage = pkgs.writeShellApplication {
        name = "report-btrfs-usage";
        inheritPath = false;
        runtimeInputs = [
          pkgs.btrfs-progs
          pkgs.gawk
        ];
        text = ''
          metadata_percent=$(btrfs filesystem df --raw / |
            awk -F'[: ,]+' '${metadataUsageAwkProgram}')
          unallocated_bytes=$(btrfs filesystem usage --raw / |
            awk '/Device unallocated/ { print $3 }')

          case "$metadata_percent" in
            "" | *[!0-9]*) echo "unexpected metadata output" >&2; exit 1 ;;
          esac
          case "$unallocated_bytes" in
            "" | *[!0-9]*) echo "unexpected usage output" >&2; exit 1 ;;
          esac

          echo "metadata=$metadata_percent% unallocated=$unallocated_bytes bytes"

          if [ "$metadata_percent" -ge 80 ]; then
            echo "warning: btrfs metadata above 80%" >&2
          fi
        '';
      };

      balanceMetadata = pkgs.writeShellApplication {
        name = "balance-btrfs-metadata";
        inheritPath = false;
        runtimeInputs = [
          pkgs.btrfs-progs
          pkgs.gawk
        ];
        text = ''
          minimum_unallocated_bytes=${toString minimumUnallocatedBytes}

          metadata_percent=$(btrfs filesystem df --raw / |
            awk -F'[: ,]+' '${metadataUsageAwkProgram}')
          unallocated_bytes=$(btrfs filesystem usage --raw / |
            awk '/Device unallocated/ { print $3 }')

          case "$metadata_percent" in
            "" | *[!0-9]*) echo "unexpected metadata output" >&2; exit 1 ;;
          esac
          case "$unallocated_bytes" in
            "" | *[!0-9]*) echo "unexpected usage output" >&2; exit 1 ;;
          esac

          if [ "$metadata_percent" -lt 88 ]; then
            exit 0
          fi
          if [ "$unallocated_bytes" -lt "$minimum_unallocated_bytes" ]; then
            exit 0
          fi

          btrfs balance start -musage=85 -mlimit=2 /
        '';
      };
    in
    {
      systemd.services.btrfs-prune-old-roots = {
        description = "Prune old btrfs root subvolumes";
        after = [ "dev-mapper-cryptroot.device" ];
        requires = [ "dev-mapper-cryptroot.device" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.getExe pruneOldRoots;
          IOSchedulingClass = "idle";
          NoNewPrivileges = true;
          PrivateTmp = true;
          ProtectClock = true;
          ProtectHome = true;
          ProtectKernelModules = true;
          ProtectKernelTunables = true;
        };
      };

      systemd.timers.btrfs-prune-old-roots = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "10min";
          OnCalendar = "daily";
          Persistent = true;
          RandomizedDelaySec = "30m";
        };
      };

      systemd.services.btrfs-report-usage = {
        description = "Report btrfs metadata and unallocated usage";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.getExe reportUsage;
          IOSchedulingClass = "idle";
          NoNewPrivileges = true;
          ProtectClock = true;
          ProtectHome = true;
          ProtectKernelModules = true;
          ProtectKernelTunables = true;
        };
      };

      systemd.timers.btrfs-report-usage = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "daily";
          Persistent = true;
          RandomizedDelaySec = "30m";
        };
      };

      systemd.services.btrfs-balance-metadata = {
        description = "Balance btrfs metadata when usage is high";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.getExe balanceMetadata;
          IOSchedulingClass = "idle";
          NoNewPrivileges = true;
          ProtectClock = true;
          ProtectHome = true;
          ProtectKernelModules = true;
          ProtectKernelTunables = true;
        };
      };

      systemd.timers.btrfs-balance-metadata = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "Sun 06:00";
          Persistent = true;
          RandomizedDelaySec = "1h";
        };
      };

      services.btrfs.autoScrub = {
        enable = true;
        fileSystems = [ "/" ];
        limit = "50M";
      };

      services.fstrim.enable = false;

      services.journald.settings.Journal = {
        SystemMaxUse = "2G";
      };
    };
}
