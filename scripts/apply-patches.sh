#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="${1:-}"
if [[ -z "${ROOT_DIR}" ]]; then
	echo "usage: $0 /path/to/edge-gfx-dkms [kernelver] [quilt_patches_dir]" >&2
	exit 2
fi

KERNELVER="${2:-${kernelver:-${KERNELVER:-}}}"

# Directory containing the remote quilt patch files (from fetch-quilt-patches.sh).
# If empty, falls back to the local patches/i915/ directory.
QUILT_PATCHES_DIR="${3:-}"

# Real installed kernel headers dir, used to probe actual API shapes for
# patches that can't be reliably scoped by kernelrelease/flavor string alone
# (see the -intel-only gating below).
KSRC_HDR_DIR="${kernel_source_dir:-/lib/modules/${KERNELVER}/build}"

KERNEL_SRC_DIR="${ROOT_DIR}/kernel-src"
if [[ ! -d "${KERNEL_SRC_DIR}" ]]; then
	echo "kernel source dir not found: ${KERNEL_SRC_DIR}" >&2
	exit 2
fi

cd "${KERNEL_SRC_DIR}"

PATCH_DIR="${ROOT_DIR}/patches"
if [[ ! -d "${PATCH_DIR}" ]]; then
	echo "patch dir not found: ${PATCH_DIR}" >&2
	exit 2
fi

collect_patches_from_dir() {
	local dir="$1"
	if [[ ! -d "${dir}" ]]; then
		return 0
	fi

	# If a series file exists, respect it; otherwise apply *.patch in lexical order.
	if [[ -f "${dir}/series" ]]; then
		while IFS= read -r line; do
			[[ -z "${line}" ]] && continue
			[[ "${line}" =~ ^# ]] && continue
			patch_list+=("${dir}/${line}")
		done < "${dir}/series"
	else
		while IFS= read -r -d '' p; do
			patch_list+=("${p}")
		done < <(find "${dir}" -maxdepth 1 -type f -name '*.patch' -print0 | sort -z)
	fi
}

# Resolve a single series entry. Order:
#   1. Quilt cache, name verbatim                 (online: always-current upstream)
#   2. Local fallback dir, name verbatim          (offline: same name as series)
#   3. Local fallback dir, extension swapped      (offline: .drm -> .patch or vice versa)
# This lets series files use the upstream quilt naming (typically `.drm`) so
# every build pulls the latest upstream content when online, while still
# allowing local mirror copies under a different extension (e.g. `.patch`)
# for offline development.
resolve_series_entry() {
	local line="$1"
	local quilt_dir="$2"
	local local_dir="$3"

	# 1. Quilt cache, verbatim.
	if [[ -n "${quilt_dir}" && -f "${quilt_dir}/${line}" ]]; then
		echo "${quilt_dir}/${line}"
		return
	fi

	# 2. Local dir, verbatim.
	if [[ -f "${local_dir}/${line}" ]]; then
		echo "${local_dir}/${line}"
		return
	fi

	# 3. Local dir with extension swap (offline mirror under a different ext).
	local alt=""
	case "${line}" in
		*.drm)   alt="${line%.drm}.patch" ;;
		*.patch) alt="${line%.patch}.drm" ;;
	esac
	if [[ -n "${alt}" && -f "${local_dir}/${alt}" ]]; then
		echo "${local_dir}/${alt}"
		return
	fi

	# Not found anywhere — let the later existence check surface a clear error.
	echo "${local_dir}/${line}"
}

