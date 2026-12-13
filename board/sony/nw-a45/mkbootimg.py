#!/usr/bin/env python3
"""Pack an Android v0 boot image for U-Boot's "bootwalkman".

    mkbootimg.py [--cmdline ARGS] KERNEL OUT [RAMDISK]

KERNEL is the zImage with the DTB appended. bootwalkman loads the kernel at
0x80008000 and the ramdisk at 0x81000000 whatever the header says, and
passes the ramdisk to the kernel as ATAG_INITRD2. It appends the header's
command line (ARGS, at most 511 bytes) to the one it builds.
"""
import struct
import sys

PAGE = 2048
LIMIT = 16 << 20        # BOOTIMG / RECOVERY partition size


def pad(b):
    return b + b'\0' * (-len(b) % PAGE)


def main():
    args = sys.argv[1:]
    cmdline = b''
    if args[:1] == ['--cmdline'] and len(args) > 1:
        cmdline = args[1].encode()
        args = args[2:]
    if len(args) not in (2, 3) or len(cmdline) > 511:
        sys.exit(__doc__)
    kernel = open(args[0], 'rb').read()
    ramdisk = open(args[2], 'rb').read() if len(args) == 3 else b''
    hdr = struct.pack('<8s10I16s512s32s1024s',
                      b'ANDROID!',
                      len(kernel), 0x80008000,
                      len(ramdisk), 0x81000000,
                      0, 0x80f00000,
                      0x80000100, PAGE, 0, 0,
                      b'', cmdline, b'', b'')
    img = pad(hdr) + pad(kernel) + pad(ramdisk)
    if len(img) > LIMIT:
        sys.exit(f'image is {len(img)} bytes, limit {LIMIT:#x}')
    open(args[1], 'wb').write(img)
    print(f'{args[1]}: kernel+dtb {len(kernel)} bytes, '
          f'ramdisk {len(ramdisk)} bytes'
          + (f', cmdline "{cmdline.decode()}"' if cmdline else ''))


main()
