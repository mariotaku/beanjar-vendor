#!/bin/sh
# SPDX-FileCopyrightText: Mariotaku <git@mariotaku.me> and the Beanjar contributors
# SPDX-License-Identifier: GPL-2.0-or-later
# Build virglrenderer for Debian 13, for this machine's architecture (amd64 or arm64), installed
# with the prefix /usr/lib/beanjar/virglrenderer, and pack that prefix's contents as a tarball.
# Run as root in a throwaway debian:trixie container: it installs the build dependencies into the
# system it runs in, and installs the build into the prefix.
#
#   virglrenderer/linux/build.sh [OUT]     default OUT: build/virglrenderer-linux in the repository
#
# VERSION holds the version, virglrenderer's upstream release plus a Beanjar revision
# (1.1.0+beanjar1). Its upstream part names the tag archive, downloaded from freedesktop.org's
# GitLab and checked against virglrenderer.sha256 (the same file as Debian's orig tarball).
# patches/*.patch are applied in order. It is configured as Debian 13's libvirglrenderer1 is
# (debian/rules of virglrenderer 1.1.0-2), built with Debian's default build flags
# (dpkg-buildflags, hardening=+all), and its test suite runs on Mesa's software renderer. The
# result is OUT/virglrenderer-<version>-<arch>.tar.xz, whose root is the prefix:
#
#   lib/libvirglrenderer.so.1*          stripped
#   libexec/virgl_render_server         Venus' render server, which the library starts from here
#   lib/pkgconfig/virglrenderer.pc      prefix=${pcfiledir}/../..: usable where unpacked
#   include/virgl/
#   share/doc/virglrenderer/            upstream COPYING, NOTICE
#   BUILDINFO                           what was built from what, and its Depends
#
# BUILDINFO is in Debian control syntax; its Depends field is dpkg-shlibdeps' for the library and
# the render server. test-tarball.sh then builds and runs fence-check.c against the tarball
# unpacked in another directory, with the installed prefix removed.
set -eu
umask 022
TOP=$(cd "$(dirname "$0")" && pwd)
OUT=${1:-$TOP/../../build/virglrenderer-linux}
OUT=$(mkdir -p "$OUT" && cd "$OUT" && pwd)
export DEBIAN_FRONTEND=noninteractive
PREFIX=/usr/lib/beanjar/virglrenderer

die() { echo "build.sh: $*" >&2; exit 1; }
step() { echo "== $* ($(date -u +%T))"; }
[ "$(id -u)" = 0 ] || die "run as root in a throwaway Debian 13 container"
grep -q '^VERSION_ID="13"' /etc/os-release || die "Debian 13 required"
arch=$(dpkg --print-architecture)
case $arch in amd64|arm64) ;; *) die "amd64 or arm64, not $arch" ;; esac
version=$(cat "$TOP/VERSION")
upstream=${version%%+beanjar*}
[ "$upstream" != "$version" ] || die "VERSION $version is not <virglrenderer version>+beanjar<N>"
t0=$(date +%s)

step "build dependencies"
apt-get update
# Debian's Build-Depends of virglrenderer 1.1.0-2, less debhelper and dh-exec; the Mesa drivers,
# libEGL and libOpenGL for the tests, which run on llvmpipe without a GPU.
apt-get install -y --no-install-recommends \
	ca-certificates curl xz-utils bzip2 patch gcc libc6-dev dpkg-dev binutils meson ninja-build \
	pkgconf python3 python3-setuptools check \
	libdrm-dev libegl1-mesa-dev libepoxy-dev libgbm-dev libva-dev libvulkan-dev \
	libegl-mesa0 libgl1-mesa-dri libegl1 libopengl0

step "sources"
f=virglrenderer-$upstream.tar.bz2
url=https://gitlab.freedesktop.org/virgl/virglrenderer/-/archive/$upstream/$f
mkdir -p "$OUT/download"
grep "  $f\$" "$TOP/virglrenderer.sha256" > "$OUT/download/$f.sha256" ||
	die "virglrenderer.sha256 has no checksum for $f"
if ! (cd "$OUT/download" && sha256sum -c --status "$f.sha256" 2>/dev/null); then
	curl -fL --retry 3 -o "$OUT/download/$f.part" "$url"
	mv "$OUT/download/$f.part" "$OUT/download/$f"
	(cd "$OUT/download" && sha256sum -c "$f.sha256")
