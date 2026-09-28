#!/usr/bin/env bash
set -euo pipefail

# Shared helpers for vendoring i915 from an upstream kernel.org tarball.
# Intended to be sourced by other scripts in this repo.

# Ensure an external-module obj-m entry exists at the top of a driver Makefile.
# The kernel's in-tree Makefiles use `obj-$(CONFIG_DRM_<NAME>) += <name>.o`, which
# is only honoured when building in-tree. For external builds via DKMS we inject
# a plain `obj-m += <name>.o` line near the top so kbuild always picks it up.
_drm_patch_makefile_objm() {
	local makefile="$1"
	local obj_name="$2"
	local verbose="${3:-0}"

	[[ -f "${makefile}" ]] || return 0
	[[ -n "${obj_name}" ]] || return 0

	if grep -Eq "^[[:space:]]*obj-m[[:space:]]*\+=[[:space:]]*${obj_name}\.o[[:space:]]*$" "${makefile}"; then
		return 0
	fi

	local tmp
	tmp="$(mktemp)"

	awk -v obj="${obj_name}" '
		BEGIN{inserted=0; header=1}
		{
			if (inserted==0) {
				if (header==1) {
					if ($0 ~ /^[[:space:]]*#/ || $0 ~ /^[[:space:]]*$/) {
						print $0
						next
					} else {
						print "obj-m += " obj ".o"
						inserted=1
						header=0
					}
				}
				if ($0 ~ /^[[:space:]]*obj-/) {
					print "obj-m += " obj ".o"
					inserted=1
				}
			}
			print $0
			header=0
		}
		END{
			if (inserted==0) {
				print "obj-m += " obj ".o"
			}
		}
	' "${makefile}" > "${tmp}"

	chmod --reference="${makefile}" "${tmp}" 2>/dev/null || true
	mv -f "${tmp}" "${makefile}"

	if [[ "${verbose}" == "1" ]]; then
		echo "Patched ${obj_name} Kbuild for external-module builds (added: obj-m += ${obj_name}.o)." >&2
	fi
}

_i915_patch_makefile_objm() {
	_drm_patch_makefile_objm "$1" "i915" "${2:-0}"
}

# Extracts the i915 subtree plus optional extra paths from a kernel.org tarball
# into kernel-src/ using a single tar pass.
#
# Each separate tar invocation on the same .xz file requires a full xz
# re-decompression (~30-90 s).  All paths are therefore extracted together.
# Extra paths are silently skipped if absent from the tarball
# (--ignore-failed-read); callers must verify required files afterwards.
#
# Args:
#   $1: root_dir (repo root)
#   $2: kernel_src_dir (usually ${root_dir}/kernel-src)
#   $3: tarball_path (/path/to/linux-X.Y.Z.tar.xz)
#   $4: version (X.Y.Z)
#   $5: verbose (0/1)
#   $6+: optional extra paths relative to kernel root
#        (e.g. "Documentation/gpu/i915.rst" "include/drm/intel")
extract_i915_from_tarball() {
	local root_dir="$1"
	local kernel_src_dir="$2"
	local tarball_path="$3"
	local version="$4"
	local verbose="${5:-0}"
	shift 5
	local extra_paths=("$@")

	if [[ -z "${root_dir}" || -z "${kernel_src_dir}" || -z "${tarball_path}" || -z "${version}" ]]; then
		echo "extract_i915_from_tarball: missing args" >&2
		return 2
	fi
	if [[ ! -f "${tarball_path}" ]]; then
		echo "tarball not found: ${tarball_path}" >&2
		return 2
	fi

	local prefix="linux-${version}"

	# Ensure we don't keep stale files across updates.
	mkdir -p "${kernel_src_dir}"
	rm -rf "${kernel_src_dir}/drivers/gpu/drm/i915"
	rm -f  "${kernel_src_dir}/drivers/platform/x86/intel_ips.h"
	rm -f  "${kernel_src_dir}/.dkms-patches.state"
	# Clean caller-supplied extra paths for a pristine re-run.
	local _p
	for _p in "${extra_paths[@]}"; do
		rm -rf "${kernel_src_dir:?}/${_p}"
	done

	mkdir -p "${kernel_src_dir}/drivers/gpu/drm"

	# Build the full list of tar paths for a single extraction pass.
	# intel_ips.h is included here; it is optional and handled by --ignore-failed-read.
	local tar_targets=(
		"${prefix}/drivers/gpu/drm/i915"
		"${prefix}/drivers/platform/x86/intel_ips.h"
	)
	for _p in "${extra_paths[@]}"; do
		tar_targets+=("${prefix}/${_p}")
	done

	echo "Extracting i915 source tree from $(basename "${tarball_path}") (xz decompression, please wait)..." >&2
	# --ignore-failed-read: silently skip optional paths absent from this kernel version.
	tar -C "${kernel_src_dir}" --ignore-failed-read -xf "${tarball_path}" \
		--strip-components=1 \
		"${tar_targets[@]}" 2>/dev/null || true
	echo "Extraction complete." >&2

	if [[ ! -d "${kernel_src_dir}/drivers/gpu/drm/i915" ]]; then
		echo "ERROR: drivers/gpu/drm/i915 not found in ${tarball_path}" >&2
		return 2
	fi

	echo "${version}" > "${root_dir}/UPSTREAM_VERSION"

	local makefile="${kernel_src_dir}/drivers/gpu/drm/i915/Makefile"
	_i915_patch_makefile_objm "${makefile}" "${verbose}"
}

