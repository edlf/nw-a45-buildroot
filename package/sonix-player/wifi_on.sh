#!/bin/sh
# Sonix Player's Wi-Fi switch, on: the Walkman's driver and wpa_supplicant,
# as S45wifi starts them. The player runs DHCP (udhcpc -q) and the network
# choice itself, through wpa_cli. Already up: nothing to do.
IF=wlan0
CONF=/usr/data/wpa_supplicant.conf
PID=/var/run/wpa_supplicant.pid

[ -f $PID ] && kill -0 "$(cat $PID)" 2>/dev/null && exit 0
modprobe wlan_mt8590 || exit 1
n=0
while [ ! -e /sys/class/net/$IF ]; do
	n=$((n + 1))
	[ $n -gt 20 ] && { echo "wifi_on: no $IF"; exit 1; }
	sleep 0.5
done
ip link set $IF up
exec wpa_supplicant -B -i $IF -c $CONF -P $PID
