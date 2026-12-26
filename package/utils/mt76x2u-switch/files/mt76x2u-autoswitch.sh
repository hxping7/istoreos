#!/bin/sh
# Switch MediaTek MT7612U USB WiFi adapter (0e8d:2870 CD-ROM mode)
# into WiFi mode (0e8d:7612).
MSG=5553424312345678000000000000061b000000020000000000000000000000
SW=/usr/sbin/mt76x2u-switch

switch_dev() {
	dev="$1"
	name=$(basename "$dev")
	bus=$(cat "$dev/busnum" 2>/dev/null)
	dn=$(cat "$dev/devnum" 2>/dev/null)
	[ -n "$bus" ] && [ -n "$dn" ] || return 1
	dp=/dev/bus/usb/$(printf '%03d' "$bus")/$(printf '%03d' "$dn")
	for intf in /sys/bus/usb/devices/"$name":*; do
		[ -e "$intf" ] || continue
		i=$(basename "$intf")
		if [ -e "/sys/bus/usb/devices/$i/driver" ]; then
			echo "$i" > /sys/bus/usb/drivers/usb-storage/unbind 2>/dev/null
			sleep 1
		fi
	done
	[ -e "$dp" ] && $SW "$dp" bulkrd 0x02 0 "$MSG"
}

for i in 1 2 3 4 5 6 7 8 9 10; do
	switched=1
	for dev in /sys/bus/usb/devices/*; do
		[ -f "$dev/idVendor" ] || continue
		[ "$(cat "$dev/idVendor" 2>/dev/null)" = "0e8d" ] || continue
		[ "$(cat "$dev/idProduct" 2>/dev/null)" = "2870" ] || continue
		switch_dev "$dev"
		switched=0
	done
	[ "$switched" = "1" ] && [ "$i" -gt 2 ] && break
	sleep 1
done