fi
rm "$OUT/download/$f.sha256"
SRC=$OUT/src
rm -rf "$SRC" "$PREFIX"
mkdir -p "$SRC"
tar -C "$SRC" -xjf "$OUT/download/$f"
S=$SRC/virglrenderer-$upstream
for p in "$TOP"/patches/*.patch; do
	echo "applying $(basename "$p")"
	patch -d "$S" -p1 --batch --forward --quiet < "$p"
done
# the version string comes from git when the source is in a work tree; it is not, and OUT may be
# inside this repository's
export GIT_CEILING_DIRECTORIES="$SRC"

step "virglrenderer $upstream"
# Debian's build flags, as debhelper would set them
eval "$(DEB_BUILD_MAINT_OPTIONS=hardening=+all dpkg-buildflags --export=sh)"
# debian/rules' options on amd64 and arm64 (Venus and its render server are left out on armel
# only), with the prefix's own libexec for the render server
set -- -Dtests=true -Dvideo=true -Drender-server=true -Drender-server-worker=process \
	-Dvenus=true
meson setup "$SRC/obj" "$S" --prefix="$PREFIX" --libdir=lib --libexecdir=libexec \
	--includedir=include --buildtype=plain --wrap-mode=nodownload "$@"
meson compile -C "$SRC/obj"
# Debian skips the tests, which want a GPU; on llvmpipe, through Mesa's surfaceless platform,
# they need none
LIBGL_ALWAYS_SOFTWARE=1 GALLIUM_DRIVER=llvmpipe VRENDTEST_USE_EGL_SURFACELESS=1 \
	meson test -C "$SRC/obj" -t 10 --print-errorlogs
meson install -C "$SRC/obj" --no-rebuild

step "tree"
# virgl_test_server is Debian's virgl-server package, not the library's
rm -rf "${PREFIX:?}/bin"
rm -f "$PREFIX"/lib/*.a
for l in "$PREFIX"/lib/*.so.*.* "$PREFIX/libexec/virgl_render_server"; do
	[ -L "$l" ] || strip --strip-unneeded "$l"
done
[ -x "$PREFIX/libexec/virgl_render_server" ] || die "no render server in $PREFIX/libexec"
strings "$PREFIX"/lib/libvirglrenderer.so.1.* | grep -qx "$PREFIX/libexec/virgl_render_server" ||
	die "libvirglrenderer does not start the render server from $PREFIX/libexec"
mkdir -p "$PREFIX/share/doc/virglrenderer"
install -m 0644 "$S/COPYING" "$PREFIX/share/doc/virglrenderer/COPYING"
install -m 0644 "$TOP/NOTICE" "$PREFIX/share/doc/virglrenderer/NOTICE"
# As Debian does (#1019485): Requires.private names the libraries of a static build, which
# there is none of, and would make pkg-config fail without their .pc files. The .pc file finds
# the tree from its own place, so it needs no --define-prefix and no sysroot.
pc=$PREFIX/lib/pkgconfig/virglrenderer.pc
grep -qx "prefix=$PREFIX" "$pc" || die "$pc: prefix is not $PREFIX"
# shellcheck disable=SC2016 # ${pcfiledir} is pkg-config's
sed -i -e '/^Requires\.private:/d' -e 's|^prefix=.*|prefix=${pcfiledir}/../..|' "$pc"
! readelf -d "$PREFIX"/lib/libvirglrenderer.so.1 | grep -qE 'RPATH|RUNPATH' ||
	die "libvirglrenderer has a RUNPATH"

# dpkg-shlibdeps runs on a copy of the tree in a debhelper-like package tree
SHL=$OUT/shlibdeps
rm -rf "$SHL"
mkdir -p "$SHL/debian/beanjar-virglrenderer/DEBIAN" "$SHL/debian/beanjar-virglrenderer$PREFIX"
printf 'Source: beanjar-virglrenderer\n\nPackage: beanjar-virglrenderer\nArchitecture: any\n' \
	> "$SHL/debian/control"
cp -a "$PREFIX/lib" "$PREFIX/libexec" "$SHL/debian/beanjar-virglrenderer$PREFIX/"
lib=$(cd "$PREFIX/lib" && ls libvirglrenderer.so.1.*)
depends=$(cd "$SHL" && dpkg-shlibdeps -O \
	"debian/beanjar-virglrenderer$PREFIX/lib/$lib" \
	"debian/beanjar-virglrenderer$PREFIX/libexec/virgl_render_server" |
	sed -n 's/^shlibs:Depends=//p')
[ -n "$depends" ] || die "dpkg-shlibdeps reported no dependencies"
rm -rf "$SHL"
{
	echo "Program: virglrenderer"
	echo "Version: $version"
	echo "Architecture: $arch"
	echo "Debian-Release: $(cat /etc/debian_version)"
	echo "Prefix: $PREFIX"
	echo "Sonames: libvirglrenderer.so.1"
	echo "Pkg-Config: virglrenderer $(sed -n 's/^Version: //p' "$pc")"
	echo "Sources:"
	sed -n "s|^\([0-9a-f]*\)  $f\$| $f \1 $url|p" "$TOP/virglrenderer.sha256"
	echo "Patches:"
	for p in "$TOP"/patches/*.patch; do
		echo " $(basename "$p") $(sha256sum < "$p" | cut -d' ' -f1)"
	done
	echo "Meson-Options: $*"
	echo "Depends: $depends"
} > "$PREFIX/BUILDINFO"
cat "$PREFIX/BUILDINFO"

step "tarball"
tarball=$OUT/virglrenderer-$version-$arch.tar.xz
# file dates clamped to the release's (its archive's date for COPYING), so equal sources give an
# equal tarball
SOURCE_DATE_EPOCH=$(stat -c %Y "$S/COPYING")
tar -C "$PREFIX" --sort=name --owner=0 --group=0 --numeric-owner \
	--mtime="@$SOURCE_DATE_EPOCH" --clamp-mtime -cJf "$tarball" .
tar -tvJf "$tarball"
rm -rf "$SRC" "$PREFIX"

step "test"
sh "$TOP/test-tarball.sh" "$tarball" "$OUT/test"
echo "$tarball: built in $(( $(date +%s) - t0 )) s"
