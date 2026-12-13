#!/bin/sh
# adbsend LOCAL REMOTE: copy a file over the adb shell as base64 chunks
# (adb push is broken on this link), install it atomically, check md5.
set -e
L=$1; R=$2
T=$(mktemp -d)
gzip -9c "$L" | base64 -w0 | fold -w 3500 | split -l 1 - "$T/c"
adb shell "rm -f /tmp/xfer.b64"
for f in "$T"/c*; do adb shell "echo '$(cat "$f")' >> /tmp/xfer.b64"; done
want=$(md5sum < "$L" | cut -d' ' -f1)
mode=$(stat -c %a "$L")
adb shell "base64 -d /tmp/xfer.b64 | gunzip > $R.new && chmod $mode $R.new && mv $R.new $R && rm /tmp/xfer.b64 && sync && md5sum $R" | grep -q "$want"
rm -rf "$T"
echo "sent $R"
