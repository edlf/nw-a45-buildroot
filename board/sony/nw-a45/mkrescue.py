#!/usr/bin/env python3
"""Make the RECOVERY initramfs from the root filesystem's newc cpio archive:
the paths matching any of the glob patterns in the list file (one per line,
# for comments) are left out, and the files under OVERLAY, if given, are
added (owned by root, replacing an entry of the same path).

The overlay holds what only the rescue system has, such as the recovery
menu (package zees-recovery, installed to images/rescue-overlay):

    mkrescue.py LIST rootfs.cpio rootfs-rescue.cpio [OVERLAY]
"""
import fnmatch
import os
import stat
import sys

HDR = 110
MAGIC = b"070701"
OVERLAY_INO = 0x7f000000   # inode numbers for the added entries, clear of the archive's


def entries(data):
    off = 0
    while True:
        h = data[off:off + HDR]
        if h[:6] != MAGIC:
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


def newc(name, ino, mode, nlink, mtime, body):
    fields = [ino, mode, 0, 0, nlink, mtime, len(body), 0, 0, 0, 0, len(name) + 1, 0]
    h = MAGIC + b"".join(b"%08X" % v for v in fields)
    rec = h + name.encode() + b"\0"
    rec += b"\0" * (-len(rec) % 4) + body
    return rec + b"\0" * (-len(rec) % 4)


def is_dir(raw):
    return stat.S_ISDIR(int(raw[14:22], 16))   # the mode, newc field 1


def overlay_entries(top, prefix):
    """(path, record) for every directory, file and link under top."""
    ino = OVERLAY_INO
    for root, dirs, files in os.walk(top):
        dirs.sort()
        for n in sorted(dirs) + sorted(files):
            full = os.path.join(root, n)
            path = os.path.relpath(full, top)
            st = os.lstat(full)
            if stat.S_ISDIR(st.st_mode):
                body, nlink = b"", 2
            elif stat.S_ISLNK(st.st_mode):
                body, nlink = os.readlink(full).encode(), 1
            elif stat.S_ISREG(st.st_mode):
                body, nlink = open(full, "rb").read(), 1
            else:
                sys.exit("%s: not a file, directory or link" % full)
            ino += 1
            yield path, newc(prefix + path, ino, st.st_mode, nlink, int(st.st_mtime), body)


def main():
    if len(sys.argv) not in (4, 5):
        sys.exit(__doc__)
    lst, src, dst = sys.argv[1:4]
    overlay = sys.argv[4] if len(sys.argv) == 5 else None
    pats = [l.strip() for l in open(lst)
            if l.strip() and not l.lstrip().startswith("#")]
    data = open(src, "rb").read()

    kept, trailer, prefix = [], None, ""
    for name, raw in entries(data):
        if name == "TRAILER!!!":
            trailer = raw
            break
        if name.startswith("./"):
            prefix = "./"
        path = name[2:] if name.startswith("./") else name
        kept.append((path, raw))

    added = list(overlay_entries(overlay, prefix)) if overlay and os.path.isdir(overlay) else []
    have = {p for p, _ in kept}
    # A file of the overlay replaces the archive's; a directory both have
    # stays as the archive has it.
    replaced = {p for p, raw in added if p in have and not is_dir(raw)}
    dropped = 0
    n = 0
    with open(dst, "wb") as out:
        for path, raw in kept:
            if path in replaced or any(fnmatch.fnmatchcase(path, p) for p in pats):
                dropped += 1
                continue
            out.write(raw)
            n += len(raw)
        n_added = 0
        for path, raw in added:
            if path in have and is_dir(raw):
                continue
            out.write(raw)
            n += len(raw)
            n_added += 1
        out.write(trailer)
        n += len(trailer)
        out.write(b"\0" * (-n % 512))
    print("mkrescue: %d entries left out, %d added from %s"
          % (dropped, n_added, overlay or "no overlay"))


main()
