# Licences in ldl-pen-base

ldl-pen-base is a Linux system image that Lacy Digital Labs builds and
publishes **separately** from WillisCorral. It is never bundled into the app;
the app downloads it on first use. Almost everything in it is free software
under its own licence: Debian 13 ("trixie") packages, Node.js from nodejs.org
and the Linux kernel. This folder is copied into every image at
`/usr/share/licenses/ldl-pen-base/` and into the sources bundle.

| Part | Licence | Text |
|---|---|---|
| Linux kernel (`kernel`) | GPL-2.0-only WITH Linux-syscall-note | `GPL-2.0.txt`; the kernel's own `COPYING` and `LICENSES/` are copied into the sources bundle from the exact tree that was built (`LICENSES/linux/`) |
| bash, coreutils, grep, sed, tar, findutils, diffutils, gzip, dpkg, apt and other GNU and Debian tools | GPL-2.0+ or GPL-3.0+ | `GPL-2.0.txt`, `GPL-3.0.txt` |
| git | GPL-2.0-only (parts LGPL-2.1) | `GPL-2.0.txt`, `LGPL-2.1.txt` |
| GNU C library, libstdc++ and libgcc | LGPL-2.1+; GPL-3.0+ with the GCC Runtime Library Exception | `LGPL-2.1.txt`, `GPL-3.0.txt` (exception text in the packages' copyright files) |
| OpenSSL | Apache-2.0 | `Apache-2.0.txt` |
| ca-certificates | MPL-2.0 (Mozilla's certificate list) and GPL-2.0+ | `MPL-2.0.txt`, `GPL-2.0.txt` |
| perl | GPL-1.0+ or Artistic | the package's copyright file |
| Node.js and npm (`/usr/local`) | MIT, with bundled parts under their own licences | `packages/node/LICENSE` |
| curl, OpenSSH client, Python, ripgrep, zlib, and others | curl, BSD, PSF-2.0, MIT/Unlicense, Zlib and similar | each package's copyright file |
| `/sbin/pen-hand` | Proprietary (Lacy Digital Labs) | A separate program that runs in the image; not covered by any licence here and not part of the source offer |

The table is a summary written by hand. The authoritative list is generated
at build time:

- `packages.tsv` (in the image next to this file, and in the sources bundle):
  every installed package with its exact version, its licences (the
  `License:` fields of its machine-readable copyright file, or "see copyright"
  where the file is free-form) and the Debian source package and version it
  was built from.
- `/usr/share/doc/<package>/copyright` in the image (and
  `LICENSES/debian/<package>` in the sources bundle): each Debian package's
  copyright file, with the copyright notices and licence texts that MIT- and
  BSD-style licences require to be reproduced. Licences Debian ships once are
  in `/usr/share/common-licenses/`.
- `packages/node/LICENSE`: Node.js's licence file, which lists the licences
  of everything bundled in Node and npm.

The licence texts in this folder are the standard texts as distributed by
Ubuntu in `/usr/share/common-licenses/`.
