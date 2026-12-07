# ldl-pen-base: the agent pen image

ldl-pen-base is the Linux system that WillisCorral's agent pens boot
(WillisCorral's design document, docs/agent-pens.md, in the williscorral
repository). It is built for two architectures, named as Debian names them:

| Arch | Boots on |
|---|---|
| `arm64` | Apple's Virtualization framework (`VZLinuxBootLoader`) on Apple silicon Macs, and arm64 Linux hosts with `qemu-system-aarch64 -machine virt -accel kvm -cpu host` |
| `amd64` | x86-64 Linux hosts with `qemu-system-x86_64 -machine q35 -accel kvm -cpu host` (Windows later) |

Each architecture's image is three files plus a manifest:

| File | What it is |
|---|---|
| `kernel` | Linux from a kernel.org longterm release, one tarball for both architectures. arm64: the uncompressed `Image` (`VZLinuxBootLoader` needs it uncompressed). amd64: the `bzImage`, which QEMU's `-kernel` takes. Built from `make allnoconfig` plus `kernel/common.config` and `kernel/<arch>.config`: virtio-pci block, console (hvc0), entropy, balloon, vsock and virtiofs, ext4, tmpfs, overlayfs, namespaces, cgroups, seccomp; everything built in, no modules, no network devices, no USB, sound or graphics. arm64 is described by a device tree; amd64 by ACPI (q35's PCIe ECAM window, interrupt controllers and power off), with KVM's paravirtual clock. |
| `root.img` | Raw ext4 root file system: Debian 13 "trixie" for the architecture (`debootstrap --variant=minbase` from a pinned snapshot.debian.org timestamp, the same for both) with bash, coreutils, git, curl, ca-certificates, openssh-client, python3 and ripgrep (no Recommends), Node.js LTS with npm from nodejs.org in `/usr/local`, the `pen` user (uid/gid 1000, home `/home/pen`, bash), `/work` as the default project mount point, and `/sbin/pen-hand` as init. No init system, no getty, no ssh server, no network configuration, no DNS, no compiler; no documentation, manual pages or translations (copyright files stay). |
| `image.json` | `corral_pen::store::ImageInfo`: name, version, arch (`arm64` or `amd64`), extra kernel command line (`rootfstype=ext4`), sha256 of `kernel` and `root.img` (under those two keys for both architectures), and where the sources are published. |
| `SHA256SUMS` | sha256 of every file of the build. |

There is no initrd: the kernel mounts `/dev/vda` itself and starts
`/sbin/pen-hand`, with the runner's command line
`console=hvc0 root=/dev/vda rw init=/sbin/pen-hand quiet pen.config=pen-config`
on both architectures.

