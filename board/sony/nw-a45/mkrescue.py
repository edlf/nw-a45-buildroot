#!/usr/bin/env python3
"""Copy a newc cpio archive, leaving out the paths matching any of the
glob patterns in the list file (one per line, # for comments).

Used to cut the music player out of the initramfs for RECOVERY, which must
fit 16 MiB with the kernel: mkrescue.py LIST rootfs.cpio rootfs-rescue.cpio
"""
import fnmatch
import sys

HDR = 110


def entries(data):
    off = 0
    while True:
        h = data[off:off + HDR]
        if h[:6] != b"070701":
            sys.exit("not a newc cpio at offset %d" % off)
        f = [int(h[6 + 8 * i:14 + 8 * i], 16) for i in range(13)]
        filesize, namesize = f[6], f[11]
        nend = off + HDR + namesize
        name = data[off + HDR:nend - 1].decode()
        dstart = (nend + 3) & ~3
        end = (dstart + filesize + 3) & ~3
        yield name, data[off:end]
        if name == "TRAILER!!!":
            return
        off = end


def main():
    lst, src, dst = sys.argv[1:4]
    pats = [l.strip() for l in open(lst)
            if l.strip() and not l.lstrip().startswith("#")]
    data = open(src, "rb").read()
    dropped = 0
    with open(dst, "wb") as out:
        n = 0
        for name, raw in entries(data):
            path = name[2:] if name.startswith("./") else name
            if any(fnmatch.fnmatchcase(path, p) for p in pats):
                dropped += 1
                continue
            out.write(raw)
            n += len(raw)
        out.write(b"\0" * (-n % 512))
    print("mkrescue: %d entries left out" % dropped)


main()
