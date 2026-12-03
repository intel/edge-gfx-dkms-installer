## SR-IOV patch series

The SR-IOV patch files are **not stored in this repository**. They are fetched
at DKMS build time from the remote quilt repository:

```
https://github.com/intel/linux-intel-quilt.git
```

The branch used matches the current installer repo branch (e.g. `6.18/linux`).
The clone is cached at `.cache/linux-intel-quilt/` (gitignored).

### Which patches are applied

`patches/series` is the authoritative list of SR-IOV patches to apply, in order.
Each entry is the filename of a patch that must exist in the quilt repo's
`patches/` directory. To disable a patch temporarily, comment out its line:

```
# 0010-drm-i915-Bypass-gem_set_tiling-and-gem_get_tiling.patch
0011-drm-i915-enable-CCS-on-DG1-and-TGL-for-testing.patch
```

To force a re-fetch of the quilt repo (e.g. after the remote branch is updated):

```bash
QUILT_FORCE_FETCH=1 kernelver=$(uname -r) bash scripts/dkms-pre-build.sh
```

### Persistent configuration

Edit `quilt.conf` at the repo root to permanently change the URL or branch:

```bash
# quilt.conf
QUILT_REPO="${QUILT_REPO:-https://github.com/intel/linux-intel-quilt.git}"
QUILT_BRANCH="${QUILT_BRANCH:-6.18/linux}"
```

Environment variables always take precedence over `quilt.conf`:

```bash
QUILT_REPO=https://github.com/intel/linux-intel-quilt.git \
QUILT_BRANCH=6.18/linux \
kernelver=$(uname -r) bash scripts/dkms-pre-build.sh
```

### Local fallback (offline development)

`apply-patches.sh` resolves every series entry quilt-first so that online
builds automatically track upstream updates:

1. `.cache/linux-intel-quilt/patches/<line>` (verbatim from upstream)
2. `patches/i915/<line>` / `patches/xe/<line>` (offline mirror, same name)
3. `patches/i915/<alt>` / `patches/xe/<alt>` with the `.drm`/`.patch`
   extension swapped (offline mirror committed under a different ext)

This allows offline builds when the local `i915/` / `xe/` directories are
present. To force every build to use the local copy (e.g. while testing a
patch tweak), delete `.cache/linux-intel-quilt/` or rename the local file so
its content differs from upstream's; quilt-first will still pick the quilt
version until you remove the cache.

### xe patch series

`patches/xe/series` is the equivalent list for the xe driver. It uses
upstream's quilt naming (`.drm`) directly, so:

- **Online**: every build pulls the current upstream copy from the quilt
  cache — patches automatically follow upstream updates.
- **Offline**: the resolver falls back to `patches/xe/<line>` (same name)
  or `patches/xe/<basename>.patch` (extension swap) so local mirrored copies
  committed as `.patch` still work without the quilt repo.

The xe series is applied after the SR-IOV series. Some xe entries also touch
i915 source paths; they apply cleanly because `kernel-src/` contains both
drivers extracted from the same tarball.

#### Local-only xe patches

A patch that is not (yet) in the quilt repo can still be shipped: commit it
to `patches/xe/` and add its file name to `patches/xe/series`. The resolver
finds no quilt copy and uses the local one. Current local-only entries:

- `0001-xe-guc-Bump-PTL-BMG-LNL-GuC-wanted-version-to-70.65.0.patch`
- `0001-move-sriov-provisioning-params-out-of-debugfs.patch` — xe SR-IOV PF
  provisioning in sysfs for Secure Boot; see
  [`docs/xe-sriov-sysfs-provisioning.md`](../docs/xe-sriov-sysfs-provisioning.md)

When such a patch lands in the quilt repo, switch the series entry to the
quilt name so it is not listed twice.

### Top-level compat patches

The `*.patch` files directly in `patches/` (not in a subdirectory) are local
compat patches applied **after** the SR-IOV series. They are picked up in
lexical order and are not sourced from the quilt repo.

Current compat patches:
- `0001-i915-6.12-build-compat-fixes.patch` — applied only when `kernelver=6.12.*`
- `0001-trace-define_trace-…patch` — applied to all builds
- `0002-i915-iov-sysfs-bin_attr-compat.patch`
- `0003-i915-sriov-export-ns-token.patch`
- `0004-i915-sriov-ns-compat-6.12-6.18.patch`

Patches are applied during DKMS build via `PRE_BUILD` in `dkms.conf`.
