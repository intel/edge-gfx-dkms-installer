# Changelog

All notable changes to this repository will be documented in this file.

This project follows a lightweight changelog format inspired by *Keep a Changelog*.

## Unreleased

### Added

- Local xe patch `patches/xe/0001-move-sriov-provisioning-params-out-of-debugfs.patch` (not yet in `linux-intel-quilt`): exposes the xe SR-IOV PF provisioning parameters under `/sys/bus/pci/devices/<BDF>/iov/` so VFs can be provisioned when Secure Boot lockdown blocks writable debugfs. Listed at the end of `patches/xe/series`; see `docs/xe-sriov-sysfs-provisioning.md`.

### Changed

- `UPSTREAM_VERSION` bumped from 6.18.19 to 6.18.60. Kernels whose release string has an X.Y.Z base version (for example `6.18.15+deb13-amd64`) still build i915/xe from that version; kernels without one (for example `6.18-intel`) build from `UPSTREAM_VERSION`.
- Removed the `pci_resize_resource()` and `drm_exec_for_each_locked_object()` compat facades and their kernel header probes; the vendored source and the supported kernels use the native forms.
- Removed the obsolete `patches/0008-xe-intel-vsec-device-api-compat-intel-only.patch` and its gating code in `scripts/apply-patches.sh`.
- `debian/control`: accept `dkms (<< 3.0.3-4~)` as the provider of `dh_dkms`, so `dpkg-checkbuilddeps` passes with the older dkms that ships `dh_dkms` itself.
- `scripts/helpers/update-from-kernel-org-lts.sh` now vendors xe alongside i915, and `scripts/helpers/build-against-kernel-org.sh` force-enables `CONFIG_DRM_I915` and `CONFIG_DRM_XE` before `modules_prepare`.

### Fixed

- Debian 13 backports 6.18 (`linux-headers-6.18.15+deb13-amd64`) DKMS build failure `static declaration of 'drm_fb_helper_alloc_info' follows non-static declaration`. `dkms-pre-build.sh` now also searches the `source/` link and the `-common` tree that Debian's arch header Makefile includes when it probes kernel headers, and fails if the header is missing instead of silently enabling a compat shim. The `drm_client_event.h` shim now uses the kernel's own header when it exists.
- The 6.18.60 baseline now builds and runs on kernels whose headers are an older 6.18.y, for example the 6.18.50-based `6.18-intel`. On kernels whose `drm_client_dev_suspend()`/`drm_client_dev_resume()` still take `holds_console_lock`, both the one- and two-argument call forms are accepted (a one-argument call passes `false`), and `include/linux/designware_i2c.h` is extracted from the kernel.org tarball together with the vendored source.
## 1.1 - 2026-09-28

### Added

- `xe` DRM driver built and installed alongside `i915` as a third DKMS module, sharing the same kernel.org tarball pipeline (`07d7350`).
- Dedicated `patches/xe/series` patch series with a quilt-first resolver (quilt cache -> local verbatim -> local `.drm`/`.patch` extension swap), shared with the existing SR-IOV series (`e87166e`).
- Developer helper script for building the module directly against a kernel.org checkout without DKMS's root-ownership tamper check (`92ca81f`).
- Documentation covering the new `xe` build target and quilt-first resolver (`b207714`).

### Changed

- `patches/sriov-6_18/` renamed to `patches/i915/` to sit alongside `patches/xe/` (`5456db5`); `doc/` renamed to `docs/` (`f94632f`).
- Compat-shim gating for forward-ported kernel APIs (renamed `drm_buddy`, `pci_resize_resource()`, `drm_exec_for_each_locked_object()`, `intel_vsec` signatures) switched from matching `LINUX_VERSION_CODE`/the `-intel` kernelrelease suffix to probing the real installed kernel headers directly (`53d1f3f`, `f32e6b6`).
- `kvmgt` module support removed as unnecessary for ARL SR-IOV, briefly restored as a GVT-disabled compatibility stub, then removed again once `xe` support landed; added `-Wno-error` build fixes for emt26 kernels along the way (`da85c1e`, `baf939c`, `d68ddc5`, `72663b6`, `dbf82e6`, `a082ed4`).
- Installed modules are now synced back to the DKMS build tree after install (`0042e98`).
- GuC firmware "wanted" version bumped from 70.58.0 to 70.65.0 for PANTHERLAKE, BATTLEMAGE and LUNARLAKE to match the shipped firmware (`a81861c`).

## 1.0 - 2026-04-24

### Added

- DKMS source tree that builds and installs the `i915` and `kvmgt` kernel modules with SR-IOV support.
- Pre-build workflow that vendors an upstream kernel.org i915 snapshot and applies the SR-IOV patch stack.
- Documentation set:
  - Build/install/verify/uninstall/rebuild after kernel update: `docs/build-install-guide.md`
  - SR-IOV boot parameters and VF creation: `docs/sriov-guide.md`
  - Build failures quick reference: `docs/build-failures.md`
- Debian packaging scaffold (`dh-dkms`) for producing a distributable `.deb`.

### Notes

- DKMS module name: `edge-gfx-dkms` (see `dkms.conf`).
- Supported kernel series: `6.18.x`.
- Modules install under `/lib/modules/<kver>/updates/dkms/`.
- First build may require network access (kernel.org tarball + quilt patch repo); subsequent builds use the local cache.
