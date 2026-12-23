#!/bin/bash
# HarborOS: one-command ISO build.  Usage: sudo ./build.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
. /etc/os-release
# Not on Debian 13? Re-run inside a Debian container (needs Docker).
if [ "${VERSION_CODENAME:-}" != trixie ]; then
  command -v docker >/dev/null || { echo "Need Debian 13 or Docker."; exit 1; }
  exec docker run --rm --privileged --platform linux/amd64 -v "$HERE:/src" debian:trixie \
    bash -c 'apt-get update && apt-get install -y ca-certificates && /src/build.sh'
fi
[ "$(id -u)" = 0 ] || { echo "Run with sudo."; exit 1; }
[ "$(dpkg --print-architecture)" = amd64 ] || { echo "Needs an amd64 system."; exit 1; }

WORK=/var/tmp/harboros-build
mkdir -p "$WORK"
[ "$(df --output=avail -BG "$WORK" | tail -1 | tr -dc 0-9)" -ge 25 ] || { echo "Need 25 GB free in /var/tmp."; exit 1; }
apt-get update
apt-get install -y live-build gcc-mingw-w64-x86-64 gcc-mingw-w64-i686
cd "$WORK"
lb clean --purge || true
rm -rf config

lb config \
  --distribution trixie --architectures amd64 \
  --archive-areas "main contrib non-free non-free-firmware" \
  --binary-images iso-hybrid --debian-installer none \
  --bootloaders "syslinux,grub-efi" --uefi-secure-boot auto \
  --iso-volume HARBOROS \
  --bootappend-live "boot=live components quiet splash username=user hostname=harbor"

mkdir -p config/package-lists config/hooks/normal
C=config/includes.chroot
mkdir -p $C/usr/local/bin $C/usr/share/applications $C/usr/share/harbor \
  $C/etc/xdg/autostart $C/etc/systemd/system \
  $C/etc/skel/Desktop $C/etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml

cat > config/package-lists/harbor.list.chroot <<'PKG'
xorg lightdm lightdm-gtk-greeter sudo user-setup
xfce4 xfce4-terminal xfce4-whiskermenu-plugin xfce4-pulseaudio-plugin xfce4-power-manager
thunar-volman gvfs-backends file-roller mousepad ristretto zenity x11-xserver-utils
network-manager network-manager-gnome wpasupplicant curl
pipewire-audio pavucontrol
firefox-esr
firmware-linux firmware-linux-nonfree firmware-misc-nonfree firmware-amd-graphics
firmware-iwlwifi firmware-realtek firmware-atheros firmware-brcm80211 firmware-mediatek
firmware-sof-signed intel-microcode amd64-microcode
xserver-xorg-video-all mesa-vulkan-drivers libgl1-mesa-dri
librsvg2-bin librsvg2-common fonts-dejavu fonts-liberation
calamares calamares-settings-debian
PKG

cat > config/hooks/normal/0100-wine.hook.chroot <<'H'
#!/bin/sh
set -e
dpkg --add-architecture i386
apt-get update
DEBIAN_FRONTEND=noninteractive apt-get install -y wine wine64 wine32:i386 mesa-vulkan-drivers:i386 libgl1-mesa-dri:i386
H

