#!/usr/bin/env python3
"""Patch generated /etc/usb-mode.json.

MediaTek MT7612U autorun devices (0e8d:2870) are handled by the dedicated
mt76x2u-switch hotplug helper, so remove them from usbmode's database to
avoid two tools racing for the same device.
"""
import json
import sys

path = sys.argv[1]

with open(path, "r") as f:
    data = json.load(f)

removed = []
devices = data.get("devices", {})
for dev in ("0e8d:2870",):
    if dev in devices:
        del devices[dev]
        removed.append(dev)

with open(path, "w") as f:
    json.dump(data, f, indent="\t")
    f.write("\n")
print("patched usb-mode.json: removed", removed)
