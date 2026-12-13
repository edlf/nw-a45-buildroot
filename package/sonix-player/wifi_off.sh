#!/bin/sh
# Sonix Player's Wi-Fi switch, off: DHCP and wpa_supplicant stopped, the
# interface down. The driver stays loaded: unloading it is untested on this
# port, and a failed reload can leave the device unable to reboot.
IF=wlan0
for p in /var/run/udhcpc.$IF.pid /var/run/wpa_supplicant.pid; do
	[ -f $p ] && kill "$(cat $p)" 2>/dev/null
	rm -f $p
done
killall -q udhcpc
ip link set $IF down 2>/dev/null
exit 0
