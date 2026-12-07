# xe SR-IOV provisioning through sysfs (Secure Boot support)

This guide covers the local xe patch
`patches/xe/0001-move-sriov-provisioning-params-out-of-debugfs.patch`:
what it does, how it is wired into the DKMS build, how to apply it to a
checkout, and how to verify and use it on a target.

---

## Table of Contents

1. [Why this patch is needed](#1-why-this-patch-is-needed)
2. [What the patch adds](#2-what-the-patch-adds)
3. [How the patch is built into the DKMS package](#3-how-the-patch-is-built-into-the-dkms-package)
4. [Apply the patch to a checkout](#4-apply-the-patch-to-a-checkout)
5. [Build and install with DKMS](#5-build-and-install-with-dkms)
6. [Verify on the target](#6-verify-on-the-target)
7. [Provision VFs through sysfs](#7-provision-vfs-through-sysfs)
8. [Deliver as a .deb](#8-deliver-as-a-deb)
9. [When the patch lands in linux-intel-quilt](#9-when-the-patch-lands-in-linux-intel-quilt)
10. [Troubleshooting](#10-troubleshooting)
11. [Test results and known issues](#11-test-results-and-known-issues)

---

## 1. Why this patch is needed

The xe driver exposes the SR-IOV PF provisioning parameters (GGTT, LMEM,
doorbells, contexts, execution quantum, preemption timeout, scheduling
priority) only as writable debugfs files:

```
/sys/kernel/debug/dri/<minor>/gt<N>/pf/...
/sys/kernel/debug/dri/<minor>/gt<N>/vf<M>/...
```

When Secure Boot is enabled, distribution kernels such as Ubuntu turn on
kernel lockdown (`/sys/kernel/security/lockdown` shows `[integrity]`). In
lockdown, writable debugfs files are blocked, so VF provisioning through
debugfs is no longer possible.

The patch adds the same parameters under the PCI device in sysfs, which is
not affected by lockdown. The debugfs files are not removed.

| Item | Value |
|------|-------|
| Patch file | `patches/xe/0001-move-sriov-provisioning-params-out-of-debugfs.patch` |
| Upstream commit id in the patch header | `3a5ddf0d86fbe3ebbcc8b568664dea5bd2730162` |
| Driver | `xe` (PF only; no effect on VFs or on `i915`) |
| Source status | Local to this repo; not yet in `linux-intel-quilt` |
| SHA-256 | `0d910b157aca8befd8d19be59b91e2781c4cc8d04c4eebd0801138287e55e7bb` |

---

## 2. What the patch adds

Files changed in the xe source:

| File | Change |
|------|--------|
| `drivers/gpu/drm/xe/xe_sriov_pf_sysfs.c` | New: creates the sysfs tree and the show/store handlers |
| `drivers/gpu/drm/xe/xe_sriov_pf.h` | Declares `xe_sriov_pf_sysfs_init()` (stub when `CONFIG_PCI_IOV=n`) |
| `drivers/gpu/drm/xe/xe_sriov.c` | Calls `xe_sriov_pf_sysfs_init()` from `xe_sriov_init_late()` on a PF |
| `drivers/gpu/drm/xe/Makefile` | Builds `xe_sriov_pf_sysfs.o` when `CONFIG_PCI_IOV` is set |

sysfs layout (one `vf<M>` directory for each VF up to `sriov_totalvfs`,
created when the PF probes, before any VF is enabled):

```
/sys/bus/pci/devices/<BDF>/iov/
├── pf/
│   └── gt<N>/
│       ├── ggtt_spare
│       ├── lmem_spare
│       ├── doorbells_spare
│       ├── contexts_spare
│       ├── exec_quantum_ms
│       ├── preempt_timeout_us
│       └── sched_priority
└── vf<M>/
    └── gt<N>/
        ├── ggtt_quota
        ├── lmem_quota
        ├── doorbells_quota
        ├── contexts_quota
        ├── exec_quantum_ms
        ├── preempt_timeout_us
        └── sched_priority
```

Mapping to the debugfs files it replaces (same setter, same units):

| sysfs (`iov/...`) | debugfs (`dri/<minor>/...`) |
|-------------------|------------------------------|
| `pf/gt<N>/ggtt_spare` | `gt<N>/pf/ggtt_spare` |
| `pf/gt<N>/lmem_spare` | `gt<N>/pf/lmem_spare` |
| `pf/gt<N>/doorbells_spare` | `gt<N>/pf/doorbells_spare` |
| `pf/gt<N>/contexts_spare` | `gt<N>/pf/contexts_spare` |
| `vf<M>/gt<N>/ggtt_quota` | `gt<N>/vf<M>/ggtt_quota` |
| `vf<M>/gt<N>/lmem_quota` | `gt<N>/vf<M>/lmem_quota` |
| `vf<M>/gt<N>/doorbells_quota` | `gt<N>/vf<M>/doorbells_quota` |
| `vf<M>/gt<N>/contexts_quota` | `gt<N>/vf<M>/contexts_quota` |
| `{pf,vf<M>}/gt<N>/exec_quantum_ms` | `gt<N>/{pf,vf<M>}/exec_quantum_ms` |
| `{pf,vf<M>}/gt<N>/preempt_timeout_us` | `gt<N>/{pf,vf<M>}/preempt_timeout_us` |
| `{pf,vf<M>}/gt<N>/sched_priority` | `gt<N>/{pf,vf<M>}/sched_priority` |

Attribute rules:

- All files are `0644`: anyone can read, only root can write.
- `ggtt_*` is shown only on the primary GT (not on the media GT).
- `lmem_*` is shown only on the primary GT of a device with local memory
  (discrete GPUs). Integrated GPUs such as Panther Lake do not show it.
- Values are parsed with `kstrtou64(..., 0)`, so decimal and `0x` hex both
  work. Values larger than the field type return `-EOVERFLOW`.
- A write takes a runtime-PM reference and waits until the PF is ready, then
  calls the same `xe_gt_sriov_pf_config_set_*()` function as debugfs.
- `ggtt_*` and `lmem_*` are in bytes. `sched_priority` uses the GuC values
  `GUC_SCHED_PRIORITY_*` from `abi/guc_klvs_abi.h`: `0` = low, `1` = normal,
  `2` = high.

---

## 3. How the patch is built into the DKMS package

The SR-IOV patches normally come from
[`linux-intel-quilt`](https://github.com/intel/linux-intel-quilt). This patch
is not in that repo yet, so it is committed here and listed in
`patches/xe/series`. No script changes are needed.

`scripts/apply-patches.sh` resolves every `patches/xe/series` entry in this
order:

1. `.cache/linux-intel-quilt/patches/<line>` (quilt repo)
2. `patches/xe/<line>` (this repo)
3. `patches/xe/<line>` with `.drm` and `.patch` swapped (this repo)

The quilt repo has no file with this name, so step 2 picks the local copy.
The resulting order during the DKMS `PRE_BUILD` hook is:

```
patches/series            -> 62 i915 SR-IOV patches from linux-intel-quilt
patches/xe/series         -> xe patches (quilt first, then local), ending with
                             0001-move-sriov-provisioning-params-out-of-debugfs.patch
patches/*.patch           -> top-level compat patches
```

In other words, the build uses the **quilt OOT patches plus this local
patch**. Nothing about the quilt fetch changes.

---

## 4. Apply the patch to a checkout

### Option A: the branch already has it

Update the checkout and confirm both pieces are present:

```bash
git pull
ls patches/xe/0001-move-sriov-provisioning-params-out-of-debugfs.patch
grep -n 'move-sriov-provisioning-params' patches/xe/series
```

### Option B: add it by hand to another branch or checkout

Use this to add the patch to a branch that does not have it yet, for example
a release branch.

```bash
cd <edge-gfx-dkms-installer checkout>

# 1. Copy the patch into the local xe patch directory (do not edit it; the
#    file must keep its LF line endings and tabs).
cp /path/to/0001-move-sriov-provisioning-params-out-of-debugfs.patch patches/xe/
sha256sum patches/xe/0001-move-sriov-provisioning-params-out-of-debugfs.patch
# Expected: 0d910b157aca8befd8d19be59b91e2781c4cc8d04c4eebd0801138287e55e7bb

# 2. Add it as the last entry of the xe series.
echo '0001-move-sriov-provisioning-params-out-of-debugfs.patch' >> patches/xe/series
tail -3 patches/xe/series

# 3. Commit. Then build (section 5) and verify (section 6).
git add patches/xe/0001-move-sriov-provisioning-params-out-of-debugfs.patch patches/xe/series
git commit -s -m "xe: add local patch to expose SR-IOV PF provisioning in sysfs"
```

On Windows, copy the file with Git or a tool that keeps the bytes unchanged.
Opening and saving it in an editor that converts line endings to CRLF breaks
the patch.

---

## 5. Build and install with DKMS

DKMS copies the source tree to `/usr/src/<pkg>-<ver>/` at `dkms add` time.
If the same package version is already registered, remove it first, or DKMS
keeps building the old copy without the new patch.

`scripts/dkms-pre-build.sh` refuses to run unless the tree under
`/usr/src/<pkg>-<ver>/` is owned by root (tamper check). `dkms add .` from a
clone in your home directory copies it with your user as owner, and it
copies on top of an existing `/usr/src/<pkg>-<ver>/` instead of replacing
it. Install a clean, root-owned copy instead:

```bash
cd <edge-gfx-dkms-installer checkout>
PKG=$(sed -n 's/^PACKAGE_NAME="\(.*\)"/\1/p' dkms.conf)
VER=$(sed -n 's/^PACKAGE_VERSION="\(.*\)"/\1/p' dkms.conf)
SRC=/usr/src/$PKG-$VER

# Remove an older registration of the same version (if any).
sudo dkms remove -m "$PKG" -v "$VER" --all 2>/dev/null || true

# Move an old source copy out of the way (keep it until the test passes).
[ -e "$SRC" ] && sudo mv "$SRC" "$SRC.bak-$(date +%Y%m%d)"

sudo cp -r . "$SRC"
sudo rm -rf "$SRC/.git"
sudo chown -R root:root "$SRC"

sudo dkms add -m "$PKG" -v "$VER"
sudo dkms build   -m "$PKG" -v "$VER" -k "$(uname -r)"
sudo dkms install -m "$PKG" -v "$VER" -k "$(uname -r)"
```

The `.deb` from section 8 installs a root-owned tree, so it does not need
these steps.

The kernel release decides which kernel.org source DKMS builds i915 and xe
from. A release with an X.Y.Z base version, for example
`6.18.15+deb13-amd64`, uses that version (6.18.15). A release without one,
for example `6.18-intel`, uses `UPSTREAM_VERSION` (6.18.60). The compat
layer lets the 6.18.60 source build against older 6.18.y headers, see
section 11, known issue 2.

Behind a proxy, add `env https_proxy=... http_proxy=...` as shown in
[`build-install-guide.md`](build-install-guide.md#using-a-proxy-optional).

With Secure Boot enabled, `scripts/dkms-post-install.sh` signs the installed
modules with the DKMS MOK key. Enroll that key once (`mokutil --import`,
then confirm in the MOK manager at the next boot), or the signed modules will
not load.

Reboot (or unload and reload `xe`) so the new module is used.

---

## 6. Verify on the target

```bash
PKG=$(sed -n 's/^PACKAGE_NAME="\(.*\)"/\1/p' dkms.conf)
VER=$(sed -n 's/^PACKAGE_VERSION="\(.*\)"/\1/p' dkms.conf)
KVER=$(uname -r)

# 1. The patch was applied during PRE_BUILD.
sudo grep -n 'Applying 0001-move-sriov-provisioning-params' \
    /var/lib/dkms/$PKG/$VER/$KVER/$(uname -m)/log/make.log

# 2. The DKMS xe module is installed and is the one running.
modinfo -F filename xe            # expect .../updates/dkms/xe.ko*
[ "$(cat /sys/module/xe/srcversion)" = "$(modinfo -F srcversion xe)" ] && echo "running DKMS xe"

# 3. The running driver created the sysfs tree (PF with SR-IOV enabled).
BDF=0000:00:02.0                  # adjust for your GPU
ls /sys/bus/pci/devices/$BDF/iov/
ls /sys/bus/pci/devices/$BDF/iov/pf/gt0/

# 4. Secure Boot and lockdown state.
mokutil --sb-state
cat /sys/kernel/security/lockdown
```

The `iov/` directory is created only when `xe` runs as an SR-IOV PF: the
platform must support SR-IOV, and the BIOS and `xe.max_vfs` must allow VFs.

---

## 7. Provision VFs through sysfs

Example for the integrated GPU at `0000:00:02.0` with two VFs. Set the VF
quotas before enabling the VFs. If a GT has no VF quotas set when
`sriov_numvfs` is written, xe provisions the VFs itself with a fair share
(`xe_gt_sriov_pf_config_set_fair()` in `xe_pci_sriov.c`).

```bash
BDF=0000:00:02.0
IOV=/sys/bus/pci/devices/$BDF/iov

cat /sys/bus/pci/devices/$BDF/sriov_totalvfs

# Per-VF settings on GT0.
for vf in 1 2; do
    echo 0x40000000 | sudo tee $IOV/vf$vf/gt0/ggtt_quota        # bytes
    echo 1024       | sudo tee $IOV/vf$vf/gt0/contexts_quota
    echo 32         | sudo tee $IOV/vf$vf/gt0/doorbells_quota
    echo 20         | sudo tee $IOV/vf$vf/gt0/exec_quantum_ms
    echo 40000      | sudo tee $IOV/vf$vf/gt0/preempt_timeout_us
done

# Read back.
grep . $IOV/vf1/gt0/*

# Enable the VFs.
echo 2 | sudo tee /sys/bus/pci/devices/$BDF/sriov_numvfs
```

The numbers above are examples only. Use the values from your platform's
provisioning plan.

---

## 8. Deliver as a .deb

To give a ready-to-install package to another team (for example before the
patch is in `linux-intel-quilt`), build a `.deb` from a checkout that
contains the patch:

```bash
sudo https_proxy=<proxy> http_proxy=<proxy> ./scripts/build-deb.sh --no-install
# Output: ../<PACKAGE_NAME>_<PACKAGE_VERSION>-1_all.deb
```

The `.deb` carries `patches/xe/` and `patches/xe/series`, so the target
machine applies the patch when DKMS builds the modules there. See
[`build-install-guide.md`](build-install-guide.md) section 8.

On a Debian 13 backports 6.18 kernel, for example `6.18.15+deb13-amd64`,
`dkms-pre-build.sh` uses the matching kernel.org source (6.18.15)
automatically. On a kernel without an X.Y.Z base version, for example
`6.18-intel`, it uses `UPSTREAM_VERSION` (section 5).

---

## 9. When the patch lands in linux-intel-quilt

Once the patch is merged into `linux-intel-quilt` on the matching branch:

1. Change the entry in `patches/xe/series` to the quilt file name (usually
   with the `.drm` extension).
2. Either delete the local file, or rename it to the same base name with
   `.patch` so it stays as the offline fallback.
3. Rebuild and check that the patch is applied only once.

Do not list both the local name and the quilt name in the series.
`apply-patches.sh` would detect the second one as already applied and skip
it, but the build log becomes misleading.

---

## 10. Troubleshooting

| Symptom | Cause and fix |
|---------|---------------|
| `missing patch: .../patches/xe/0001-move-sriov-...patch` | The series entry exists but the file was not copied. Copy it into `patches/xe/`. |
| `Failed to apply (rejects produced): 0001-move-sriov-...patch` | The xe source changed (new `UPSTREAM_VERSION` or an earlier xe patch touched the same lines). Rebase the patch on the new tree, see [`build-failures.md`](build-failures.md). |
| Build log has no `Applying 0001-move-sriov-...patch` | DKMS is building an old copy in `/usr/src/`. Run `dkms remove ... --all`, then `dkms add .` again (section 5). |
| `iov/` directory missing | `xe` is not the DKMS build (`modinfo -F filename xe`), or the device is not running as an SR-IOV PF. |
| `lmem_quota` missing | Expected on integrated GPUs (no local memory). |
| `ggtt_quota` missing under `gt1` | Expected: GGTT is provisioned on the primary GT only. |
| Write returns `Permission denied` | Use `sudo tee`; the files are root-writable only. |
| Write returns `Numerical result out of range` | The value does not fit the field (`u32` for counts and times). |
| `sched_priority` write returns `Required key not available` (`ENOKEY`) | The GuC firmware rejects the scheduling priority KLV (`0x8a0c`). The debugfs file fails the same way (`I/O error`). dmesg shows `Failed to push VF<N> ... config KLV (-ENOKEY)`. Seen with GuC 70.72.1 on Panther Lake. Not caused by this patch. |
| `ERROR: '.../build/scripts' is owned by 'user', expected 'root'` | The `/usr/src/<pkg>-<ver>/` tree is not root-owned. Use the steps in section 5. |
| Module does not load with Secure Boot on | The DKMS MOK key is not enrolled. See section 5. |
| Kernel oops in `do_register_framebuffer` during `xe` probe on a `6.18-intel` kernel; `iov/` missing | xe source older than the kernel. See section 11, known issue 1. |
| `fatal error: linux/designware_i2c.h: No such file or directory` | The tree does not have the 6.18.60 compat fix. See section 11, known issue 2. |
| `too few arguments to function 'drm_client_dev_suspend'; expected 2, have 1` (also `drm_client_dev_resume`) | The tree does not have the 6.18.60 compat fix. See section 11, known issue 2. |
| `static declaration of 'drm_fb_helper_alloc_info' follows non-static declaration` on Debian 13 | The tree does not have the split-header compat fix. See section 11, known issue 3. |

### Test the patch stack without DKMS or root

`scripts/helpers/build-against-kernel-org.sh` runs the same patch flow without
the root-ownership check used by DKMS. See
[`documentation.md`](documentation.md#9-building-without-dkms-manual--ci).

---

## 11. Test results and known issues

Tested on 2026-12-07 on a Panther Lake board (`8086:b08f`) with Ubuntu
26.04.1 userspace, `xe.max_vfs=7`, GuC 70.72.1 and `linux-intel-quilt`
branch `6.18/linux`. This tree (`UPSTREAM_VERSION` 6.18.60) was installed
with DKMS and booted on two kernels:

| Kernel | xe/i915 source version | Result |
|--------|------------------------|--------|
| Debian 13 backports `6.18.15+deb13-amd64` (`6.18.15-1~bpo13+1`) | 6.18.15 (picked automatically from the kernel release) | Builds, installs, boots with no oops; display works; all checks below pass |
| Intel kernel `6.18-intel` (6.18.50 based) | 6.18.60 (`UPSTREAM_VERSION`) | Builds, installs, boots with no oops on two boots; display works; all checks below pass |

`6.18-intel` with `UPSTREAM_VERSION` set to 6.18.50 also builds.

On Debian 13 the kernel logs `firmware: failed to load
i915/xe3lpd_dmc.bin (-2)` and the same for `xe/ptl_huc.bin`. These lines
are harmless: Debian logs each failed name it tries, and the next lines show
the compressed files loading (DMC v2.36, HuC 10.3.3).

| Check | Result |
|-------|--------|
| Patch stack applies (73 patches, no fuzz or rejects for this patch) | Pass |
| `i915`, `xe` build with DKMS, no new warnings | Pass |
| `iov/pf`, `iov/vf1`..`vf7`, `gt0` and `gt1` directories created | Pass |
| `ggtt_*` only on `gt0`, no `lmem_*` (integrated GPU) | Pass |
| sysfs values equal debugfs values; sysfs write visible in debugfs | Pass |
| Hex input, non-root write (`EACCES`), u32 overflow (`EOVERFLOW`), bad input (`EINVAL`) | Pass |
| Provision 2 VFs only through sysfs, enable with `sriov_numvfs`, VFs appear | Pass |
| With `lockdown=integrity`: debugfs blocked (`Operation not permitted`), sysfs write works | Pass |
| Suspend/resume of all devices (`pm_test=devices`, s2idle; three cycles on `6.18-intel`, one on Debian 13), sysfs works after resume | Pass |
| `sched_priority` write | Rejected by GuC (`ENOKEY`) through sysfs and debugfs alike |

### Known issue 1: display oops when the xe source is older than the kernel

On 2026-12-03, with xe built from 6.18.19 on the 6.18.50-based `6.18-intel`
kernel, the first boot hit `BUG: kernel NULL pointer dereference` in
`do_register_framebuffer()`, called from `intel_fbdev_setup()` →
`xe_display_register()`. The board panicked a few minutes later and
rebooted. With xe built from 6.18.50 or 6.18.60 on the same kernel the
display came up with no oops. `xe_display_register()` runs before
`xe_sriov_init_late()`, the only caller of the code this patch adds, so the
crash is not caused by this patch. Do not set `UPSTREAM_VERSION` below the
kernel's base version.

To test only the SR-IOV part on such a build, skip xe display probing:

```bash
echo "options xe probe_display=0" | sudo tee /etc/modprobe.d/zz-xe-sysfs-test.conf
sudo reboot
# Remove the file after the test to get the display back.
```

### Known issue 2: 6.18.60 source on older 6.18.y kernel headers (fixed)

A kernel release without an X.Y.Z base version, such as `6.18-intel`, makes
`dkms-pre-build.sh` use `UPSTREAM_VERSION` (6.18.60). Without the compat
fix, the 6.18.60 source does not build against the 6.18.50-based
`6.18-intel` headers:

```
drivers/gpu/drm/xe/xe_i2c.c:28:10: fatal error: linux/designware_i2c.h: No such file or directory
drivers/gpu/drm/i915/i915_driver.c:1049:9: error: too few arguments to function 'drm_client_dev_suspend'; expected 2, have 1
```

The compat fix handles both:

- `drm_client_dev_suspend()` and `drm_client_dev_resume()` lost their
  `holds_console_lock` argument between 6.18.50 and 6.18.60.
  `dkms-pre-build.sh` checks the kernel's `drm/drm_client_event.h`, and on a
  kernel that still takes the argument `config.h` accepts both call forms.
  A one-argument call passes `false`, which is what every i915/xe caller
  passed before the argument was dropped.
- `include/linux/designware_i2c.h` holds only DesignWare I2C register
  definitions. It is extracted from the same kernel.org tarball as the
  vendored source.

If a future baseline needs another API the kernel does not have, set
`UPSTREAM_VERSION` to the kernel's base version as a workaround:

```bash
grep -E '^(VERSION|PATCHLEVEL|SUBLEVEL) =' /lib/modules/$(uname -r)/build/Makefile
# VERSION = 6, PATCHLEVEL = 18, SUBLEVEL = 50  ->  6.18.50
echo 6.18.50 > UPSTREAM_VERSION    # in the checkout, before dkms add
```

### Known issue 3: Debian 13 split kernel headers (fixed)

Debian ships the kernel headers in two directories:
`linux-headers-<ver>-amd64` and `linux-headers-<ver>-common`. Older trees
looked for the probed header only in the `-amd64` directory, did not find
it, and set `COMPAT_HAVE_DRM_FB_HELPER_ALLOC_INFO` to 0. The compat shim in
`kernel-src/include/config.h` then clashed with the real function:

```
include/config.h:576:31: error: static declaration of 'drm_fb_helper_alloc_info' follows non-static declaration
```

`dkms-pre-build.sh` now also searches the `source/` link and the `-common`
directory, and stops with `ERROR: include/drm/drm_fb_helper.h not found
under: ...` if the header is missing instead of guessing.