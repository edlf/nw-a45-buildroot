#!/usr/bin/env python3
"""Pack Sony's CXD3778GF volume tables into the cxd3778gf driver's firmware.

    mkvoltables.py [--single] TABLE_DIR OUT

TABLE_DIR holds the master volume tables (*.tbl, 84950 bytes) as wampy
collects them: TABLE_DIR/master_volume/ov_<id>[_cew]_<model>.tbl. They are
Sony's and are not kept in this tree (see external/volume-tables/README.md).

OUT is sony/cxd3778gf-hp-vol.bin in its container form: "CXDV", version 1,
the entry count, a reserved word, then per entry a 32-byte NUL-padded name
and the 121 rows of 13 bytes the driver uses for one output mode. The driver
offers the entries as "Headphone Gain Mode", in this order; the first is the
one it starts with: the NW-A40 series' EU table (single-ended, low gain),
which is what the NW-A45 has always used here. EU tables are much quieter
than the others at the same step.

--single writes only that first table, 1573 bytes, the form a driver without
gain modes takes.
"""

import os
import struct
import sys

TABLE_SIZE = 84950
STEPS, ROW = 121, 13
SLICE = STEPS * ROW
MODES = 27  # output modes per effect setting
SE_LOW_GAIN, SE_HIGH_GAIN = 1, 2  # S-Master single-ended, Sony's numbering

# (stock table id, label), the A45's own first
FAMILIES = [("1290", "A40"), ("1288", "ZX300"), ("1280", "WM1A")]


def find_table(table_dir, ident, eu):
    d = os.path.join(table_dir, "master_volume")
    prefix = "ov_%s_cew_" % ident if eu else "ov_%s_" % ident
    for name in sorted(os.listdir(d)):
        if not name.endswith(".tbl") or not name.startswith(prefix):
            continue
        if not eu and name.startswith("ov_%s_cew_" % ident):
            continue
        return os.path.join(d, name)
    return None


def mode_slice(data, mode):
    # [effects off/on][mode][step][13], effects off; an 8-byte trailer follows
    off = (0 * MODES + mode) * SLICE
    return data[off:off + SLICE]


def main():
    args = sys.argv[1:]
    single = args[:1] == ["--single"]
    if single:
        args = args[1:]
    if len(args) != 2:
        sys.exit(__doc__)
    table_dir, out = args

    entries = []
    for ident, label in FAMILIES:
        for eu in (True, False):
            path = find_table(table_dir, ident, eu)
            if path is None:
                print("mkvoltables: no %s%s table" % (ident, " EU" if eu else ""), file=sys.stderr)
                continue
            data = open(path, "rb").read()
            if len(data) != TABLE_SIZE:
                print("mkvoltables: %s is %d bytes, not %d" % (path, len(data), TABLE_SIZE), file=sys.stderr)
                continue
            low, high = mode_slice(data, SE_LOW_GAIN), mode_slice(data, SE_HIGH_GAIN)
            base = "%s%s" % (label, " EU" if eu else "")
            # Most tables give both gains the same rows, and several players
            # share tables (the WM1A's are the A40's): only curves that
            # differ are offered, under the first name they were found by.
            if low == high:
                candidates = [(base, low)]
            else:
                candidates = [(base + " low gain", low), (base + " high gain", high)]
            for name, table in candidates:
                if any(table == t for _, t in entries):
                    continue
                entries.append((name, table))

    if not entries:
        sys.exit("mkvoltables: no volume tables in %s" % table_dir)
    if len(entries) > 16:
        sys.exit("mkvoltables: %d entries, the driver takes 16" % len(entries))

    if single:
        entries = entries[:1]
        blob = bytearray(entries[0][1])
    else:
        blob = bytearray(struct.pack("<4sIII", b"CXDV", 1, len(entries), 0))
        for name, table in entries:
            raw = name.encode("ascii")
            assert len(raw) < 32 and len(table) == SLICE
            blob += raw.ljust(32, b"\0") + table
    os.makedirs(os.path.dirname(out) or ".", exist_ok=True)
    with open(out, "wb") as f:
        f.write(blob)
    for i, (name, _) in enumerate(entries):
        print("mkvoltables: %2d %s" % (i, name))


if __name__ == "__main__":
    main()
