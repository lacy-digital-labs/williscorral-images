# ldl-pen-base: the agent pen image

ldl-pen-base is the Linux system that WillisCorral's agent pens boot
(WillisCorral's design document, docs/agent-pens.md, in the williscorral
repository). It is three files plus a manifest:

| File | What it is |
|---|---|
| `kernel` | Uncompressed arm64 Linux `Image` from a kernel.org longterm release. Apple's `VZLinuxBootLoader` needs it uncompressed. Built from `make allnoconfig` plus `kernel/pen.config`: virtio (PCI and MMIO) block, console, entropy, balloon, vsock and virtiofs, ext4, tmpfs, overlayfs, namespaces, cgroups, seccomp; everything built in, no modules, no network devices, no USB, sound or graphics. |
| `root.img` | Raw ext4 root file system: Debian 13 "trixie" arm64 (`debootstrap --variant=minbase` from a pinned snapshot.debian.org timestamp) with bash, coreutils, git, curl, ca-certificates, openssh-client, python3 and ripgrep (no Recommends), Node.js LTS with npm from nodejs.org in `/usr/local`, the `pen` user (uid/gid 1000, home `/home/pen`, bash), `/work` as the default project mount point, and `/sbin/pen-hand` as init. No init system, no getty, no ssh server, no network configuration, no DNS, no compiler; no documentation, manual pages or translations (copyright files stay). |
| `image.json` | `corral_pen::store::ImageInfo`: name, version, arch `arm64`, extra kernel command line (`rootfstype=ext4`), sha256 of `kernel` and `root.img`, and where the sources are published. |
| `SHA256SUMS` | sha256 of every file. |

There is no initrd: the kernel mounts `/dev/vda` itself and starts
`/sbin/pen-hand`, with the runner's command line
`console=hvc0 root=/dev/vda rw init=/sbin/pen-hand quiet pen.config=pen-config`.

