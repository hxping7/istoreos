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
#   p3  @ 480 MiB, 2048 MiB, ext4     /overlay (user config + user APKs)
#   p4  @2528 MiB, 55277569 sectors   user data on the factory eMMC layout
#
# p4 is NOT part of the sysupgrade image payload. Its MBR entry is copied
# verbatim from the factory disk so that sysupgrade sees the same partition
# table and never rewrites/shifts p4. ptgen inserts a 63-sector gap between
# partitions, but factory p4 starts immediately at p3's end (sector 5177344),
# so the 16-byte p4 entry is patched into the MBR after ptgen.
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
# Usage: gen_image_xiaobao.sh <output> <boot-dir> <rootfs-image>

set -e

OUTPUT="$1"
KERNELDIR="$2"
ROOTFSIMAGE="$3"

KERNEL_SIZE=128M
KERNEL_OFFSET=32M
ROOTFS_SIZE=256M
ROOTFS_OFFSET=192M
DATA_SIZE=2048M
DATA_OFFSET=480M

# The factory MBR carries the ASCII disk signature "OWRT" (bytes
# 4f 57 52 54) at offset 0x1b8. Nothing depends on it at runtime - boot.scr
# asks U-Boot for the PARTUUID of the live disk - but hard coding it keeps
# the MBR byte-identical to the factory one instead of changing with every
# rebuild.
#
# ptgen stores the value with cpu_to_le32(), so feeding it the big-endian
# reading of "OWRT" (0x4f575254) lands in the MBR byte-reversed as "TRWO".
# Pass the byte-swapped value instead, which puts the literal ASCII bytes in
# the MBR:
#     0x5452574f  --le32-->  4f 57 52 54  = "OWRT"
SIGNATURE=5452574f

rm -f "$OUTPUT"

# -l 1 is not an alignment request. ptgen only calls round_to_kb() for
# partitions that have no explicit @offset, and all three partitions here
# have one, so -l never touches the start sectors. What -l does do is set
# kb_align != 0, which is the *only* way to stop ptgen from calling
# round_to_cyl() on the partition end:
#
#     sect = start + size * 2;
#     if (kb_align == 0)
#             sect = round_to_cyl(sect);      /* up to 16*63 = 1008 sectors */
#
# That rounding is what used to produce 263072 / 525072 / 4195056 sectors
# instead of the factory 262144 / 524288 / 4194304. With it disabled ptgen
# emits a partition table that is byte-for-byte identical to the factory
# one, CHS fields included.
#
# ptgen prints the resulting offsets/sizes (in bytes) on stdout:
#   kernel_off kernel_size rootfs_off rootfs_size data_off data_size
set -- $(ptgen -o "$OUTPUT" -h 16 -s 63 -l 1 \
	-t 0x83 -N boot   -p "${KERNEL_SIZE}@${KERNEL_OFFSET}" \
	-t 0x83 -N rootfs -p "${ROOTFS_SIZE}@${ROOTFS_OFFSET}" \
	-t 0x83 -N data   -p "${DATA_SIZE}@${DATA_OFFSET}" \
	-S "0x${SIGNATURE}")

# Patch factory partition 4 entry into the MBR at 0x1ce (offset 494):
#   status 00, CHS start 0f ff ff, type 83, CHS end 0f ff ff,
#   start LBA 0x004f0000 (5177344 sectors = 2528 MiB),
#   size 0x034b7801 (55277569 sectors).
printf '\000\017\377\377\203\017\377\377\000\000\117\000\001\170\113\003' \
	| dd of="$OUTPUT" bs=1 seek=494 conv=notrunc 2>/dev/null

KERNELOFFSET=$(( $1 / 512 ))
KERNELSIZE=$2
ROOTFSOFFSET=$(( $3 / 512 ))
ROOTFSSIZE=$(( $4 / 512 ))
DATAOFFSET=$(( $5 / 512 ))

# rootfs partition: zero it first so the image has no stale bytes, then
# drop the squashfs in place.
ROOTFS_BYTES=$4
ACTUAL=$(stat -c %s "$ROOTFSIMAGE")
if [ "$ACTUAL" -gt "$ROOTFS_BYTES" ]; then
	echo "ERROR: rootfs is $ACTUAL bytes, does not fit into the $ROOTFS_BYTES byte rootfs partition" >&2
	echo "       reduce TARGET_ROOTFS_PARTSIZE packages or grow the partition (and the factory layout)" >&2
	exit 1
fi
dd if=/dev/zero of="$OUTPUT" bs=512 seek="$ROOTFSOFFSET" conv=notrunc count="$ROOTFSSIZE"
dd if="$ROOTFSIMAGE" of="$OUTPUT" bs=512 seek="$ROOTFSOFFSET" conv=notrunc

# mark the data partition as "needs to be (re)created" by fstools
echo "RESET000" | dd of="$OUTPUT" bs=512 seek="$DATAOFFSET" conv=notrunc,sync count=1

# Do *not* write the "PREVENT SMART PARTED FROM MODIFYING MBR DISKID" marker
# that gen_image_generic.sh puts at offset 0: the factory MBR has an all-zero
# boot code area (0x000-0x1b7), and parted is never run on this image.

# /boot as ext4, carrying boot.scr + kernel.img + rockchip.dtb
make_ext4fs -J -L kernel -l "$KERNELSIZE" \
	${SOURCE_DATE_EPOCH:+-T ${SOURCE_DATE_EPOCH}} \
	"$OUTPUT.kernel" "$KERNELDIR"

dd if="$OUTPUT.kernel" of="$OUTPUT" bs=512 seek="$KERNELOFFSET" conv=notrunc
rm -f "$OUTPUT.kernel"
