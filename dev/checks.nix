{
  perSystem =
    { pkgs, ... }:
    let
      awkProgram = ../modules/system/btrfs/metadata-usage.awk;
    in
    {
      checks.btrfs-metadata-usage =
        pkgs.runCommand "check-btrfs-metadata-usage"
          {
            nativeBuildInputs = [ pkgs.gawk ];
          }
          ''
            check_usage() {
              expected=$1
              input=$2
              actual=$(printf '%b\n' "$input" | awk -f ${awkProgram})
              if [ "$actual" != "$expected" ]; then
                echo "expected [$expected], got [$actual]" >&2
                exit 1
              fi
            }

            check_usage 25 'Metadata, DUP: total=1000, used=250'
            check_usage 0 'Metadata, DUP: total=1000, used=4'
            check_usage 10 'Metadata, DUP: total=1000, used=100\nMetadata, single: total=1000, used=100'
            check_usage "" 'Data, single: total=1000, used=250'
            check_usage "" 'Metadata, DUP: total=0, used=0'

            touch "$out"
          '';
    };
}
