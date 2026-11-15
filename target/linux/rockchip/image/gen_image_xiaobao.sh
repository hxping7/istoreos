#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
#
# Build a Xiaobao NAS (RK3399) eMMC/SD image.
#
# This is a board specific variant of scripts/gen_image_generic.sh. The only
# difference is the partition layout, which is copied verbatim from the
# factory iStoreOS image (istoreos-21.02.3-2023051913-xiaobao-squashfs.img):
#
#   p1  @  32 MiB, 128 MiB, ext4      /boot  (boot.scr, kernel.img, rockchip.dtb)
#   p2  @ 192 MiB, 256 MiB, squashfs  /      (rootfs)
#   p3  @ 480 MiB, 2048 MiB, ext4     data placeholder
#
# Keeping the layout identical matters for sysupgrade: the iStoreOS
# platform.sh compares the MBR of the running system with the one in the
# image and, when they differ, rewrites the whole disk (which would move p3
# and orphan the data partition).
#
# U-Boot itself lives in the SPI NOR flash (mtd0), so - unlike the generic
# rockchip image - there is no idbloader/u-boot-rockchip.bin to be written
# into the eMMC image.
#
# Usage: gen_image_xiaobao.sh <output> <boot-dir> <rootfs-image> <signature>

set -e

OUTPUT="$1"
KERNELDIR="$2"
ROOTFSIMAGE="$3"
SIGNATURE="$4"

KERNEL_SIZE=128M
KERNEL_OFFSET=32M
ROOTFS_SIZE=256M
ROOTFS_OFFSET=192M
DATA_SIZE=2048M
DATA_OFFSET=480M

rm -f "$OUTPUT"

# ptgen prints the resulting offsets/sizes (in bytes) on stdout:
#   kernel_off kernel_size rootfs_off rootfs_size data_off data_size
set -- $(ptgen -o "$OUTPUT" -h 16 -s 63 \
	-t 0x83 -N boot   -p "${KERNEL_SIZE}@${KERNEL_OFFSET}" \
	-t 0x83 -N rootfs -p "${ROOTFS_SIZE}@${ROOTFS_OFFSET}" \
	-t 0x83 -N data   -p "${DATA_SIZE}@${DATA_OFFSET}" \
	-S "0x${SIGNATURE}")

KERNELOFFSET=$(( $1 / 512 ))
KERNELSIZE=$2
ROOTFSOFFSET=$(( $3 / 512 ))
ROOTFSSIZE=$(( $4 / 512 ))
DATAOFFSET=$(( $5 / 512 ))

# rootfs partition: zero it first so the image has no stale bytes, then
# drop the squashfs in place.
ROOTFS_BYTES=$(( 256 * 1024 * 1024 ))
ACTUAL=$(stat -c %s "$ROOTFSIMAGE")
if [ "$ACTUAL" -gt "$ROOTFS_BYTES" ]; then
	echo "ERROR: rootfs is $ACTUAL bytes, does not fit into the 256 MiB rootfs partition" >&2
	echo "       reduce TARGET_ROOTFS_PARTSIZE packages or grow the partition (and the factory layout)" >&2
	exit 1
fi
dd if=/dev/zero of="$OUTPUT" bs=512 seek="$ROOTFSOFFSET" conv=notrunc count="$ROOTFSSIZE"
dd if="$ROOTFSIMAGE" of="$OUTPUT" bs=512 seek="$ROOTFSOFFSET" conv=notrunc

# mark the data partition as "needs to be (re)created" by fstools
echo "RESET000" | dd of="$OUTPUT" bs=512 seek="$DATAOFFSET" conv=notrunc,sync count=1

# keep "smart" parted from rewriting the MBR disk id
echo "PREVENT \"SMART\" PARTED FROM MODIFYING MBR DISKID" | dd of="$OUTPUT" bs=440 conv=notrunc,sync count=1

# /boot as ext4, carrying boot.scr + kernel.img + rockchip.dtb
make_ext4fs -J -L kernel -l "$KERNELSIZE" \
	${SOURCE_DATE_EPOCH:+-T ${SOURCE_DATE_EPOCH}} \
	"$OUTPUT.kernel" "$KERNELDIR"

dd if="$OUTPUT.kernel" of="$OUTPUT" bs=512 seek="$KERNELOFFSET" conv=notrunc
rm -f "$OUTPUT.kernel"
