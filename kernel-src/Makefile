# SPDX-License-Identifier: GPL-2.0

# External-module wrapper for DKMS.
# The actual driver lives at drivers/gpu/drm/i915/

LINUXINCLUDE := \
	-I$(src)/include \
	-idirafter $(src)/compat/include \
	$(LINUXINCLUDE) \
	-include $(src)/include/config.h

# Absolute path to this DKMS module source tree (used by MODULE_ABS_PATH()).
subdir-ccflags-y += -DDKMS_MODULE_SOURCE_DIR='$(abspath $(src))'

# Some kernels (e.g. emt26) define pr_fmt globally in printk.h without an
# #ifndef guard, causing -Werror to promote macro-redefinition CPP warnings
# to errors in i915/xe files that define their own pr_fmt prefix.
# GCC macro-redefinition warnings are not in the -Wcpp category, so
# -Wno-error=cpp is insufficient; use -Wno-error to cancel the base -Werror
# for this out-of-tree module only.
subdir-ccflags-y += -Wno-error

obj-m += drivers/gpu/drm/i915/
obj-m += drivers/gpu/drm/xe/