The image is published **separately**, as GitHub Releases of this repository
(https://github.com/lacy-digital-labs/williscorral-images/releases), and
downloaded by the app (`williscorral pen image get`). It is never bundled into
the app download.

## Layout of this folder

```
versions.env            pinned versions and sha256 of everything downloaded,
                        and the williscorral commit pen-hand is built from
kernel/pen.config       our kernel options (on top of allnoconfig)
rootfs/packages.txt     Debian packages added to minbase
rootfs/dpkg-minimal.cfg dpkg path excludes (no docs, man pages, translations)
rootfs/debian.sh        the Debian userland and the pen user
rootfs/node.sh          Node.js and npm from nodejs.org into /usr/local
scripts/build.sh        builds everything: kernel, root file system, sources, pack
scripts/build-kernel.sh kernel only (--config-only stops after the config check)
scripts/check-config.sh fails when an option in kernel/pen.config didn't stick
scripts/build-rootfs.sh root file system tree (userland + pen layout + smoke test)
scripts/fetch-sources.sh Debian source packages and Node's source tarball
scripts/pack.sh         root.img, image.json, SHA256SUMS and the sources folder
scripts/pin.sh          looks up new versions and their sha256 for versions.env
scripts/test.sh         checks of the scripts that need no network
scripts/qemu-boot.sh    smoke test: boot kernel + root.img under QEMU
LICENSES/               licence texts, copied into every image
SOURCE-OFFER.md         the GPL source offer (to be reviewed with the EULA)
```

The CI workflow is `.github/workflows/pen-image.yml` at the top of this
repository. It runs only when started by hand or for a `pen-image-v*` tag, on
GitHub's arm64 Linux runner. Started by hand, it uploads the image and its
sources as workflow artifacts and publishes nothing; for a tag it also
publishes both in one GitHub Release (the repository's README.md says how).
`.github/workflows/pr-checks.yml` runs shellcheck and `scripts/test.sh` on
pull requests.

## Pinning versions

`versions.env` holds every version and checksum. A build never looks anything
up: it downloads exactly what is pinned and stops if a checksum differs.

| Pin | What | Checked by |
|---|---|---|
| `KERNEL_VERSION`, `KERNEL_SHA256` | newest release of `KERNEL_SERIES` | sha256 from kernel.org |
| `DEBIAN_SNAPSHOT` | a snapshot.debian.org timestamp; main, `-updates` and `-security` are read as they were then, so a rebuild installs the same versions | the archive's signed Release files (debootstrap and apt) |
| `NODE_VERSION`, `NODE_SHA256`, `NODE_SRC_SHA256` | newest release of the LTS line `NODE_MAJOR`, linux-arm64 tarball and source tarball | sha256 from the release's SHASUMS256.txt |

To move to newer releases, on any machine that can reach kernel.org,
snapshot.debian.org and nodejs.org (or with the workflow's "pin latest" box):

```sh
pen/scripts/pin.sh               # prints the new lines
pen/scripts/pin.sh --write       # writes them into versions.env
pen/scripts/pin.sh --write node  # only one part: kernel, debian or node
git diff pen/versions.env        # review, then commit
```

`KERNEL_SERIES` names the longterm series to follow (pin.sh warns when a newer
longterm series exists; moving series is a deliberate change: rebuild, run the
config check, boot-test). `NODE_MAJOR` is the Node.js LTS line (pin.sh refuses
a line that isn't LTS and warns when a newer LTS line exists). Bump
`IMAGE_VERSION` for every image you publish.

`WILLISCORRAL_REF` is the commit of the private williscorral repository whose
`crates/pen-hand` goes into the image as `/sbin/pen-hand`. pin.sh doesn't
change it: set it by hand to a full commit hash (for example williscorral's
newest main, `git -C williscorral rev-parse origin/main`) when the image
should carry a newer pen-hand.

## Building locally

On an **arm64 Linux** machine (an arm64 cloud VM, a Raspberry Pi 5, or a Linux
VM on the Mac in WillisCorral itself), Ubuntu 24.04 or similar, from the top
of this repository, with a checkout of williscorral (at `WILLISCORRAL_REF`)
beside it for pen-hand:

```sh
sudo apt-get install build-essential flex bison bc libssl-dev libelf-dev \
    e2fsprogs jq file xz-utils curl debootstrap debian-archive-keyring
rustup target add aarch64-unknown-linux-musl
(cd ../williscorral/crates/pen-hand &&
    cargo build --release --target aarch64-unknown-linux-musl)
sudo -E pen/scripts/build.sh \
    --pen-hand ../williscorral/crates/pen-hand/target/aarch64-unknown-linux-musl/release/pen-hand
ls pen/out          # kernel  root.img  image.json  SHA256SUMS  sources/
```

`build.sh` needs root because the files in the root file system must be owned
by root and the package manager runs in a chroot. `mkfs.ext4 -d` makes
`root.img` from the tree without loop devices or mounting. The pack step is
reproducible (fixed UUID and hash seed, file times set to the commit time;
`test.sh` checks it), and the userland is pinned by snapshot, so two builds of
one commit should give the same `root.img`; that has not been verified on a
real Debian build yet.

`build-rootfs.sh` ends with a smoke test in the chroot: bash, git, curl, ssh,
python3, rg, node, npm and npx run as the pen user with pen-hand's PATH, and
npm's global prefix is `/usr/local`.

On an **x86_64** machine you can build the kernel (cross-compiled with
`gcc-aarch64-linux-gnu`) and run the checks:

```sh
pen/scripts/build-kernel.sh --config-only   # config + "options stuck" check
pen/scripts/build-kernel.sh                 # the Image too
pen/scripts/test.sh                         # script checks (pack test needs root)
```

The root file system needs arm64, or `qemu-user-static` so that the chroot
can run aarch64 programs (slow, but the package scripts then run for real).
Downloads (the kernel, Node and the Debian source packages) are kept in
`downloads/`, so a second build fetches nothing new.

Smoke-test a build under QEMU (`apt install qemu-system-arm`):

```sh
pen/scripts/qemu-boot.sh pen/out/kernel pen/out/root.img
```

It uses QEMU's serial console instead of hvc0. With a real pen-hand you should
reach pen-hand's own output; any kernel panic before that means the kernel
config is missing something. (Debian's own `/sbin/init` isn't there either, so
without pen-hand the kernel stops at "No working init found".)

## Size

Expected, from an estimate (check the build log's "root file system: N MB"
after the first real build): the tree is about 400 MB, roughly 230 MB of
Debian (minbase plus git and perl, python3, curl, openssh-client, ripgrep,
with docs, manuals and translations stripped) and 160 MB of Node.js (its
`node` binary alone is 153 MB; measured). The build stops above 512 MB
(`ROOT_MAX_USED_MB`). `root.img` is that plus 30%
plus 512 MB of room (`ROOT_ROOM_MB`), so about 1 GB: the room is what one
kit's `npm install -g` needs (Claude Code and Codex each unpack about 420 MB of
arm64 binaries; npm's download cache for root is in `/run`, a tmpfs). Once the
pen runner grows each pen's root disk to its `root_gb`, the room can go back
to 256 MB.

## Node.js and npm

Node.js comes from nodejs.org, not Debian: trixie's nodejs is 20.x, Claude
Code needs Node >= 22, and Debian's npm brings several hundred node-*
packages. It is unpacked into `/usr/local` (without C headers, docs and man
pages). npm's global prefix is therefore `/usr/local`: kit setup, which runs
`npm install -g ...` as root, puts the agent in `/usr/local/bin`, on the PATH
pen-hand gives every command. The pen user can't install globally (it can use
`npx` or a project's own `node_modules`). `/usr/local/etc/npmrc` turns off
npm's update notices, funding messages and audit requests, and
`/root/.npmrc` keeps root's download cache in `/run/npm-cache` (memory, root
only) rather than on the root disk.

## Registering an image with WillisCorral

The app downloads LDL's published image from this repository's releases:

```sh
williscorral pen image get           # the newest release
williscorral pen image get 0.1.0     # release pen-image-v0.1.0
```

To use one you built:

```sh
williscorral pen image add pen/out
williscorral pen images
```

`pen image add DIR` takes a folder with `kernel`, optional `initrd`, `root.img`
and `image.json` and registers it in `<app dir>/PenImages/<name>/`. A pen spec
then names it with `"image": "ldl-pen-base"`.

## Why Debian

The userland is Debian (the product owner's decision). It uses glibc, so the
prebuilt arm64 binaries that agent kits download from npm run as they are
(Claude Code's `@anthropic-ai/claude-code-linux-arm64` is built for glibc;
Codex publishes no musl build for arm64). The image's apt points at
deb.debian.org and security.debian.org for a user who opens the gate to them;
its package lists are not shipped.

## Licences and the source offer

The image is GPL software: the Linux kernel (GPL-2.0), bash, coreutils and
glibc's tools (GPL-3.0, LGPL), git (GPL-2.0) and more, plus many permissively
licensed packages and Node.js (MIT). It is a separate download from WillisCorral and is not linked to it,
but Lacy Digital Labs distributes it, so with every published image LDL must:

1. **Ship the licence texts in the image.** Done by the build: every Debian
   package keeps `/usr/share/doc/<package>/copyright`, and
   `/usr/share/licenses/ldl-pen-base/` holds `LICENSES/`, `SOURCE-OFFER.md`,
   `packages.tsv` (every package with version, licence and source package)
   and Node's `LICENSE` (`packages/node/`).
2. **Publish the corresponding sources next to the image**, in the same
   release (the workflow's publish job does this for every tag). The build
   makes `out/sources/`:
   - `linux-<version>.tar.xz`, the kernel tarball the `kernel` was built from;
   - `ldl-pen-base-<version>-debian-sources.tar`, every Debian source package
     (`.dsc` and its files) the installed packages were built from, at the
     exact versions, fetched from snapshot.debian.org;
   - `node-v<version>.tar.xz`, Node.js's source tarball;
   - `ldl-pen-base-<version>-sources.tar.gz` with the kernel config, the
     package and source lists, every package's copyright file, these build
     scripts, the licence texts and a `manifest.json` tying them together.
   Publish all of them with every image (`SOURCE-OFFER.md`).
3. **Say so in the EULA.** WillisCorral's EULA, section 9, says what the pen
   image includes and that its sources are published next to it (CORRAL-39).
   That text is a draft for review and must be final before images ship.

`/sbin/pen-hand` is LDL's own proprietary program; it runs in the image as a
separate program and is not part of the source offer. Its source stays in the
private williscorral repository; the workflow builds it from the commit in
`WILLISCORRAL_REF`. No GPL code is copied into the WillisCorral repository or
this one: these scripts download and build the GPL components for the
separately published image.
