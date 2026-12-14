#!/bin/sh
# Sonix Player's Wi-Fi switch, off: DHCP and wpa_supplicant stopped, the
# interface down, and the driver unloaded, which powers the WiFi function of
# the connectivity chip off (the driver powers it on at probe). Only then does
# the chip stop waking suspend: with the interface merely down, every sleep
# ends at once on the connectivity wake. wifi_on.sh loads the driver again.
IF=wlan0
for p in /var/run/udhcpc.$IF.pid /var/run/wpa_supplicant.pid; do
	[ -f $p ] && kill "$(cat $p)" 2>/dev/null
	rm -f $p
done
killall -q udhcpc
# wpa_supplicant lets go of the interface before the driver goes
n=0
while pidof wpa_supplicant >/dev/null && [ $n -lt 20 ]; do
	n=$((n + 1))
	sleep 0.1
done
ip link set $IF down 2>/dev/null
rmmod wlan_mt8590 2>/dev/null
exit 0
