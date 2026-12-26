# SPDX-License-Identifier: GPL-2.0-only

include $(TOPDIR)/rules.mk
include $(INCLUDE_DIR)/image.mk

DEVICE_VARS += UBOOT_DEVICE_NAME

define Build/Compile
	(cd ../dts/rk3588 && ./check.sh)
	$(CP) $(LINUX_DIR)/COPYING $(KDIR)/COPYING.linux
endef

### Image scripts ###
define Build/boot-common
	# This creates a new folder copies the dtb (as rockchip.dtb) 
	# and the kernel image (as kernel.img)
	rm -fR $@.boot
	mkdir -p $@.boot

	$(CP) $(IMAGE_KERNEL) $@.boot/kernel.img
endef

define Build/boot-script
	# Make an U-boot image and copy it to the boot partition
	mkimage -A arm -O linux -T script -C none -a 0 -e 0 -d $(if $(1),$(1),default).bootscript $@.boot/boot.scr
endef

define Build/pine64-img
	# Creates the final SD/eMMC images, 
	# combining boot partition, root partition as well as the u-boot bootloader

	# Generate a new partition table in $@ with 16 MiB of 
	# offset for the u-boot-rockchip.bin (idbloader + u-boot) to fit:
	# http://opensource.rock-chips.com/wiki_Boot_option#Boot_flow
	#
	# U-Boot SPL expects the U-Boot ITB to be located at sector 0x4000 (8 MiB) on the MMC storage
	SIGNATURE="$(IMG_PART_SIGNATURE)" \
	PARTOFFSET=16M $(SCRIPT_DIR)/gen_image_generic.sh \
		$@ \
		$(CONFIG_TARGET_KERNEL_PARTSIZE) $@.boot \
		$(CONFIG_TARGET_ROOTFS_PARTSIZE) $(IMAGE_ROOTFS) \
		1024

	# Copy the u-boot-rockchip.bin to the image at sector 0x40
	dd if="$(STAGING_DIR_IMAGE)"/$(UBOOT_DEVICE_NAME)-u-boot-rockchip.bin of="$@" seek=64 conv=notrunc
endef

### Legacy Image scripts ###
define Build/boot-common-legacy
	# This creates a new folder copies the dtbs (as rockchip*.dtb) 
	# and the kernel image (as kernel.img)
	rm -fR $@.boot
	mkdir -p $@.boot

	i=0; \
	for dts in $(DEVICE_DTS); do \
		$(CP) $(KDIR)/image-$${dts##*/}.dtb $@.boot/rockchip$$(perl -e 'printf "%b\n",'$$i).dtb || exit 1; \
		let i+=1; \
	done
	$(LN) rockchip0.dtb $@.boot/rockchip.dtb
	$(CP) $(IMAGE_KERNEL) $@.boot/kernel.img
endef

define Build/boot-script-legacy
	# Make an U-boot image and copy it to the boot partition
	mkimage -A arm -O linux -T script -C none -a 0 -e 0 -d legacy/$(if $(1),$(1),default).bootscript $@.boot/boot.scr
endef

### Xiaobao NAS image ###
# boot-common-legacy leaves /boot/rockchip.dtb as a symlink to rockchip0.dtb,
# a leftover of the boards that ship several DTBs. U-Boot's ext4 driver does
# follow fast symlinks (ext4fs_read_symlink() in fs/ext4/ext4_common.c), but
# the factory /boot holds a single regular file, so materialise the copy and
# drop the numbered original: one less thing the boot chain has to resolve,
# and /boot ends up looking exactly like the factory one.
define Build/xiaobao-boot-dtb
	rm -f $@.boot/rockchip.dtb
	$(CP) $@.boot/rockchip0.dtb $@.boot/rockchip.dtb
	rm -f $@.boot/rockchip0.dtb
endef

# The board keeps U-Boot in SPI NOR, so unlike pine64-img there is no
# u-boot-rockchip.bin to be written into the eMMC image. The partition
# layout is hard coded in gen_image_xiaobao.sh to match the factory
# firmware exactly (p1 /boot @32M/128M, p2 rootfs @192M/256M,
# p3 overlay @480M/2048M, p4 user data from 2528M), which keeps sysupgrade
# from rewriting the whole disk and preserves the user overlay/data
# partitions the same way.
define Build/xiaobao-img
	sh $(TOPDIR)/target/linux/rockchip/image/gen_image_xiaobao.sh \
		$@ $@.boot $(IMAGE_ROOTFS)
endef

### Devices ###
define Device/Default
  PROFILES := Default
  KERNEL = kernel-bin | lzma | fit lzma $$(DTS_DIR)/$$(DEVICE_DTS).dtb
  BOOT_SCRIPT :=
  IMAGES := sysupgrade.img.gz
  IMAGE/sysupgrade.img.gz = boot-common | boot-script $$(BOOT_SCRIPT) | pine64-img | gzip | append-metadata
  DEVICE_DTS = rockchip/$$(SOC)-$(lastword $(subst _, ,$(1)))
  UBOOT_DEVICE_NAME = $(lastword $(subst _, ,$(1)))-$$(SOC)
endef

define Device/Legacy
  KERNEL = kernel-bin
  DEVICE_DTS_DIR := ../dts
  DEVICE_DTS = $$(SOC)/$$(SOC)-$(lastword $(subst _, ,$(1)))
  IMAGE/sysupgrade.img.gz = boot-common-legacy | boot-script-legacy $$(BOOT_SCRIPT) | pine64-img | gzip | append-metadata
endef

include $(SUBTARGET).mk

$(eval $(call BuildImage))
