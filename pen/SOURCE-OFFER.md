# Source code for ldl-pen-base

> **Draft for review.** Have this text reviewed together with WillisCorral's
> EULA (section 9, CORRAL-39) and delete this box before the first image is
> published. Until then it is a draft and not an offer.

ldl-pen-base `VERSION` is a Linux system image published by Lacy Digital Labs
for WillisCorral's agent pens, in two architectures: `arm64` and `amd64`
(x86-64). Each is built from Debian GNU/Linux 13 ("trixie") for that
architecture, Node.js from nodejs.org and a Linux kernel from kernel.org. It
contains software licensed under the GNU General Public License (GPL)
versions 2 and 3, the GNU Lesser General Public License (LGPL), and other free
software licences. Their texts are in `/usr/share/licenses/ldl-pen-base/` and
in each package's `/usr/share/doc/<package>/copyright` inside the image, and
in the `LICENSES/` folder of the sources bundle.

## Where the source is

Every release of ldl-pen-base at
https://github.com/lacy-digital-labs/williscorral-images/releases (one
release per version, tagged `pen-image-vVERSION`, carrying the images of both
architectures: `kernel.ARCH`, `root.ARCH.img`, `image.ARCH.json` and
`SHA256SUMS.ARCH`) carries, next to the image files, the complete
corresponding source code of that image version, for both architectures, for
as long as the image is offered and for at least three years after. ARCH
below is `arm64` or `amd64`; each architecture's image has its own sources
bundle and Debian sources archive, and the two share the kernel and Node.js
source tarballs:

1. **Linux kernel:** `linux-KERNEL_VERSION.tar.xz`, the exact kernel.org
   tarball the kernels of both architectures were built from (sha256 in each
   `manifest.json`), unmodified, with each architecture's complete build
   configuration (`kernel.config`, and the fragments it was made from,
   `kernel-fragment.config`) and the scripts that built it (`build-scripts/`)
   in that architecture's `ldl-pen-base-VERSION-ARCH-sources.tar.gz`.
2. **Debian packages:** `ldl-pen-base-VERSION-ARCH-debian-sources.tar` holds
   the Debian source package (the `.dsc` file and every file it names) of
   every binary package installed in the ARCH image, at exactly the version
   the binaries were built from, as published by Debian and fetched from
   snapshot.debian.org. `packages.tsv` names each installed package with its
   version, licence and source package; `sources.tsv` lists the source
   packages; `source-files.tsv` gives each file's sha256 (all three in
   `ldl-pen-base-VERSION-ARCH-sources.tar.gz`). Unpack one with
   `dpkg-source -x NAME_VERSION.dsc`.
3. **Node.js:** `node-vNODE_VERSION.tar.xz`, the nodejs.org source tarball of
   the Node.js release installed in `/usr/local` in both architectures' images
   (which includes npm and everything bundled with Node).
4. **Build scripts:** `build-scripts/` in
   `ldl-pen-base-VERSION-ARCH-sources.tar.gz` is the `pen/` folder of the
   williscorral-images repository at the commit named in `manifest.json`,
   which is everything used to control compilation and installation of the
   image.

## Written offer

For at least three years from the date we last distribute a given version of
ldl-pen-base, Lacy Digital Labs will also give anyone who asks a complete
machine-readable copy of the corresponding source code of the GPL- and
LGPL-licensed software in that version, for no more than our cost of
physically performing the transfer. Ask through
https://www.lacydigitallabs.com/support.html, naming the image version and
architecture.

## Not covered

`/sbin/pen-hand` is Lacy Digital Labs' own program. It runs in the image as a
separate program and is not licensed under the GPL; WillisCorral's own licence
(EULA) applies to it. Agents that a kit installs in a running pen (for
example with `npm install -g`) are downloaded by the pen from their
publishers' registries; they are not part of the image and Lacy Digital Labs
does not distribute them.
