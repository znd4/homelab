# Wake-on-LAN: the NIC keeps listening for a magic packet while the machine is
# off, so `wakeonlan <mac>` from another machine powers it on.
#
# The OS part is small; most WoL failures are elsewhere:
#   - Firmware: enable "Wake on LAN" / "Power On By PCI-E", and disable "ErP"
#     / "Deep Sleep", which cut power to the NIC in S5.
#   - Some drivers (r8169 especially) drop the setting on shutdown. The
#     wol-check service below only proves that the setting is on while the
#     system runs; only a real power-off and wake proves the rest.
#
# Why not `networking.interfaces.<name>.wakeOnLan`: it matches the .link file
# on OriginalName, which is the kernel's name (eth0), not the predictable name
# (enp4s0) the option is written with. A .link file that matches also replaces
# 99-default.link for that NIC, so it must repeat the naming policy, or the
# interface keeps the name eth0.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.homelab.wakeOnLan;
  mac = lib.toLower cfg.macAddress;
in
{
  options.homelab.wakeOnLan = {
    enable = lib.mkEnableOption "Wake-on-LAN (magic packet) on one NIC";
    macAddress = lib.mkOption {
      type = lib.types.strMatching "([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}";
      example = "a8:a1:59:01:02:03";
      description = ''
        MAC address of the NIC to wake from. It is also the address to send
        the magic packet to. On the target: `ip -br link`.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    # udev applies .link files, so this works with or without networkd.
    systemd.network.links."40-wake-on-lan" = {
      matchConfig.PermanentMACAddress = mac;
      linkConfig = {
        WakeOnLan = "magic";
        # Copied from systemd's 99-default.link, which this file replaces for
        # the matched NIC.
        NamePolicy = "keep kernel database onboard slot path";
        AlternativeNamesPolicy = "database onboard slot path mac";
        MACAddressPolicy = "persistent";
      };
    };

    # NetworkManager sets WoL again when it activates a connection. Flag 64 is
    # "magic" (nm-settings-nmcli(5), 802-3-ethernet.wake-on-lan).
    networking.networkmanager.settings = lib.mkIf config.networking.networkmanager.enable {
      connection."ethernet.wake-on-lan" = 64;
    };

    environment.systemPackages = [
      pkgs.ethtool
      pkgs.wakeonlan
    ];

    # Fails (visible in `systemctl --failed`) if the NIC is not armed for magic
    # packets once the network is up.
    systemd.services.wol-check = {
      description = "Check that Wake-on-LAN is armed on ${mac}";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      path = [
        pkgs.ethtool
        pkgs.coreutils
        pkgs.gawk
      ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        iface=
        for f in /sys/class/net/*/address; do
          if [ "$(cat "$f")" = "${mac}" ]; then
            iface=$(basename "$(dirname "$f")")
            break
          fi
        done
        if [ -z "$iface" ]; then
          echo "no interface with MAC ${mac}" >&2
          exit 1
        fi
        wol=$(ethtool "$iface" | awk '/^\s*Wake-on:/ { print $2 }')
        echo "$iface: Wake-on: $wol"
        case "$wol" in
          *g*) ;;
          *) echo "$iface is not armed for magic packets" >&2; exit 1 ;;
        esac
      '';
    };
  };
}
