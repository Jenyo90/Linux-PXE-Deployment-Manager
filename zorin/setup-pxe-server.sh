#!/usr/bin/env bash
# Turn an Ubuntu/Debian machine into a UEFI PXE server that boots the Zorin OS
# live installer over the network (dnsmasq proxy-DHCP + TFTP, root over NFS).
#
# Usage:  sudo ./setup-pxe-server.sh <path/to/Zorin-OS.iso> <server-ip> <interface>
# Example: sudo ./setup-pxe-server.sh ~/Zorin-OS-17.3-Core-64-bit.iso 192.168.1.10 eth0
#
# Proxy-DHCP mode means your router keeps handing out IP addresses; this server
# only answers the PXE part, so it is safe to run on an existing home network.
set -euo pipefail

ISO="${1:?usage: $0 <iso> <server-ip> <interface>}"
SERVER_IP="${2:?usage: $0 <iso> <server-ip> <interface>}"
IFACE="${3:?usage: $0 <iso> <server-ip> <interface>}"

TFTP_ROOT=/srv/tftp
NFS_ROOT=/srv/pxe/zorin
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

[[ $EUID -eq 0 ]] || { echo "Run as root (sudo)." >&2; exit 1; }
[[ -f $ISO ]] || { echo "ISO not found: $ISO" >&2; exit 1; }
grep -q "inet $SERVER_IP/" <<<"$(ip -4 addr show dev "$IFACE")" || {
  echo "Interface $IFACE does not have address $SERVER_IP." >&2; exit 1; }

# Network prefix for proxy-DHCP, e.g. 192.168.1.0 for a /24.
SUBNET="$(ip -4 route show dev "$IFACE" scope link | awk 'NR==1{split($1,a,"/"); print a[1]}')"
[[ -n $SUBNET ]] || { echo "Could not work out the subnet of $IFACE." >&2; exit 1; }

echo "==> Installing packages"
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y dnsmasq nfs-kernel-server shim-signed grub-efi-amd64-signed rsync

echo "==> Copying ISO contents to $NFS_ROOT"
MNT="$(mktemp -d)"
mount -o loop,ro "$ISO" "$MNT"
trap 'umount "$MNT" 2>/dev/null || true; rmdir "$MNT"' EXIT
mkdir -p "$NFS_ROOT"
rsync -a --delete "$MNT"/ "$NFS_ROOT"/

echo "==> Preparing TFTP root $TFTP_ROOT"
mkdir -p "$TFTP_ROOT/grub" "$TFTP_ROOT/zorin"
cp "$MNT/casper/vmlinuz" "$TFTP_ROOT/zorin/vmlinuz"
INITRD="$(find "$MNT/casper" -maxdepth 1 -name 'initrd*' | sort | head -n1)"   # initrd.lz or initrd
[[ -n $INITRD ]] || { echo "No initrd found in the ISO casper/ folder." >&2; exit 1; }
cp "$INITRD" "$TFTP_ROOT/zorin/initrd"

# Signed shim + network GRUB, so the laptop can keep Secure Boot enabled.
SHIM=""
for f in /usr/lib/shim/shimx64.efi.signed.latest /usr/lib/shim/shimx64.efi.signed; do
  [[ -f $f ]] && { SHIM=$f; break; }
done
[[ -n $SHIM ]] || { echo "Signed shim not found." >&2; exit 1; }
cp "$SHIM" "$TFTP_ROOT/bootx64.efi"
cp /usr/lib/grub/x86_64-efi-signed/grubnetx64.efi.signed "$TFTP_ROOT/grubx64.efi"

# Ubuntu's signed network GRUB reads its config from <tftp-root>/grub/grub.cfg.
sed "s/@SERVER_IP@/$SERVER_IP/g; s#@NFS_ROOT@#$NFS_ROOT#g" \
  "$SCRIPT_DIR/grub.cfg.in" > "$TFTP_ROOT/grub/grub.cfg"

echo "==> Configuring NFS export"
EXPORT_LINE="$NFS_ROOT *(ro,sync,no_subtree_check,no_root_squash)"
grep -qxF "$EXPORT_LINE" /etc/exports || echo "$EXPORT_LINE" >> /etc/exports
exportfs -ra
systemctl enable --now nfs-kernel-server

echo "==> Configuring dnsmasq (proxy-DHCP + TFTP)"
sed "s/@IFACE@/$IFACE/g; s/@SUBNET@/$SUBNET/g; s#@TFTP_ROOT@#$TFTP_ROOT#g" \
  "$SCRIPT_DIR/dnsmasq-pxe.conf.in" > /etc/dnsmasq.d/pxe-zorin.conf
dnsmasq --test
systemctl enable dnsmasq
systemctl restart dnsmasq

echo
echo "Done. PXE-boot the laptop (UEFI, IPv4) on the same network as $IFACE."
echo "Watch requests with: journalctl -u dnsmasq -f"