The image is published **separately**, as GitHub Releases of this repository
(https://github.com/lacy-digital-labs/williscorral-images/releases), and
downloaded by the app (`williscorral pen image get`). It is never bundled into
the app download.

## Release files

One release per version, tagged `pen-image-v<version>`, carries both
architectures. The app downloads the image files by these names, so they are
a contract with WillisCorral:

| Release file | What it is |
|---|---|
| `kernel.arm64`, `kernel.amd64` | the `kernel` above |
| `root.arm64.img`, `root.amd64.img` | the `root.img` above |
| `image.arm64.json`, `image.amd64.json` | the `image.json` above, with `"arch"` set to the architecture; its sha256 keys stay `kernel` and `root.img`, the names the app stores the files under |
| `SHA256SUMS.arm64`, `SHA256SUMS.amd64` | the sha256 of that architecture's three files under their release names (`sha256sum` format: hash, two spaces, name) |

and the sources (see "Licences and the source offer"):
`linux-<kernel version>.tar.xz` and `node-v<node version>.tar.xz` (one of
each, shared by both architectures), and per architecture
`ldl-pen-base-<version>-<arch>-debian-sources.tar` and
`ldl-pen-base-<version>-<arch>-sources.tar.gz`.

A build (`scripts/build.sh`, and the workflow's artifacts
`ldl-pen-base-image-<arch>` and `ldl-pen-base-sources-<arch>`) keeps the plain
names `kernel`, `root.img`, `image.json`, `SHA256SUMS` and `sources/`, which
`williscorral pen image add` takes. `scripts/release-files.sh` gives them
their release names; the workflow's publish job runs it for both
architectures and refuses to publish unless both architectures' image files
and sources are all there.

## Layout of this folder

```
versions.env            pinned versions and sha256 of everything downloaded,
                        and the williscorral commit pen-hand is built from
kernel/common.config    our kernel options for both architectures (on top of
                        allnoconfig)
kernel/arm64.config     what arm64 adds (device tree, PCI host, PL011, PL031)
kernel/amd64.config     what amd64 adds (64-bit, KVM guest, ACPI, PCIe ECAM)
rootfs/packages.txt     Debian packages added to minbase
rootfs/dpkg-minimal.cfg dpkg path excludes (no docs, man pages, translations)
rootfs/debian.sh        the Debian userland and the pen user
rootfs/node.sh          Node.js and npm from nodejs.org into /usr/local
scripts/build.sh        builds everything for one architecture: kernel, root
                        file system, sources, pack
scripts/build-kernel.sh kernel only (--config-only stops after the config check)
scripts/check-config.sh fails when a fragment's option didn't stick, or when
                        the kernel lacks what a pen of that architecture needs
scripts/build-rootfs.sh root file system tree (userland + pen layout + smoke test)
scripts/fetch-sources.sh Debian source packages and Node's source tarball
scripts/pack.sh         root.img, image.json, SHA256SUMS and the sources folder
scripts/release-files.sh the release's file names for both architectures,
                        and the check that a release is complete
scripts/pin.sh          looks up new versions and their sha256 for versions.env
scripts/test.sh         checks of the scripts that need no network
scripts/qemu-boot.sh    smoke test: boot kernel + root.img under QEMU
LICENSES/               licence texts, copied into every image
SOURCE-OFFER.md         the GPL source offer (to be reviewed with the EULA)
```

The CI workflow is `.github/workflows/pen-image.yml` at the top of this
repository. It runs only when started by hand or for a `pen-image-v*` tag,
with one build per architecture, each on a GitHub-hosted runner of that
architecture (arm64 on `ubuntu-24.04-arm`, amd64 on `ubuntu-24.04`). Started
by hand, it uploads each architecture's image and sources as workflow
artifacts and publishes nothing; for a tag it also publishes both
architectures in one GitHub Release (the repository's README.md says how).
`.github/workflows/pr-checks.yml` runs shellcheck and `scripts/test.sh` on
pull requests.

## Pinning versions

`versions.env` holds every version and checksum. A build never looks anything
up: it downloads exactly what is pinned and stops if a checksum differs.

| Pin | What | Checked by |
|---|---|---|
| `KERNEL_VERSION`, `KERNEL_SHA256` | newest release of `KERNEL_SERIES` | sha256 from kernel.org |
| `DEBIAN_SNAPSHOT` | a snapshot.debian.org timestamp; main, `-updates` and `-security` are read as they were then, so a rebuild installs the same versions | the archive's signed Release files (debootstrap and apt) |
| `NODE_VERSION`, `NODE_SHA256_ARM64`, `NODE_SHA256_AMD64`, `NODE_SRC_SHA256` | newest release of the LTS line `NODE_MAJOR`: its linux-arm64 tarball, its linux-x64 tarball and its source tarball | sha256 from the release's SHASUMS256.txt |

The kernel tarball, the Debian snapshot and Node's source tarball are the same
for both architectures; only Node's binary tarball is pinned per
architecture. The workflow's "pin latest" pins once, in a job of its own, and
both architectures build from that one `versions.env`.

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

Builds are native: build each architecture on a Linux machine of that
architecture, Ubuntu 24.04 or similar. `build.sh` stops at once when `--arch`
isn't the machine's own. For **arm64**: an arm64 cloud VM, a Raspberry Pi 5,
or a Linux VM on the Mac in WillisCorral itself. For **amd64**: any x86-64
Linux machine or VM. From the top of this repository, with a checkout of
williscorral (at `WILLISCORRAL_REF`) beside it for pen-hand:

```sh
sudo apt-get install build-essential flex bison bc libssl-dev libelf-dev \
    e2fsprogs jq file xz-utils curl debootstrap debian-archive-keyring
# arm64:
rustup target add aarch64-unknown-linux-musl
(cd ../williscorral/crates/pen-hand &&
    cargo build --release --target aarch64-unknown-linux-musl)
sudo -E pen/scripts/build.sh --arch arm64 \
    --pen-hand ../williscorral/crates/pen-hand/target/aarch64-unknown-linux-musl/release/pen-hand
ls pen/out/arm64    # kernel  root.img  image.json  SHA256SUMS  sources/
# amd64:
rustup target add x86_64-unknown-linux-musl
(cd ../williscorral/crates/pen-hand &&
    cargo build --release --target x86_64-unknown-linux-musl)
sudo -E pen/scripts/build.sh --arch amd64 \
    --pen-hand ../williscorral/crates/pen-hand/target/x86_64-unknown-linux-musl/release/pen-hand
ls pen/out/amd64
```

Every step script takes `--arch arm64` or `--arch amd64` (or `PEN_ARCH` in
the environment) and defaults to the machine's own architecture. Each
architecture builds in `pen/build/<arch>` and packs into `pen/out/<arch>`;
downloads in `pen/downloads` are shared, so a second build fetches nothing
new (the Debian source packages are mostly the same for both). To give a
build its release names, as the publish job does:

```sh
pen/scripts/release-files.sh --arch arm64 pen/out/arm64 pen/release
pen/scripts/release-files.sh --arch amd64 pen/out/amd64 pen/release
pen/scripts/release-files.sh --check pen/release   # with both architectures
```

`build.sh` needs root because the files in the root file system must be owned
by root and the package manager runs in a chroot. `mkfs.ext4 -d` makes
`root.img` from the tree without loop devices or mounting. The pack step is
reproducible (fixed UUID and hash seed per version and architecture, file
times set to the commit time; `test.sh` checks it), and the userland is
pinned by snapshot, so two builds of one commit should give the same
`root.img`; that has not been verified on a real Debian build yet.

`build-rootfs.sh` ends with a smoke test in the chroot: bash, git, curl, ssh,
python3, rg, node, npm and npx run as the pen user with pen-hand's PATH, and
npm's global prefix is `/usr/local`.

The kernel alone can also be built for the other architecture (with
`gcc-aarch64-linux-gnu` on x86-64, or `gcc-x86-64-linux-gnu` on arm64), which
is enough to check its config on any machine:

```sh
pen/scripts/build-kernel.sh --arch amd64 --config-only  # config + "options stuck" check
pen/scripts/build-kernel.sh --arch arm64 --config-only
pen/scripts/build-kernel.sh --arch arm64                # the Image too
pen/scripts/test.sh                                     # script checks (pack test needs root)
```

`check-config.sh` checks that every option of `kernel/common.config` and
`kernel/<arch>.config` stuck, and that the kernel has what a pen of that
architecture can't do without (its own list: the virtio-pci block disk, hvc0
console, vsock, virtiofs and entropy, devtmpfs, tmpfs, overlayfs, no modules,
no network devices, and for amd64 ACPI, PCIe ECAM and the KVM guest support),
even if someone deletes the line from a fragment.

Smoke-test a build under QEMU (`apt install qemu-system-arm` for arm64,
`qemu-system-x86` for amd64):

```sh
pen/scripts/qemu-boot.sh pen/out/arm64/kernel pen/out/arm64/root.img
pen/scripts/qemu-boot.sh pen/out/amd64/kernel pen/out/amd64/root.img
```

It reads the architecture from the kernel file (or take `--arch`), uses KVM
when `/dev/kvm` is there and the machine is the image's architecture, and
otherwise emulates the CPU (slower, but the kernel is small). For arm64 it
uses QEMU's `virt` machine with the console on its serial port instead of
hvc0; for amd64 the `q35` machine with the console on hvc0, as the runner
has it, and the kernel's earliest messages on the legacy serial port
(`earlyprintk`, no driver needed). With a real pen-hand you should reach
pen-hand's own output; any kernel panic before that means the kernel config
is missing something. (Debian's own `/sbin/init` isn't there either, so
without pen-hand the kernel stops at "No working init found".)

### What the amd64 runner needs from QEMU

The amd64 kernel expects the machine WillisCorral's Linux runner gives it:
`-machine q35` (ACPI describes the PCIe root complex, its ECAM window and
power off; a pen powers off through ACPI S5), `-accel kvm -cpu host`
(kvmclock), `-kernel` with the bzImage and the runner's command line, and
virtio-pci devices only: `virtio-blk-pci` for `/dev/vda`, `virtio-serial-pci`
with a `virtconsole` for hvc0, `vhost-vsock-pci` (the guest reaches the host
at CID 2), `vhost-user-fs-pci` for each virtiofs share (with shared memfd guest
memory for virtiofsd), `virtio-rng-pci`, and `-nic none`. With `-no-reboot`
QEMU ends when the guest reboots, which is what a kernel panic does after one
second (`CONFIG_PANIC_TIMEOUT=1`), as Apple's engine does on a Mac. There is
no 8250 serial driver, VGA console or keyboard driver to rely on. The amd64
kernel takes at most 64 virtual CPUs (the x86 default `NR_CPUS`; arm64: 256).

## Size

Expected, from an estimate for arm64 (check the build log's "root file
system: N MB" after the first real build of each architecture; amd64 should be
close): the tree is about 400 MB, roughly 230 MB of
Debian (minbase plus git and perl, python3, curl, openssh-client, ripgrep,
with docs, manuals and translations stripped) and 160 MB of Node.js (its
`node` binary alone is 153 MB; measured). The build stops above 512 MB
(`ROOT_MAX_USED_MB`). `root.img` is that plus 30%
plus 512 MB of room (`ROOT_ROOM_MB`), so about 1 GB: the room is what one
kit's `npm install -g` needs (Claude Code and Codex each unpack about 420 MB of
native binaries; npm's download cache for root is in `/run`, a tmpfs). Once the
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
williscorral pen image add pen/out/arm64      # or pen/out/amd64
williscorral pen images
```

`pen image add DIR` takes a folder with `kernel`, optional `initrd`, `root.img`
and `image.json` (the plain names of a build, not the release names) and
registers it in `<app dir>/PenImages/<name>/`. A pen spec
then names it with `"image": "ldl-pen-base"`.

## Why Debian

The userland is Debian (the product owner's decision). It uses glibc, so the
prebuilt arm64 and x64 binaries that agent kits download from npm run as they
are (Claude Code's `@anthropic-ai/claude-code-linux-arm64` and `-linux-x64`
are built for glibc; Codex publishes no musl build for arm64). The image's apt points at
deb.debian.org and security.debian.org for a user who opens the gate to them;
its package lists are not shipped.

## Licences and the source offer

The image is GPL software: the Linux kernel (GPL-2.0), bash, coreutils and
glibc's tools (GPL-3.0, LGPL), git (GPL-2.0) and more, plus many permissively
licensed packages and Node.js (MIT). It is a separate download from
WillisCorral and is not linked to it, but Lacy Digital Labs distributes it,
so with every published image, of either architecture, LDL must:

1. **Ship the licence texts in the image.** Done by the build: every Debian
   package keeps `/usr/share/doc/<package>/copyright`, and
   `/usr/share/licenses/ldl-pen-base/` holds `LICENSES/`, `SOURCE-OFFER.md`,
   `packages.tsv` (every package with version, licence and source package)
   and Node's `LICENSE` (`packages/node/`).
2. **Publish the corresponding sources next to the image**, in the same
   release (the workflow's publish job does this for every tag, and refuses
   to publish unless both architectures' sources are there). Each
   architecture's build makes `out/<arch>/sources/`:
   - `linux-<version>.tar.xz`, the kernel tarball the `kernel` was built from
     (the same file for both architectures, published once);
   - `ldl-pen-base-<version>-<arch>-debian-sources.tar`, every Debian source
     package (`.dsc` and its files) the installed packages of that
     architecture were built from, at the exact versions, fetched from
     snapshot.debian.org (most are the same for both architectures; each tar
     is complete on its own);
   - `node-v<version>.tar.xz`, Node.js's source tarball (the same for both
     architectures, published once);
   - `ldl-pen-base-<version>-<arch>-sources.tar.gz` with that architecture's
     kernel config and fragments, the package and source lists, every
     package's copyright file, these build scripts, the licence texts and a
     `manifest.json` tying them together.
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
