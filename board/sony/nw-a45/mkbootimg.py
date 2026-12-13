#!/usr/bin/env python3
"""Pack an Android v0 boot image for U-Boot's "bootwalkman".

    mkbootimg.py KERNEL OUT [RAMDISK]

KERNEL is the zImage with the DTB appended. bootwalkman loads the kernel at
0x80008000 and the ramdisk at 0x81000000 whatever the header says, and
passes the ramdisk to the kernel as ATAG_INITRD2.
"""
import struct
import sys

PAGE = 2048
LIMIT = 16 << 20        # BOOTIMG / RECOVERY partition size


def pad(b):
    return b + b'\0' * (-len(b) % PAGE)


def main():
    if len(sys.argv) not in (3, 4):
        sys.exit(__doc__)
    kernel = open(sys.argv[1], 'rb').read()
    ramdisk = open(sys.argv[3], 'rb').read() if len(sys.argv) == 4 else b''
    hdr = struct.pack('<8s10I16s512s32s1024s',
                      b'ANDROID!',
                      len(kernel), 0x80008000,
                      len(ramdisk), 0x81000000,
                      0, 0x80f00000,
                      0x80000100, PAGE, 0, 0,
                      b'', b'', b'', b'')
    img = pad(hdr) + pad(kernel) + pad(ramdisk)
    if len(img) > LIMIT:
        sys.exit(f'image is {len(img)} bytes, limit {LIMIT:#x}')
    open(sys.argv[2], 'wb').write(img)
    print(f'{sys.argv[2]}: kernel+dtb {len(kernel)} bytes, '
          f'ramdisk {len(ramdisk)} bytes')


main()
