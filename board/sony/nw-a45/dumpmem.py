#!/usr/bin/env python3
"""Read player memory through U-Boot's fastboot: "oem run:md.b", then
"oem console", in chunks; rebuild the bytes on the host.

    dumpmem.py ADDR SIZE OUT

Handy after a watchdog reset, when DRAM still holds the dead kernel's
state, e.g. its log buffer (__log_buf in System.map, minus 0x40000000).
"""
import re
import subprocess
import sys

CHUNK = 0x2000      # md.b text for this fits U-Boot's 128 KiB console record
LINE = re.compile(r'^\(bootloader\) ([0-9a-f]{8}): ((?:[0-9a-f]{2} ){15}[0-9a-f]{2})')


def fastboot(*args):
    r = subprocess.run(['fastboot', *args], capture_output=True, text=True,
                       timeout=60)
    return r.stdout + r.stderr


def main():
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    addr, size, out = int(sys.argv[1], 0), int(sys.argv[2], 0), sys.argv[3]
    data = bytearray(size)
    got = 0
    fastboot('oem', 'console')          # drain what is already recorded
    for off in range(0, size, CHUNK):
        n = min(CHUNK, size - off)
        fastboot('oem', f'run:md.b {addr + off:#x} {n:#x}')
        for line in fastboot('oem', 'console').splitlines():
            m = LINE.match(line)
            if not m:
                continue
            a = int(m.group(1), 16) - addr
            if 0 <= a and a + 16 <= size:
                data[a:a + 16] = bytes.fromhex(m.group(2).replace(' ', ''))
                got += 16
        print(f'{off + n:#x}/{size:#x}', file=sys.stderr, end='\r')
    open(out, 'wb').write(data)
    print(f'\n{out}: {got} of {size} bytes read', file=sys.stderr)


main()
