# The toolchain release carries x86_64-hosted compilers under their family's
# name, and aarch64-hosted ones for a few families under the same name with
# -aarch64 appended (toolchain-aarch64.yml). The top Makefile reads this file
# for `make toolname` and its download check, and external.mk reads it for the
# BR2_TOOLCHAIN_EXTERNAL_URL the defconfigs spell with OPENIPC_TOOLCHAIN, so
# all three name the same archive.
#
# TOOLCHAIN_HOST_ARCH=x86_64 or aarch64 on the command line or in the
# environment overrides the guess from uname -m. Hosts that are neither get the
# x86_64 name, which is what every host got before aarch64 archives existed.
ifeq ($(TOOLCHAIN_HOST_ARCH),)
TOOLCHAIN_HOST_ARCH := $(if $(filter aarch64 arm64,$(shell uname -m)),aarch64,x86_64)
endif

ifeq ($(TOOLCHAIN_HOST_ARCH),aarch64)
OPENIPC_TOOLCHAIN_SUFFIX := -aarch64
else ifeq ($(TOOLCHAIN_HOST_ARCH),x86_64)
OPENIPC_TOOLCHAIN_SUFFIX :=
else
$(error TOOLCHAIN_HOST_ARCH=$(TOOLCHAIN_HOST_ARCH): toolchains are published for x86_64 and aarch64 hosts only)
endif
