#!/bin/sh
set -eu
: "${APELIN_PACKAGE_DIR:?run this through apelin_project_build}"
: "${APELIN_PROJECT_ROOT:?}" "${APELIN_BOOTSTRAP:?}" "${APELIN_ARCHITECTURE:?}"
: "${APELIN_BUILD_ID:?}" "${TMPDIR:?}"
: "${APELIN_PREFIX?}"
: "${APELIN_CONFIGURATION:?}"

NAME=FolderGrid
PREFS=FolderGridPrefs
PKG=com.apelin.foldergrid
VER=0.1.0
# The preference support component, found through the toolchain's own path: the
# compilers read the real file system, the bootstrap shell a remapped one.
clang_dir="$(dirname "$(command -v clang)")"
jbroot_real="${clang_dir%/usr/lib/apelin/toolchains/*}"
PREF_SUPPORT="$jbroot_real/usr/share/apelin/development/wiki.qaq.apelin.dev.preferences/support"
if [ ! -d "$PREF_SUPPORT" ]; then
	PREF_SUPPORT=/usr/share/apelin/development/wiki.qaq.apelin.dev.preferences/support
fi

stage="$(mktemp -d "${TMPDIR:?}stage.XXXXXX")"
trap 'rm -rf -- "${stage:?}"' EXIT
cd "$APELIN_PROJECT_ROOT"

if [ "$APELIN_BOOTSTRAP" = "roothide" ]; then
	ARCHS="arm64e"
else
	ARCHS="arm64 arm64e"
fi

join() {
	# join <output> <per-arch inputs...>
	out="$1"
	shift
	if [ "$#" -gt 1 ]; then
		lipo -create "$@" -output "$out"
		rm -f -- "$@"
	else
		mv -- "$1" "$out"
	fi
}

tweak_parts=""
prefs_parts=""
for a in $ARCHS; do
	clang -dynamiclib -fobjc-arc -arch "$a" -O2 -g -fvisibility=hidden \
		-DAPELIN_BUILD_ID="\"$APELIN_BUILD_ID\"" \
		-DAPELIN_PACKAGE_ID="\"$PKG\"" \
		-DAPELIN_BOOTSTRAP_ROOTHIDE=$([ "$APELIN_BOOTSTRAP" = roothide ] && echo 1 || echo 0) \
		-framework Foundation -framework UIKit -framework CoreGraphics \
		-o "$stage/$NAME.$a" Sources/FolderGrid.m
	tweak_parts="$tweak_parts $stage/$NAME.$a"
done
# shellcheck disable=SC2086
join "$stage/$NAME.dylib" $tweak_parts
ldid -S "$stage/$NAME.dylib"

if [ ! -d "$PREF_SUPPORT" ]; then
	echo "preference support missing at $PREF_SUPPORT" >&2
	exit 1
fi
for a in $ARCHS; do
	clang -bundle -fobjc-arc -arch "$a" -O2 -g -fvisibility=hidden \
		-I"$PREF_SUPPORT/include" -F"$PREF_SUPPORT/stubs" \
		-framework Preferences -framework Foundation -framework UIKit \
		-o "$stage/$PREFS.$a" Sources/Prefs/FolderGridRootListController.m
	prefs_parts="$prefs_parts $stage/$PREFS.$a"
done
# shellcheck disable=SC2086
join "$stage/$PREFS" $prefs_parts
ldid -S "$stage/$PREFS"

LIB="$stage/pkg$APELIN_PREFIX/Library/MobileSubstrate/DynamicLibraries"
PB="$stage/pkg$APELIN_PREFIX/Library/PreferenceBundles/$PREFS.bundle"
PL="$stage/pkg$APELIN_PREFIX/Library/PreferenceLoader/Preferences"
mkdir -p "$LIB" "$PB" "$PL"
cp -- "$stage/$NAME.dylib" "$LIB/$NAME.dylib"
cp apelin/$NAME.plist "$LIB/$NAME.plist"
cp -- "$stage/$PREFS" "$PB/$PREFS"
cp Resources/Prefs/Info.plist "$PB/Info.plist"
cp Resources/Prefs/Root.plist "$PB/Root.plist"
cp Resources/PreferenceLoader/$NAME.plist "$PL/$NAME.plist"
chmod 0755 "$LIB/$NAME.dylib" "$PB/$PREFS"
chmod 0644 "$LIB/$NAME.plist" "$PB/Info.plist" "$PB/Root.plist" "$PL/$NAME.plist"

mkdir -p "$stage/pkg/DEBIAN"
cat > "$stage/pkg/DEBIAN/control" <<EOF
Package: $PKG
Name: Folder Grid
Version: $VER
Architecture: $APELIN_ARCHITECTURE
Description: Custom Home Screen folder icon grid, N x N (Hello Folder layout replica).
Maintainer: mingzi88066 <mingzi88066@users.noreply.github.com>
Author: mingzi88066
Section: Tweaks
Depends: mobilesubstrate (>= 0.9.5000), preferenceloader, firmware (>= 16.0)
EOF
chmod 0644 "$stage/pkg/DEBIAN/control"

dpkg-deb -b --root-owner-group "$stage/pkg" "$APELIN_PACKAGE_DIR/"
