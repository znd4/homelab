# VM test for homelab.wakeOnLan, imported on its own (as nixfiles does), with
# NetworkManager on (as on a desktop).
#
#   nix build .#checks.x86_64-linux.wake-on-lan-vm      (needs KVM)
#
# QEMU cannot power a VM back on from a magic packet, so this only checks the
# OS side: the NIC is armed for magic packets after boot and after
# NetworkManager activates it, and it keeps its predictable name.
# The NIC is an emulated rtl8139 (driver 8139cp). Of QEMU's NICs it is the
# only one that arms WoL: virtio-net has none, and e1000, e1000e and igb
# refuse `wol g` (e1000 even though it reports `Supports Wake-on: umbg`).
{ self }:
{ ... }:
let
  mac = "52:54:00:aa:bb:cc";
in
{
  name = "homelab-wake-on-lan";

  nodes.machine =
    { lib, ... }:
    {
      imports = [ self.nixosModules.wakeOnLan ];
      homelab.wakeOnLan = {
        enable = true;
        # Upper case on purpose: the module must normalise it.
        macAddress = "52:54:00:AA:BB:CC";
      };
      networking.networkmanager.enable = true;
      # The test framework turns predictable names off (eth0, eth1, ...);
      # the module must keep them, so turn them back on.
      networking.usePredictableInterfaceNames = lib.mkForce true;
      virtualisation.qemu.options = [
        "-netdev user,id=wol"
        "-device rtl8139,netdev=wol,mac=${mac}"
      ];
    };

  testScript = ''
    machine.wait_for_unit("multi-user.target")

    machine.log(machine.succeed("ip -br link"))
    iface = machine.succeed(
        "grep -lx ${mac} /sys/class/net/*/address | xargs -r dirname | xargs -r basename"
    ).strip()
    machine.log(f"WoL NIC: {iface}")

    with subtest("the NIC keeps its predictable name"):
        assert iface.startswith("en"), iface

    with subtest("the NIC is armed for magic packets"):
        machine.wait_for_unit("wol-check.service")
        machine.succeed(f"ethtool {iface} | grep -E '^\\s*Wake-on: g$'")

    with subtest("still armed after NetworkManager reactivates the NIC"):
        machine.wait_until_succeeds(f"nmcli -t -f DEVICE,STATE device | grep -q '^{iface}:connected'")
        machine.succeed(f"nmcli device disconnect {iface}")
        machine.succeed(f"nmcli device connect {iface}")
        machine.succeed(f"ethtool {iface} | grep -E '^\\s*Wake-on: g$'")
  '';
}
