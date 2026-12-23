#!/bin/bash
# Usage: ./test.sh   (needs: qemu-system-x86 qemu-utils ovmf xorriso)
set -euo pipefail
cd "$(dirname "$0")"
ISO="$PWD/harboros.iso"; OUT="$PWD/test-results"; mkdir -p "$OUT"; T=$(mktemp -d)
trap 'chmod -R u+w "$T"; rm -rf "$T"' EXIT
ACCEL=(); [ -w /dev/kvm ] && ACCEL=(-enable-kvm -cpu host)
Q=(qemu-system-x86_64 "${ACCEL[@]}" -m 4096 -smp 2 -cdrom "$ISO" -nic user,model=virtio-net-pci -display none)

xorriso -osirrox on -indev "$ISO" -extract /live "$T/live"
K=$(ls "$T"/live/vmlinuz* | head -1); I=$(ls "$T"/live/initrd* | head -1)
timeout 3600 "${Q[@]}" -kernel "$K" -initrd "$I" \
  -append "boot=live components username=user console=ttyS0 harbor.selftest" \
  -serial "file:$OUT/serial.log" || true

# Real bootloader check for both firmwares: take a screenshot of each.
W=240; [ -w /dev/kvm ] || W=900
for fw in bios uefi; do
  E=(); [ $fw = uefi ] && E=(-bios /usr/share/ovmf/OVMF.fd)
  (sleep $W; echo "screendump $OUT/$fw.ppm"; sleep 5; echo quit) | "${Q[@]}" "${E[@]}" -monitor stdio >/dev/null
done

grep -aE '^(PASS|FAIL)' "$OUT/serial.log" || true
echo "Check $OUT/bios.ppm and uefi.ppm show the desktop."
[ "$(grep -ac '^PASS' "$OUT/serial.log")" = 4 ]
