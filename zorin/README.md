# Zorin OS over PXE on an Acer Spin 3 left in RAID (Intel RST / VMD) mode

You don't need to switch the laptop to AHCI. On recent Intel Acer laptops, "RAID" means
the NVMe drive sits behind Intel VMD. Zorin OS 17+ (Ubuntu 22.04/24.04 kernels) includes
the `vmd` driver, so the drive shows up as `/dev/nvme0n1` as usual.

## 1. What you need

- A **PXE server**: any Ubuntu/Debian machine (Zorin works too), wired to the same network.
- The **Zorin OS ISO** (17 or newer) downloaded onto that server.
- A **USB-to-Ethernet adapter** for the Spin 3, which has no Ethernet port. Use one the
  Acer firmware can PXE-boot from. Realtek RTL8153-based adapters are the most widely supported.
- **8 GB RAM or more** on the laptop is comfortable for the live session.

## 2. Set up the PXE server

```bash
cd zorin
sudo ./setup-pxe-server.sh ~/Downloads/Zorin-OS-17.3-Core-64-bit.iso 192.168.1.10 eth0
```

Replace the ISO path, the server's own IP address and its network interface (`ip -br addr`).
The server runs in **proxy-DHCP** mode, so your router keeps handing out addresses and nothing
conflicts with it.

What gets set up:

| Piece | Location | Purpose |
|---|---|---|
| dnsmasq | `/etc/dnsmasq.d/pxe-zorin.conf` | Answers PXE requests, serves TFTP |
| Signed shim + GRUB | `/srv/tftp/bootx64.efi`, `grubx64.efi` | UEFI boot with Secure Boot left on |
| Boot menu | `/srv/tftp/grub/grub.cfg` | Zorin live entries |
| Kernel + initrd | `/srv/tftp/zorin/` | Copied from the ISO |
| Live filesystem | `/srv/pxe/zorin` (NFS, read-only) | The ISO contents |

## 3. Acer BIOS settings (press F2 at power-on)

Plug the USB Ethernet adapter in **before** powering on.

- **Main** → **F12 Boot Menu**: Enabled
- **Main** → **UEFI Network Stack** / **Network Boot**: Enabled (name varies by BIOS version)
- **Boot** → Boot mode: **UEFI**
- Secure Boot can stay **on** (shim and GRUB are signed). If PXE boot is refused, turn it
  off temporarily.
- Leave the storage mode on **RAID / VMD**. No change needed.

Save with F10, then press **F12** at power-on and choose the **IPv4 network / PXE** entry.

## 4. Check the disk is visible before installing

In the Zorin live session, open a terminal:

```bash
lsmod | grep vmd
```

```bash
lsblk -d -o NAME,SIZE,MODEL
```

You should see the `vmd` module loaded and an `nvme0n1` disk of the right size. If the disk is
missing, run `sudo dmesg | grep -i -e vmd -e nvme` and send the output.

## 5. Install

Run **Install Zorin OS** from the desktop and choose **"Erase disk and install Zorin OS"**.
This wipes Windows and everything else on the drive, so back up anything you need first. The installed system uses the same kernel with `vmd` built in, so it boots from the
RAID-mode disk without any further changes.

If the installer stops with an **"Intel RST" / "turn off RST"** message, don't try to bypass it.
Note the exact text and Zorin version. That check is in the installer, not the kernel, and the
right workaround depends on the version.

## Troubleshooting

| Symptom | Likely cause |
|---|---|
| No PXE / IPv4 entry in F12 menu | UEFI Network Stack disabled, or the adapter isn't supported by the firmware |
| Gets an IP but no boot menu | Firewall on the server blocking UDP 67/69/4011. Check `journalctl -u dnsmasq -f` |
| "Security violation" | Secure Boot rejected the image. Disable Secure Boot for the install |
| Kernel loads, then drops to `(initramfs)` | NFS not reachable. Test `showmount -e <server-ip>` and allow TCP/UDP 2049 |
| Live desktop works but no disk | `vmd` not loaded. Collect `dmesg` output as in step 4 |
