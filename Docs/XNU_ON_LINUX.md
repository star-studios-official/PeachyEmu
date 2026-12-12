# XNU on Linux, and what it would take on this machine

This page answers one question: can the `hackos/` projects put a Darwin kernel
on this computer, and how? It is a reading of the code and the documents. No
kernel was built and nothing was loaded.

## This machine

| Item | Value |
| --- | --- |
| CPU | Intel Core i3-4005U (Haswell, 2 cores, no AVX-512) |
| Kernel | Arch Linux `7.3.6-arch1-1`, also `7.3.6-1-cachyos` installed |
| Headers | `/usr/lib/modules/7.3.6-arch1-1/build` is present |
| Arch | x86_64 |

That is the whole answer to "can `xnulinux` run here": **no, not the arm64 one.**
`xnulinux` loads `xnu.ko` into an arm64 Linux kernel. The machine layer is
called `LINUX64` and the patch series is full of arm64 details: EL0/EL1, PAC,
the vector table. None of it loads on x86_64.

## The six folders, in one line each

| Folder | What it is | Runs here? |
| --- | --- | --- |
| `xnulinux` | XNU as a kernel module inside **arm64** Linux. Boots macOS 27 to the desktop on Apple Silicon VMs and a DGX Spark. | No: wrong architecture |
| `xnulinux-x86_64` | An independent fork that adapts the same design to **Intel and AMD PCs**. Early: no release, no clean-source build, no hardware boot yet. | The only real candidate |
| `hao-patcher` | A macOS 27 **image** patcher for a 2012 Intel MacBook Pro. It installs Apple's own x86_64 kernel and kexts, then patches the image. | No: it patches a macOS install, not a Linux host |
| `anathema` | Its own UEFI loader that starts Apple's Intel macOS 27 kernel and kexts on a PC. | No: it owns the machine, it does not share it with Linux |
| `Stela-backup` | A UEFI boot program with an arm64 to x86-64 translator and a Metal driver for NVIDIA. | No: needs an NVIDIA card and its own boot |
| `UniXNU` | A UEFI environment for iOS and macOS on non-Apple **arm64** boards. | No: wrong architecture |

## What `xnulinux-x86_64` actually has

From its own documents, on the date they carry:

- Target: XNU **Monterey 8020.140.41**. Tahoe is in preparation, Golden Gate is
  research only.
- A shared candidate builds: 1,118 objects, 23,340 external names, zero
  undefined symbols.
- The Linux side still fails `MODPOST`: **27 exports are withheld**.
- The provider image and the loadable module are still missing.
- The module pair is pinned to `7.3.5-2-liquorix-amd64`. This machine runs
  `7.3.6-arch1-1`, so the pair would have to be rebuilt against the running
  kernel.
- Its verdict on hardware: "Five Linux-only foundation boots, not five XNU
  boots."

So the port exists as source and as tests, not as something to install. That is
the honest starting point.

## Why `hao-patcher` does not patch the same thing

`hao-patcher` is a set of ordered changes to a **macOS image**. One patch is a
JSON recipe plus files:

```json
{
  "id": "darwin27-kernel",
  "stage": "oclp-hook",
  "install": [{ "to": "System/Library/Kernels/kernel", "from": "artifact:darwin27_kernel" }]
}
```

Its kernel patch installs Apple's own `x86_64` kernel from the IPSW and relinks
the boot kernel collection. The others (`golden-gate-model-gates-mbp92`,
`golden-gate-wifi-compat`, `golden-gate-windowserver-filter`,
`golden-gate-corespotlight-compat`) relax checks in an installed system.

`xnulinux` does the opposite: it **builds XNU from source** and replaces the
machine layer with `linux64`. There is no kernel collection to relink, and
Apple's prebuilt kernel cannot be loaded as a Linux module. So hao's patches
cannot be applied to `xnulinux` as they are.

What does carry over is the **list of gates**. Hao's patch names are a map of
what XNU checks before it will run on hardware Apple did not ship:

| hao patch | The gate it relaxes | Where the same gate appears in a source port |
| --- | --- | --- |
| `darwin27-kernel` | which kernel image boots | the loader and `xnu.ko` |
| `golden-gate-model-gates-mbp92` | board and model checks | `IOPlatformExpert`, `libkern` model matching |
| `golden-gate-wifi-compat` | driver-to-kext version checks | `kext` load and version checks |
| `golden-gate-windowserver-filter` | which renderer starts | not kernel: userspace |
| `golden-gate-corespotlight-compat` | service compatibility | not kernel: userspace |

Use the first three as a checklist for the x86_64 patch series. Skip the last
two: they are userspace and have no kernel meaning.

## What to do on this machine, in order

Nothing here touches the running system until step 4, and step 4 is a VM.

1. **Run the two public tests.** They need only a compiler and Python; no root.
   ```sh
   git clone https://github.com/mikorist/xnulinux-x86_64.git
   cd xnulinux-x86_64
   CC=gcc sh tests/hosted/monterey/mach-header-validator/run.sh
   cd tests/hosted/monterey/replay-verifier && python3 -B -m unittest -v test_replay_verify.py
   ```
   These check evidence handling, not a kernel. A pass here means the source
   tree is sound, nothing more.

2. **Match the kernel.** The module pair must match the host ABI exactly. Two
   ways: install `7.3.5-2-liquorix-amd64` and its headers, or rebase the patch
   series onto `7.3.6-arch1-1`. The second is real work: 20+ patches, and 27
   exports that `MODPOST` refuses.

3. **Fix `MODPOST` first.** A module that fails `MODPOST` cannot be inserted, so
   every later step is blocked until those 27 exports are either used through
   an approved interface or dropped.

4. **Test in a VM.** QEMU with KVM, the matching kernel, and a macOS disk the
   user made. The project's own rule applies: no unqualified module on a machine
   you rely on. An i3-4005U with 2 cores is also below the project's own
   comfortable numbers (4 CPUs, 8 GiB for XNU).

5. **The display path is separate.** Even a booting kernel gives no picture.
   The candidates are `metal2vulkan` plus `lavapipe` on the CPU, or Venus over
   the host Vulkan driver. On this laptop's Intel graphics the CPU path is the
   likely one, and it is slow by design.

## What this means for PeachyEmu

Nothing in the app depends on any of this. PeachyEmu plays Switch games on iOS.
`hackos/` is a separate research area, and its value to this project is the
design of a kernel host interface, not code to link. The one part worth reading
again later is `xnulinux/kexts/` and `xnulinux-x86_64/research/`: a working
XNU-to-host bridge is the same shape as a console-to-host bridge.

## Sources

- `hackos/xnulinux/README.md`: the arm64 design, status and GPU bridge.
- `hackos/xnulinux-x86_64/README.md`, `docs/getting-started.md`,
  `docs/architecture.md`: the x86_64 port, its status and its rules.
- `hackos/hao-patcher/patches/`: the patch recipes and their README.
- `hackos/anathema/README.md`, `hackos/Stela-backup/README.md`,
  `hackos/UniXNU/README.md`: the other three routes.