# Collect patches listed in a series file, resolving each entry first against
# the quilt patches directory (if provided) and falling back to a local
# directory. Used for both the SR-IOV/i915 series and the xe series so they
# share the same resolution semantics.
collect_patches_from_series() {
	local series_file="$1"
	local quilt_dir="${2:-}"
	local local_dir="${3:-${PATCH_DIR}/i915}"

	if [[ ! -f "${series_file}" ]]; then
		echo "series file not found: ${series_file}" >&2
		exit 2
	fi

	while IFS= read -r line; do
		[[ -z "${line}" ]] && continue
		[[ "${line}" =~ ^# ]] && continue
		patch_list+=("$(resolve_series_entry "${line}" "${quilt_dir}" "${local_dir}")")
	done < "${series_file}"
}

patch_list=()

# SR-IOV series: driven by patches/series, patch files fetched from quilt repo
# with local patches/i915/ as offline fallback.
collect_patches_from_series "${PATCH_DIR}/series" "${QUILT_PATCHES_DIR}" "${PATCH_DIR}/i915"

# xe series: driven by patches/xe/series, patch files resolved from the quilt
# repo first (so upstream `.drm` names work directly) with local patches/xe/
# as offline fallback. Missing series file means no xe patches yet.
if [[ -f "${PATCH_DIR}/xe/series" ]]; then
	collect_patches_from_series "${PATCH_DIR}/xe/series" "${QUILT_PATCHES_DIR}" "${PATCH_DIR}/xe"
fi

# Top-level compat patches (local, lexical order; patches/series is not used here).
while IFS= read -r -d '' p; do
	patch_list+=("${p}")
done < <(find "${PATCH_DIR}" -maxdepth 1 -type f -name '*.patch' -print0 | sort -z)

# Apply series-specific compat patches only to their intended target kernels.
# Convention: if a patch filename mentions exactly one of {6.12, 6.18}, it is
# treated as series-scoped. (Patches that mention both apply to both.)
if [[ -n "${KERNELVER}" ]]; then
	filtered=()
	for p in "${patch_list[@]}"; do
		base="$(basename "${p}")"
		wants_612=0
		wants_618=0
		if [[ "${base}" =~ (^|[^0-9])6\.12([^0-9]|$) ]]; then
			wants_612=1
		fi
		if [[ "${base}" =~ (^|[^0-9])6\.18([^0-9]|$) ]]; then
			wants_618=1
		fi

		if [[ ${wants_612} -eq 1 && ${wants_618} -eq 0 && ! "${KERNELVER}" =~ ^6\.12 ]]; then
			continue
		fi
		if [[ ${wants_618} -eq 1 && ${wants_612} -eq 0 && ! "${KERNELVER}" =~ ^6\.18 ]]; then
			continue
		fi

		# Kernel-flavor scoping: patches named "*-intel-only.patch" adapt the
		# vendored source to API changes seen in some "-intel" vendor kernel
		# builds. Two builds can share the exact same kernelrelease/flavor
		# string (e.g. "6.18-intel") while differing in which changes they
		# actually carry, so these are gated on a direct probe of the real
		# installed kernel headers for the specific API the patch targets,
		# rather than on the flavor string alone.
		if [[ "${base}" == 0008-xe-intel-vsec-device-api-compat-intel-only.* ]]; then
			intel_vsec_hdr="${KSRC_HDR_DIR}/include/linux/intel_vsec.h"
			# Skip if we can't check, or if the header still uses the old
			# pci_dev-based signature the vendored source already matches.
			if [[ ! -f "${intel_vsec_hdr}" ]] || \
			   grep -Eq 'read_telem\)\(struct pci_dev \*' "${intel_vsec_hdr}"; then
				continue
			fi
		elif [[ "${base}" == *-intel-only.* && "${KERNELVER}" != *-intel* ]]; then
			continue
		fi
		filtered+=("${p}")
	done
	patch_list=("${filtered[@]}")
fi

if (( ${#patch_list[@]} == 0 )); then
	echo "No patches to apply (patches/*.patch or patches/series)."
	exit 0
fi

# Avoid re-applying on repeated DKMS invocations.
state_file="${KERNEL_SRC_DIR}/.dkms-patches.state"
new_state=""
for p in "${patch_list[@]}"; do
	if [[ ! -f "${p}" ]]; then
		echo "missing patch: ${p}" >&2
		exit 2
	fi
	# Include path in state to avoid collisions (same filename in different dirs).
	rel="${p#"${ROOT_DIR}"/}"
	new_state+="$(sha256sum "${p}" | awk '{print $1}')  ${rel}"$'\n'
done

if [[ -f "${state_file}" ]] && cmp -s <(printf "%s" "${new_state}") "${state_file}"; then
	echo "Patches already applied (state matches)."
	exit 0
fi

for p in "${patch_list[@]}"; do
	echo "Applying $(basename "${p}")"
	# Clean up any stale rejects so we can detect a new failure.
	find "${KERNEL_SRC_DIR}" -maxdepth 20 -name '*.rej' -delete >/dev/null 2>&1 || true

	# Apply forward. For large compat patches it's common that some hunks are
	# already present (patch exits 1) but the overall result is still correct.
	set +e
	patch -p1 --batch --no-backup-if-mismatch --forward < "${p}"
	patch_rc=$?
	set -e

	if [[ ${patch_rc} -eq 0 ]]; then
		continue
	fi

	# rc=2 typically means malformed patch or fatal patching error.
	if [[ ${patch_rc} -ge 2 ]]; then
		echo "Failed to apply: $(basename "${p}")" >&2
		exit 1
	fi

	# rc=1: check whether we produced rejects (real failure) or just skipped hunks.
	# If the patch is already applied, avoid failing the build.
	#
	# Note: GNU patch may still drop a *.rej when it detects a reversed patch
	# in batch mode. Treat that case as success and remove any rejects.
	if patch -p1 --batch --dry-run --reverse --silent < "${p}" >/dev/null 2>&1; then
		find "${KERNEL_SRC_DIR}" -maxdepth 20 -name '*.rej' -delete >/dev/null 2>&1 || true
		echo "Already applied: $(basename "${p}")"
		continue
	fi

	if find "${ROOT_DIR}" -maxdepth 20 -name '*.rej' | grep -q .; then
		echo "Failed to apply (rejects produced): $(basename "${p}")" >&2
		exit 1
	fi

	# Otherwise accept (some hunks may have been skipped).
	echo "Applied with skipped hunks: $(basename "${p}")"
done

printf "%s" "${new_state}" > "${state_file}"