# Extracts the xe subtree from a kernel.org tarball into kernel-src/.
#
# Mirrors extract_i915_from_tarball but for drivers/gpu/drm/xe. Intended to run
# after the i915 extraction so they share the same kernel-src/ snapshot.
#
# Args:
#   $1: root_dir (repo root)
#   $2: kernel_src_dir (usually ${root_dir}/kernel-src)
#   $3: tarball_path (/path/to/linux-X.Y.Z.tar.xz)
#   $4: version (X.Y.Z)
#   $5: verbose (0/1)
extract_xe_from_tarball() {
	local root_dir="$1"
	local kernel_src_dir="$2"
	local tarball_path="$3"
	local version="$4"
	local verbose="${5:-0}"

	if [[ -z "${root_dir}" || -z "${kernel_src_dir}" || -z "${tarball_path}" || -z "${version}" ]]; then
		echo "extract_xe_from_tarball: missing args" >&2
		return 2
	fi
	if [[ ! -f "${tarball_path}" ]]; then
		echo "tarball not found: ${tarball_path}" >&2
		return 2
	fi

	local prefix="linux-${version}"

	mkdir -p "${kernel_src_dir}/drivers/gpu/drm"
	rm -rf "${kernel_src_dir}/drivers/gpu/drm/xe"

	echo "Extracting xe source tree from $(basename "${tarball_path}")..." >&2
	tar -C "${kernel_src_dir}" --ignore-failed-read -xf "${tarball_path}" \
		--strip-components=1 \
		"${prefix}/drivers/gpu/drm/xe" 2>/dev/null || true
	echo "Extraction complete." >&2

	if [[ ! -d "${kernel_src_dir}/drivers/gpu/drm/xe" ]]; then
		echo "ERROR: drivers/gpu/drm/xe not found in ${tarball_path}" >&2
		return 2
	fi

	local makefile="${kernel_src_dir}/drivers/gpu/drm/xe/Makefile"
	_drm_patch_makefile_objm "${makefile}" "xe" "${verbose}"

	# xe's Makefile pulls shared i915 sources/headers via $(srctree)/drivers/gpu/drm/i915/...
	# For external (DKMS) module builds, $(srctree) is the kernel headers tree, which
	# does not contain i915 source. Redirect those lookups to $(M), which DKMS sets to
	# our vendored kernel-src/ tree (where we extract both i915 and xe).
	# shellcheck disable=SC2016 # literal Makefile $(srctree) token, not a shell expansion
	if grep -q '\$(srctree)/drivers/gpu/drm/i915/' "${makefile}"; then
		# shellcheck disable=SC2016 # literal Makefile $(...) tokens, not a shell expansion
		sed -i 's|\$(srctree)/drivers/gpu/drm/i915/|$(M)/drivers/gpu/drm/i915/|g' "${makefile}"
		if [[ "${verbose}" == "1" ]]; then
			echo "Rewrote xe Makefile: \$(srctree)/drivers/gpu/drm/i915/ -> \$(M)/drivers/gpu/drm/i915/" >&2
		fi
	fi

	# Shared i915 trace headers (patched by 0001-trace-define_trace-use-dkms-trace-include-path)
	# use TRACE_INCLUDE_PATH like "display" / "gvt", which requires the i915 root to be on
	# the include path. xe's Makefile only adds the display subdir, so add the parent too.
	# shellcheck disable=SC2016 # literal Makefile $(M) token, not a shell expansion
	if ! grep -q -- '-I\$(M)/drivers/gpu/drm/i915[^/]' "${makefile}"; then
		# shellcheck disable=SC2016 # literal Makefile $(M) tokens, not a shell expansion
		sed -i 's|-I\$(M)/drivers/gpu/drm/i915/display/|-I$(M)/drivers/gpu/drm/i915/display/ \\\n    -I$(M)/drivers/gpu/drm/i915 |' "${makefile}"
	fi
}