cat > config/hooks/normal/0200-brand.hook.chroot <<'H'
#!/bin/sh
set -e
cd /usr/share/harbor
rsvg-convert -w 1920 -h 1080 wallpaper.svg -o wallpaper.png
rsvg-convert -w 128 -h 128 logo.svg -o logo.png
sed -i 's/^PRETTY_NAME=.*/PRETTY_NAME="HarborOS 1.0 (based on Debian 13)"/' /usr/lib/os-release
chmod +x /etc/skel/Desktop/*.desktop
systemctl enable harbor-selftest.service NetworkManager.service
H
chmod +x config/hooks/normal/*.chroot

cat > $C/usr/share/harbor/logo.svg <<'S'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"><circle cx="32" cy="32" r="31" fill="#0f5c6e"/>
<path d="M27 20h10l4 30H23z" fill="#fff"/><path d="M26 12h12v8H26z" fill="#ffc857"/>
<path d="M8 50q6-5 12 0t12 0t12 0t12 0" stroke="#7fd1d9" stroke-width="4" fill="none"/></svg>
S
cat > $C/usr/share/harbor/wallpaper.svg <<'S'
<svg xmlns="http://www.w3.org/2000/svg" width="1920" height="1080">
<defs><linearGradient id="g" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#12233f"/><stop offset="1" stop-color="#1d7a85"/></linearGradient></defs>
<rect width="1920" height="1080" fill="url(#g)"/><circle cx="1500" cy="280" r="90" fill="#ffc857"/>
<path d="M0 800q240-90 480 0t480 0t480 0t480 0V1080H0z" fill="#0e4b5a"/>
<path d="M0 900q240-70 480 0t480 0t480 0t480 0V1080H0z" fill="#0a3441"/></svg>
S

cat > $C/usr/local/bin/run-windows <<'S'
#!/bin/sh
f="$1"
zenity --question --no-markup --title="Run Windows program?" \
  --text="Only run files you trust. It can read and change your files.

$f" || exit 0
cd "$(dirname "$f")" || exit 1
case "$f" in
  *.[mM][sS][iI]) exec wine msiexec /i "$f" ;;
  *) exec wine "$f" ;;
esac
S
chmod +x $C/usr/local/bin/run-windows

TYPES="application/x-ms-dos-executable;application/x-msdownload;application/vnd.microsoft.portable-executable;application/x-msi;application/x-ms-ne-executable;"
cat > $C/usr/share/applications/harbor-wine.desktop <<D
[Desktop Entry]
Type=Application
Name=Windows Program
Exec=/usr/local/bin/run-windows %f
MimeType=$TYPES
Icon=application-x-executable
NoDisplay=true
D
{ echo "[Default Applications]"; for t in ${TYPES//;/ }; do echo "$t=harbor-wine.desktop"; done; } > $C/etc/xdg/mimeapps.list

launcher() { printf '[Desktop Entry]\nType=Application\nName=%s\nExec=%s\nIcon=%s\n' "$2" "$3" "$4" > "$C/etc/skel/Desktop/$1.desktop"; }
launcher files "My Files" thunar system-file-manager
launcher browser "Web Browser" firefox-esr firefox-esr
launcher install "Install HarborOS" "sh -c 'sudo calamares'" drive-harddisk

X=$C/etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml
{
echo '<?xml version="1.0" encoding="UTF-8"?><channel name="xfce4-panel" version="1.0">'
echo '<property name="configver" type="int" value="2"/>'
echo '<property name="panels" type="array"><value type="int" value="1"/>'
echo '<property name="panel-1" type="empty"><property name="position" type="string" value="p=8;x=0;y=0"/>'
echo '<property name="length" type="uint" value="100"/><property name="position-locked" type="bool" value="true"/>'
echo '<property name="size" type="uint" value="40"/><property name="plugin-ids" type="array">'
for i in 1 2 3 4 5 6 7; do echo "<value type=\"int\" value=\"$i\"/>"; done
echo '</property></property></property><property name="plugins" type="empty">'
echo '<property name="plugin-1" type="string" value="whiskermenu"><property name="button-icon" type="string" value="/usr/share/harbor/logo.png"/><property name="button-title" type="string" value="Start"/><property name="show-button-title" type="bool" value="true"/></property>'
echo '<property name="plugin-2" type="string" value="tasklist"/>'
echo '<property name="plugin-3" type="string" value="separator"><property name="expand" type="bool" value="true"/><property name="style" type="uint" value="0"/></property>'
i=4; for p in systray pulseaudio power-manager-plugin clock; do echo "<property name=\"plugin-$i\" type=\"string\" value=\"$p\"/>"; i=$((i+1)); done
echo '</property></channel>'
} > $X/xfce4-panel.xml

cat > $C/usr/local/bin/harbor-session <<'S'
#!/bin/sh
# Trust the desktop launchers for this user.
for f in "$HOME"/Desktop/*.desktop; do
  gio set -t string "$f" metadata::xfce-exe-checksum "$(sha256sum "$f" | cut -d' ' -f1)"
done
# Set the wallpaper once, so later changes by the user stick.
[ -e "$HOME/.config/harbor-done" ] && exit 0
sleep 3
for m in $(xrandr | awk '/ connected/{print $1}'); do
  xfconf-query -c xfce4-desktop -p "/backdrop/screen0/monitor$m/workspace0/last-image" -n -t string -s /usr/share/harbor/wallpaper.png
done
touch "$HOME/.config/harbor-done"
S
chmod +x $C/usr/local/bin/harbor-session
printf '[Desktop Entry]\nType=Application\nName=Harbor setup\nExec=/usr/local/bin/harbor-session\n' > $C/etc/xdg/autostart/harbor.desktop

# Self-test: runs only when test.sh adds harbor.selftest to the kernel line.
cat > $C/usr/local/bin/harbor-selftest <<'S'
#!/bin/bash
exec > /dev/ttyS0 2>&1
result() { local n="$1"; shift; if "$@" >/dev/null 2>&1; then echo "PASS $n"; else echo "FAIL $n"; fi; }
for i in $(seq 120); do pgrep -u user xfce4-panel >/dev/null && break; sleep 5; done
result desktop pgrep -u user xfce4-panel
result network curl -fsS -m 60 http://deb.debian.org/debian/
for b in 32 64; do
  out=$(runuser -u user -- env HOME=/home/user WINEDEBUG=-all timeout 900 wine /usr/share/harbor/hello$b.exe 2>/dev/null)
  result "wine$b" grep -q HARBOR_OK <<<"$out"
done
echo SELFTEST_DONE
poweroff
S
chmod +x $C/usr/local/bin/harbor-selftest
cat > $C/etc/systemd/system/harbor-selftest.service <<'S'
[Unit]
ConditionKernelCommandLine=harbor.selftest
After=multi-user.target
[Service]
Type=simple
ExecStart=/usr/local/bin/harbor-selftest
[Install]
WantedBy=multi-user.target
S
echo '#include <stdio.h>
int main(void){puts("HARBOR_OK");return 0;}' > hello.c
x86_64-w64-mingw32-gcc hello.c -o $C/usr/share/harbor/hello64.exe
i686-w64-mingw32-gcc hello.c -o $C/usr/share/harbor/hello32.exe

lb build 2>&1 | tee "$HERE/build.log"
cp ./*.iso "$HERE/harboros.iso"
( cd "$HERE" && sha256sum harboros.iso > harboros.iso.sha256 )
echo "DONE: $HERE/harboros.iso"
