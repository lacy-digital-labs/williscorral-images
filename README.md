# williscorral-images

Build and distribution of the Linux images that WillisCorral's agent pens boot.

Each image is built here by GitHub Actions, for arm64 (Apple silicon Macs and arm64 Linux hosts) and
amd64 (x86-64 Linux hosts; Windows later), and published as a GitHub Release of this repository
(https://github.com/lacy-digital-labs/williscorral-images/releases), with the complete corresponding
source of the open-source software in it attached to the same release. WillisCorral downloads an image
with `williscorral pen image get [VERSION]`.

The repository is private until the first images are ready to publish.

| Folder | What |
|---|---|
| `pen/` | ldl-pen-base, the agent pen base image: build scripts, kernel configs, pins, licence texts and the source offer. `pen/README.md` describes the image in full. |
| `.github/workflows/pen-image.yml` | Builds ldl-pen-base for arm64 and amd64, and publishes both for `pen-image-v*` tags. |
| `.github/workflows/pr-checks.yml` | Runs shellcheck and `pen/scripts/test.sh` on pull requests. |

Later images get their own folder beside `pen/`.

## Building

Actions > **pen-image** > **Run workflow**. It builds each architecture natively on a GitHub-hosted
runner of that architecture (arm64 on `ubuntu-24.04-arm`, amd64 on `ubuntu-24.04`) and uploads, per
architecture, the image (`ldl-pen-base-image-arm64`, `ldl-pen-base-image-amd64`: `kernel`, `root.img`,
`image.json`, `SHA256SUMS`, the plain names `williscorral pen image add` takes) and its sources
(`ldl-pen-base-sources-arm64`, `ldl-pen-base-sources-amd64`) as workflow artifacts. A run started this
way **publishes nothing**.

Everything the build downloads is pinned in `pen/versions.env`. Tick **pin latest** to pin the newest
kernel, Debian snapshot and Node.js LTS release first; a job of its own pins once, both architectures
build from that one file, and the run uploads the new `versions.env` (artifact `versions.env`) for you
to review and commit. `WILLISCORRAL_REF` in the same file is the williscorral commit pen-hand is built
from; change it by hand.

To build on your own arm64 or x86-64 Linux machine, see `pen/README.md`.

## Publishing

1. Set `IMAGE_VERSION` in `pen/versions.env` to the new version and commit it to `main`.
2. Push the tag `pen-image-v<IMAGE_VERSION>` on that commit, for example
   `git tag pen-image-v0.1.0 && git push origin pen-image-v0.1.0`.

The workflow checks that the tag matches `IMAGE_VERSION`, builds both architectures, and creates one
release `pen-image-v<version>` with both architectures' image files and every source file. Only a pushed
`pen-image-v*` tag publishes; nothing else does, and the publish job refuses to publish unless both
architectures' image files and sources are all there.

The release's file names are a contract with the WillisCorral app, which downloads them:

| Release file | What |
|---|---|
| `kernel.arm64`, `kernel.amd64` | the kernel (arm64: uncompressed `Image`; amd64: `bzImage`) |
| `root.arm64.img`, `root.amd64.img` | the root file system, raw ext4 |
| `image.arm64.json`, `image.amd64.json` | `corral_pen::store::ImageInfo`, `"arch"` set to the architecture (sha256 keys stay `kernel` and `root.img`) |
| `SHA256SUMS.arm64`, `SHA256SUMS.amd64` | sha256 of that architecture's three files above, under these names |
| `linux-<kernel version>.tar.xz`, `node-v<node version>.tar.xz` | kernel and Node.js sources, shared by both architectures |
| `ldl-pen-base-<version>-<arch>-debian-sources.tar`, `ldl-pen-base-<version>-<arch>-sources.tar.gz` | each architecture's Debian source packages, and its bundle of kernel config, package lists, licences, build scripts and `SOURCE-OFFER.md` |

**The repository must be public before users can download images.** While it is private, only its
members can see the releases, and `williscorral pen image get` says the image repository may not be
public yet.

## The GPL source offer

The images contain GPL and LGPL software (the Linux kernel, Debian's GNU tools, git and more). With
every image, its sources are published in the same release: the kernel tarball, every Debian source
package of each architecture, the Node.js source tarball, and per architecture a bundle with the kernel
config, package lists, licence texts and these build scripts. `pen/SOURCE-OFFER.md` is the written offer (copied into each image and into the
sources bundle); requests go through https://www.lacydigitallabs.com/support.html.

`/sbin/pen-hand`, the image's init and command runner, is Lacy Digital Labs' own proprietary program.
Its source stays in the private williscorral repository and is not part of the source offer.

## Deploy key

The workflow builds pen-hand by checking out `lacy-digital-labs/williscorral` (private) at
`WILLISCORRAL_REF`, with a read-only deploy key. Until it is set up, the workflow stops at once with an
error saying so. To set it up, once:

1. Make a key pair just for this, with no passphrase:
   `ssh-keygen -t ed25519 -N '' -C williscorral-images -f williscorral-images-key`
2. In **williscorral**: Settings > Deploy keys > Add deploy key. Paste
   `williscorral-images-key.pub`, and leave **Allow write access** unticked.
3. In **williscorral-images** (this repository): Settings > Secrets and variables > Actions > New
   repository secret, named `WILLISCORRAL_DEPLOY_KEY`, with the whole of the private key file
   `williscorral-images-key` as its value.
4. Delete both key files from your computer.

Copyright (c) 2026 Lacy Digital Labs, LLC.
