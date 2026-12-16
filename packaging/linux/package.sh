#!/bin/bash
# Packs the release bundle as a .deb and an AppImage, in build/dist/.
#
#   flutter build linux --release && packaging/linux/package.sh
#
# The packages run on systems whose glibc is at least as new as the one they
# are built with: releases come from CI, in a Debian 12 container
# (.github/workflows/desktop.yml).
set -euo pipefail
cd "$(dirname "$0")/../.."

id=com.qfiber.hybridsocial
version=$(sed -n 's/^version: *\([^+]*\).*/\1/p' pubspec.yaml)
bundle=build/linux/x64/release/bundle
out=$PWD/build/dist
# Neither exFAT nor NTFS keeps file modes, and the .deb needs them.
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$out"
[ -x "$bundle/hybridsocial" ] || { echo "No release bundle: run flutter build linux --release" >&2; exit 1; }

# The app and its desktop files under $1, as they are in both packages.
tree() {
  install -d "$1/usr/lib/hybridsocial" "$1/usr/bin" "$1/usr/share/applications" "$1/usr/share/metainfo"
  cp -r "$bundle/." "$1/usr/lib/hybridsocial/"
  # For Android only, and it would ask for Java here.
  rm -f "$1/usr/lib/hybridsocial/lib/libdartjni.so"
  find "$1/usr/lib/hybridsocial" -type d -exec chmod 755 {} + -o -type f -exec chmod 644 {} +
  chmod 755 "$1/usr/lib/hybridsocial/hybridsocial"
  strip --strip-unneeded "$1"/usr/lib/hybridsocial/lib/*_plugin.so
  ln -s ../lib/hybridsocial/hybridsocial "$1/usr/bin/hybridsocial"
  install -m 644 "packaging/linux/$id.desktop" "$1/usr/share/applications/"
  sed "s/@VERSION@/$version/; s/@DATE@/$(date -u +%F)/" "packaging/linux/$id.metainfo.xml" > "$1/usr/share/metainfo/$id.metainfo.xml"
  chmod 644 "$1/usr/share/metainfo/$id.metainfo.xml"
  for s in 128 256 512; do
    install -d "$1/usr/share/icons/hicolor/${s}x$s/apps"
    ffmpeg -loglevel error -y -i linux/app-icon.png -vf "scale=$s:$s:flags=lanczos" -pix_fmt rgba "$1/usr/share/icons/hicolor/${s}x$s/apps/$id.png"
    chmod 644 "$1/usr/share/icons/hicolor/${s}x$s/apps/$id.png"
  done
}

# ---- .deb ----
deb=$work/deb
tree "$deb"
glibc=$(find "$deb/usr/lib/hybridsocial" -type f \( -name '*.so' -o -name hybridsocial \) -exec objdump -T {} + |
  grep -o 'GLIBC_[0-9.]*' | sort -uV | tail -1 | cut -d_ -f2)
install -d "$deb/DEBIAN" "$deb/usr/share/doc/hybridsocial"
cat > "$deb/usr/share/doc/hybridsocial/copyright" <<EOF
Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
Upstream-Name: HybridSocial
Source: https://github.com/qfiber/hybridsocial-app

Files: *
Copyright: 2026 qfiber, SalehGNUTUX and contributors
License: AGPL-3
 The full text is in /usr/lib/hybridsocial/LICENSE
EOF
install -m 644 LICENSE "$deb/usr/lib/hybridsocial/LICENSE"
chmod 644 "$deb/usr/share/doc/hybridsocial/copyright"
# ~ sorts before the final release: 0.1.0~beta.4 < 0.1.0.
cat > "$deb/DEBIAN/control" <<EOF
Package: hybridsocial
Version: ${version/-/\~}
Architecture: amd64
Maintainer: HybridSocial contributors <noreply@github.com>
Installed-Size: $(du -sk "$deb/usr" | cut -f1)
Depends: libc6 (>= $glibc), libstdc++6, libgcc-s1, libgtk-3-0 | libgtk-3-0t64, libmpv2, libsecret-1-0, libepoxy0, libegl1, libgl1, libgles2, zlib1g
Recommends: xdg-utils, ffmpeg, pulseaudio-utils, gnome-keyring | org.freedesktop.secrets, xdg-desktop-portal | zenity
Section: net
Priority: optional
Homepage: https://qfiber.github.io/hybridsocial-app/
Description: Official HybridSocial app
 HybridSocial is a decentralized social platform federated over ActivityPub.
 The app takes on the colours and logo of the server you sign in to.
 .
 ffmpeg and pulseaudio-utils are for recording voice messages; a keyring
 keeps your accounts.
EOF
dpkg-deb --root-owner-group -Zxz --build "$deb" "$out/HybridSocial-$version-amd64.deb"

# ---- AppImage ----
# GTK and what it needs come from the system, so the app follows its theme,
# fonts and input methods. The player's libraries differ in version from one
# distribution to the next, so those go in.
app=$work/AppDir
tree "$app"
libs=$app/usr/lib/hybridsocial/lib
install -m 644 LICENSE "$app/usr/lib/hybridsocial/LICENSE"

needs() { LC_ALL=C ldd "$1" | awk '$2 == "=>" && $3 ~ /^\// {print $3}' | sort -u; }
find_lib() { LC_ALL=C /sbin/ldconfig -p | awk -v n="$1" '$1 == n && /x86-64/ && !found {print $NF; found = 1}'; }
gtk=$(find_lib libgtk-3.so.0)
{ needs "$gtk"; echo "$gtk"; } | xargs -n1 basename | sort -u > "$work/system"
# Never bundled: they belong to the machine's drivers and sound setup, or the
# drivers need them, at their own version: with an older libstdc++ in here,
# Mesa does not load on a newer system and the app ends at once.
cat >> "$work/system" <<EOF
libasound.so.2
libdrm.so.2
libEGL.so.1
libgbm.so.1
libGL.so.1
libGLX.so.0
libGLdispatch.so.0
libstdc++.so.6
libgcc_s.so.1
libresolv.so.2
libX11-xcb.so.1
libxcb-dri2.so.0
libxcb-dri3.so.0
libxcb-present.so.0
libxcb-sync.so.1
libxcb-xfixes.so.0
libwayland-server.so.0
EOF
# GTK's too, but not everywhere, or not under the same name.
grep -vxE 'lib(jpeg|tiff|webp|jbig|Lerc|deflate|sharpyuv|bsd|md)\.so\..*' "$work/system" > "$work/leave"
for l in "$(find_lib libmpv.so.2)" "$(find_lib libsecret-1.so.0)"; do { needs "$l"; echo "$l"; }; done | sort -u |
  while read -r l; do
    grep -qxF "$(basename "$l")" "$work/leave" || install -m 644 "$(readlink -f "$l")" "$libs/$(basename "$l")"
  done
for l in "$libs"/*.so*; do
  case $(basename "$l") in libapp.so | libflutter_linux_gtk.so) continue ;; esac
  patchelf --set-rpath '$ORIGIN' "$l"
done

cat > "$app/AppRun" <<'EOF'
#!/bin/sh
here=$(dirname "$(readlink -f "$0")")
exec "$here/usr/lib/hybridsocial/hybridsocial" "$@"
EOF
chmod 755 "$app/AppRun"
cp "$app/usr/share/applications/$id.desktop" "$app/"
cp "$app/usr/share/icons/hicolor/256x256/apps/$id.png" "$app/"
ln -s "$id.png" "$app/.DirIcon"

runtime=$work/runtime
curl -fsSL -o "$runtime" https://github.com/AppImage/type2-runtime/releases/download/20251108/runtime-x86_64
echo "2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d  $runtime" | sha256sum -c --quiet
mksquashfs "$app" "$work/squashfs" -root-owned -noappend -quiet -no-progress -comp zstd -b 1M
image=$out/HybridSocial-$version-x86_64.AppImage
cat "$runtime" "$work/squashfs" > "$image"
chmod +x "$image"
ls -lh "$out"
