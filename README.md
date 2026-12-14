# beanjar-vendor

The patched third-party programs that [Beanjar](https://github.com/mariotaku/beanjar)'s host
packages use. Each lives in its own directory with its patches, the pinned upstream source, its
version in `VERSION` and a build script, and is built for Debian 13 (trixie) on amd64 and arm64 by
its own GitHub Actions workflow, natively on each architecture in a throwaway `debian:trixie`
container. The stack a native VM on macOS needs is built for macOS instead (see "macOS" below).

The result is not a package but a tarball of the built tree, `<program>-<version>-<arch>.tar.xz`
(`<arch>` being Debian's name, `amd64` or `arm64`), with a `BUILDINFO` file and the licence texts
under `share/doc/`. `BUILDINFO` is in Debian control syntax: the program, version, architecture
and Debian release, the prefix, the sources and patches with their SHA-256, and the `Depends` that
`dpkg-shlibdeps` reports for the binaries. Beanjar's packaging turns the tarballs into `.deb`
packages.

Pushes and pull requests that change a program's directory or its workflow check that it builds,
tests included. A manual run of a workflow uploads the tarballs as the run's artifacts
`beanjar-<program>-amd64` and `beanjar-<program>-arm64`. Pushing a tag `<program>-<version>`,
which must match the program's `VERSION`, publishes both tarballs and a `SHA256SUMS` file as a
GitHub release named after the tag.

| Directory | Tarball | Workflow |
|---|---|---|
| [`qemu/`](qemu/README.md) | `qemu-<version>-<arch>.tar.xz`: QEMU 10.0.2 (`qemu-system-aarch64`, `vhost-user-gpu`) with Beanjar's EGL and D-Bus display patches, for `beanjar-qemu` | `.github/workflows/qemu.yml` |
| [`qemu-user/`](qemu-user/README.md) | `qemu-user-<version>-<arch>.tar.xz`: QEMU 10.0.2's `qemu-arm`, static, with the compat bridge that hands a 32-bit ARM userland's system calls to the guest kernel; it runs inside the guest: arm64 for Beanjar's arm64 guest kernel on every host, amd64 (with `qemu-aarch64`) for the experimental x86-64 guest kernel | `.github/workflows/qemu-user.yml` |
| [`neatvnc/`](neatvnc/README.md) | `neatvnc-<version>-<arch>.tar.xz`: neatvnc 1.0.4 with V4L2 H.264 fixes, and aml 1.0, for `beanjar-vnc` | `.github/workflows/neatvnc.yml` |
| [`ffmpeg/`](ffmpeg/README.md) | `ffmpeg-<version>-<arch>.tar.xz`: FFmpeg 7.1.5 with the V4L2 Request API hwaccels, under `/usr/lib/beanjar/ffmpeg` | `.github/workflows/ffmpeg.yml` |
| [`ffmpeg-helper/`](ffmpeg-helper/README.md) | `ffmpeg-helper-<version>-<arch>.tar.xz`: the same FFmpeg with only the decoders, parsers and hardware decoding (VA-API, Vulkan, NVDEC, V4L2 request) of Beanjar's media helper, under `/usr/lib/beanjar/ffmpeg-helper` | `.github/workflows/ffmpeg-helper.yml` |
| [`virglrenderer/linux/`](virglrenderer/linux/README.md) | `virglrenderer-<version>-<arch>.tar.xz`: virglrenderer 1.1.0, as Debian 13 builds it, with a fix for fences lost when a context is destroyed, under `/usr/lib/beanjar/virglrenderer`, for Beanjar's QEMU | `.github/workflows/virglrenderer.yml` |
| [`angle/`](angle/README.md) | `angle-<version>-macos-<arch>.tar.xz`: ANGLE's `libEGL` and `libGLESv2` with the Metal backend, macOS only | `.github/workflows/macos.yml` |
| [`virglrenderer/`](virglrenderer/README.md) | `virglrenderer-<version>-macos-<arch>.tar.xz`: virglrenderer from `main` with OpenGL ES host fixes, and libepoxy with EGL, macOS only | `.github/workflows/macos.yml` |
| [`qemu/`](qemu/README.md) | `qemu-<version>-macos-<arch>.tar.xz`: the same QEMU for macOS | `.github/workflows/macos.yml` |
| [`homebrew/`](homebrew/README.md) | Homebrew bottles of Beanjar's formulae of the macOS stack, `beanjar-angle`, `beanjar-libepoxy`, `beanjar-virglrenderer` and `beanjar-qemu` | `.github/workflows/homebrew.yml` |
| [`testguest/`](testguest/README.md) | `testguest-<version>-armel.tar.xz`: the test guest userland, a 32-bit ARM (EABI softfp, as webOS) root filesystem from Buildroot 2026.02.3 (BusyBox, glibc, Mesa's virgl driver) with its sysroot, and `testguest-<version>-legal-info.tar`; it runs inside the guest, so one build serves every host | `.github/workflows/testguest.yml` |

The patches and build scripts are GPL-2.0-or-later (`LICENSE`), except neatvnc's patches, which
are ISC like neatvnc, and the virglrenderer and libepoxy patches, which are MIT like those; every
file carries an SPDX header or is covered by `REUSE.toml`. Each program keeps its own upstream
licence. The releases of the GPL- and LGPL-licensed programs, QEMU and the two FFmpeg builds,
also carry their source: the upstream QEMU tarball, and FFmpeg's patched source.

## macOS

Native VMs on a Mac need QEMU with OpenGL ES, which a Mac only has through ANGLE on Metal. The
macOS workflow (`.github/workflows/macos.yml`) builds that stack on GitHub's macOS runners
(macos-15, Apple silicon only), one job per tarball, each built against the tarballs of the jobs before it: ANGLE, then libepoxy and
virglrenderer, then QEMU. Their tarballs follow the same contract with two differences. `<arch>`
is `macos-arm64`, and `BUILDINFO`
has the macOS, SDK and Xcode versions instead of the Debian release, and, instead of `Depends`,
`Requires` (the other tarballs of the stack, unpacked into the same directory), `Homebrew` (the
formulae whose libraries it links, at Homebrew's paths) and `Links` (`otool -L`). The libraries
have `@rpath` install names and the pkg-config files locate the tree, so the tarballs work
wherever they are unpacked together. Every run uploads them as the artifacts
`beanjar-<program>-macos-<arch>`. ANGLE's and virglrenderer's are released by hand from a run on
`main`, with `SHA256SUMS`, as the releases `angle-<version>` (with ANGLE's source archive) and
`virglrenderer-<version>`; QEMU's macOS tarball is not released. The same stack is also built as
Homebrew bottles of Beanjar's formulae, which use Homebrew's libraries instead of linking them at
Homebrew's paths ([`homebrew/`](homebrew/README.md)).
