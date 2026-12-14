# virglrenderer/linux: virglrenderer 1.1.0 for Debian

[virglrenderer](https://gitlab.freedesktop.org/virgl/virglrenderer), the host side of the guest's
virgl (virtio-gpu 3D) driver, built for Debian 13 (trixie) on amd64 and arm64 with a fence fix.
[Beanjar](https://github.com/mariotaku/beanjar)'s QEMU (`qemu-system-aarch64` and its
`vhost-user-gpu` backend) loads it in place of Debian's `libvirglrenderer1`. The result is a
tarball of the installed tree, not a package: Beanjar's own packaging turns it into a `.deb`. The
macOS build of virglrenderer, from `main` for OpenGL ES hosts, is the parent directory's
([`../README.md`](../README.md)).

## Why

virglrenderer 1.1.0, the release Debian 13 ships, and `main` lose a fence when a context is
destroyed while the fence sync thread waits on a fence of another context
(`patches/0001-vrend-only-drop-the-waited-on-fence-of-the-context-d.patch`). QEMU's
`vhost-user-gpu` creates all its fences on context 0, so a guest that destroys a GL context at
the wrong moment loses the fence of a command, which the backend then answers only with a later
fence: a guest compositor waiting on that command stalls until something else renders, for
minutes on an idle guest.

## What is built

virglrenderer 1.1.0, upstream's tag archive, with the patch below, configured as Debian 13's
`libvirglrenderer1` 1.1.0-2 is (its `debian/rules`, from `apt-get source virglrenderer` on
trixie): `-Dtests=true -Dvideo=true -Drender-server=true -Drender-server-worker=process
-Dvenus=true`, the options of every architecture but armel, with Debian's default build flags
(`dpkg-buildflags`, `hardening=+all`). Debian carries no patches of its own on 1.1.0-2. The
library's soname, version and exported symbols are Debian's (`libvirglrenderer.so.1.9.0`), and so
is its `Depends`.

The test suite runs, which Debian skips because it wants a GPU: here it runs on Mesa's llvmpipe
through the surfaceless platform (`VRENDTEST_USE_EGL_SURFACELESS=1`), all eight tests.

Left out, as Debian leaves them to other packages: `virgl_test_server` (Debian's `virgl-server`)
and the static library. As Debian does (bug 1019485), `Requires.private` is removed from
`virglrenderer.pc`. Venus' render server is installed in the prefix's `libexec`, where the
library starts it from.

The prefix is `/usr/lib/beanjar/virglrenderer`, out of the way of Debian's `libvirglrenderer1`,
which stays installed for everything else. A program loads this copy only when it is pointed at
`lib/` (run path or `LD_LIBRARY_PATH`).

### Patches

`0001-vrend-only-drop-the-waited-on-fence-of-the-context-d.patch`: `vrend_free_fences_for_context()`
frees the fences of the context being destroyed and marks the fence the sync thread is waiting on
invalid, by clearing its context, since the thread still holds it. It did that to the waited-on
fence whatever context it belonged to, so `vrend_renderer_check_fences()` later freed a fence of
another context as invalid, without calling `write_fence` for it. The patch marks it only when it
belongs to the context being destroyed, as the fence lists before it are filtered. Not upstream
(checked against `main` at `01637fc76f59`, where the same code is in `src/vrend/vrend_renderer.c`;
the macOS build carries the same change as its `0008`).

## The tarball

`virglrenderer-<version>-<arch>.tar.xz`, for example `virglrenderer-1.1.0+beanjar1-amd64.tar.xz`.
The version in `VERSION` is virglrenderer's upstream release and the revision of this directory's
build of it. Its root is the prefix:

| Path | |
|---|---|
| `lib/libvirglrenderer.so.1.9.0` | the library, stripped, with its soname and development links; no static library |
| `libexec/virgl_render_server` | Venus' render server, stripped |
| `include/virgl/` | the headers |
| `lib/pkgconfig/virglrenderer.pc` | `prefix=${pcfiledir}/../..`, without `Requires.private` |
| `share/doc/virglrenderer/` | upstream's `COPYING`, and `NOTICE` for the code virglrenderer includes from elsewhere |
| `BUILDINFO` | program, version, architecture, Debian release, prefix, soname, the source and patch checksums, the Meson options, and `Depends` |

`BUILDINFO` is in Debian control syntax. Its `Depends` is what `dpkg-shlibdeps` reports for the
library and the render server, for the package built from the tarball to depend on; for amd64:

```
Depends: libc6 (>= 2.38), libdrm2 (>= 2.4.38), libepoxy0 (>= 1.5.4), libgbm1 (>= 8.1~0), libva-drm2 (>= 1.1.0), libva2 (>= 2.2.0), libvulkan1 (>= 1.2.131.2), libx11-6
```

## Sources

`virglrenderer.sha256` pins GitLab's archive of the tag `1.1.0` by SHA-256, the same file as
Debian's `virglrenderer_1.1.0.orig.tar.bz2`; `build.sh` downloads it and checks it before anything
else.

## Building

`virglrenderer/linux/build.sh` installs the build dependencies with apt and installs the build
into `/usr/lib/beanjar/virglrenderer`, so run it as root in a throwaway `debian:trixie` container
on the architecture you want (amd64 or arm64), for example from the top of a clone:

```sh
docker run --rm -v "$PWD:/src:ro" -v "$PWD/build:/out" debian:trixie /src/virglrenderer/linux/build.sh /out/virglrenderer-linux
```

The tarball is written to `build/virglrenderer-linux/virglrenderer-<version>-<arch>.tar.xz`.
`build.sh` ends by running `virglrenderer/linux/test-tarball.sh` on it, with the installed prefix
removed: the tarball is unpacked in another directory, and `fence-check.c` is built against it
with pkg-config and run on llvmpipe. The program starts virglrenderer as `vhost-user-gpu` does,
with its own EGL and the fence sync thread (here on the surfaceless platform), reads the virgl
capability sets, and 500 times creates a context, a fence on context 0 and destroys the context,
waiting each time for the fence to come back. That is the path the patch changes, but without GPU
work the sync thread waits too briefly for an unpatched build to lose a fence there: it checks
that the library works, not that the bug is gone. A build takes about a minute, dependencies
included.

## Continuous integration and releases

The virglrenderer workflow (`.github/workflows/virglrenderer.yml`) runs
`virglrenderer/linux/build.sh` in a `debian:trixie` container on GitHub's amd64 and arm64 runners,
natively on each, tests included. Pushes and pull requests that change `virglrenderer/linux/` or
the workflow only check that it builds. A manual run (Actions, virglrenderer, "Run workflow") also
uploads the tarballs as the run's artifacts `beanjar-virglrenderer-amd64` and
`beanjar-virglrenderer-arm64`.

To release, push a tag `virglrenderer-<version>` matching `VERSION`, for example
`virglrenderer-1.1.0+beanjar1`; a tag that does not match fails the build. The workflow builds
both architectures and publishes a GitHub release named after the tag with the two tarballs and a
`SHA256SUMS` file. The macOS build's releases share the `virglrenderer-` prefix with a `+git`
version (`virglrenderer-1.3.0+git20261111.01637fc7+beanjar1`); the workflow does not run for those.

## Licence

virglrenderer is licensed under the MIT licence, and so is the patch here, as a change to it
(`LICENSES/MIT.txt`). It includes some code from elsewhere under the BSD-3-Clause and Boost
licences; `NOTICE` lists it and is installed with the library. The build scripts, the check
program, the workflow and the documentation are GPL-2.0-or-later (the repository's `LICENSE`);
every file carries an SPDX header or is covered by the repository's `REUSE.toml`.
