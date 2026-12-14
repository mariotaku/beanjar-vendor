#!/bin/sh
# SPDX-FileCopyrightText: Mariotaku <git@mariotaku.me> and the Beanjar contributors
# SPDX-License-Identifier: GPL-2.0-or-later
# Check a virglrenderer tarball from build.sh where it is unpacked, not at its prefix: build
# fence-check.c against it with the plain pkg-config (its .pc file locates the tree by
# ${pcfiledir}) and run it, on Mesa's software renderer through the surfaceless platform. The
# program starts virglrenderer with its own EGL and fence sync thread, as QEMU's vhost-user-gpu
# does, reads its capability sets, and creates and destroys contexts around fences on context 0,
# each of which must come back.
#
#   virglrenderer/linux/test-tarball.sh TARBALL [DIR]     default DIR: a new directory next to TARBALL
#
# Needs xz-utils, gcc, pkgconf, the libraries in BUILDINFO's Depends, and Mesa's EGL and
# software renderer (libegl-mesa0, libgl1-mesa-dri) and libOpenGL, which libepoxy loads.
set -eu
die() { echo "test-tarball.sh: $*" >&2; exit 1; }
[ $# -ge 1 ] || die "usage: test-tarball.sh TARBALL [DIR]"
TOP=$(cd "$(dirname "$0")" && pwd)
tarball=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
DIR=${2:-${tarball%.tar.xz}-test}
rm -rf "$DIR"
mkdir -p "$DIR/root"
DIR=$(cd "$DIR" && pwd)
tar -C "$DIR/root" -xJf "$tarball"
version=$(sed -n 's/^Version: //p' "$DIR/root/BUILDINFO")
upstream=${version%%+beanjar*}

unset PKG_CONFIG_SYSROOT_DIR
export PKG_CONFIG_PATH="$DIR/root/lib/pkgconfig"
[ "$(pkg-config --modversion virglrenderer)" = "$upstream" ] ||
	die "virglrenderer.pc is $(pkg-config --modversion virglrenderer), not $upstream"
for v in libdir:lib includedir:include; do
	d=$(pkg-config --variable="${v%:*}" virglrenderer)
	[ "$(realpath "$d")" = "$DIR/root/${v#*:}" ] || die "virglrenderer.pc: ${v%:*} $d is not in $DIR/root"
done

# shellcheck disable=SC2046 # pkg-config's output is a list of options
gcc -O2 -Wall -Werror -o "$DIR/fence-check" "$TOP/fence-check.c" \
	$(pkg-config --cflags --libs virglrenderer) -Wl,-rpath,"$DIR/root/lib"
! ldd "$DIR/fence-check" | grep libvirglrenderer | grep -qv "$DIR/root/lib/" ||
	die "the program did not load libvirglrenderer from $DIR/root/lib: $(ldd "$DIR/fence-check")"
LIBGL_ALWAYS_SOFTWARE=1 GALLIUM_DRIVER=llvmpipe "$DIR/fence-check"
echo "$tarball: built and ran fence-check against it, unpacked in $DIR/root"
