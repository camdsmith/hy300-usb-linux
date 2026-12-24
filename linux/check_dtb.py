#!/usr/bin/env python3
"""Check which devices a compiled device tree switches on (run by linux/build.sh).

    check_dtb.py TREE.dtb ALLOWLIST     exit 1 unless they are exactly the ones in ALLOWLIST
    check_dtb.py TREE.dtb               list them

Any node with a `compatible` that is switched on can get a driver, and a driver can move pins and
supplies. So the list is kept in a file (one node path per line), and a node that comes or goes by
accident stops the build. Reads the flattened tree itself, not a tool's text output.
"""
import struct
import sys

FDT_BEGIN_NODE, FDT_END_NODE, FDT_PROP, FDT_NOP, FDT_END = 1, 2, 3, 4, 9


def parse(blob):
    magic, _total, off_struct, off_strings = struct.unpack_from(">IIII", blob, 0)
    if magic != 0xD00DFEED:
        raise SystemExit("not a device tree blob")
    nodes, path, i = {}, [], off_struct
    while True:
        tok = struct.unpack_from(">I", blob, i)[0]
        i += 4
        here = "/" + "/".join(x for x in path if x)
        if tok == FDT_BEGIN_NODE:
            end = blob.index(b"\0", i)
            path.append(blob[i:end].decode())
            i = (end + 4) & ~3
            nodes["/" + "/".join(x for x in path if x)] = {}
        elif tok == FDT_END_NODE:
            path.pop()
        elif tok == FDT_PROP:
            ln, nameoff = struct.unpack_from(">II", blob, i)
            i += 8
            name = blob[off_strings + nameoff:blob.index(b"\0", off_strings + nameoff)].decode()
            nodes[here][name] = blob[i:i + ln]
            i = (i + ln + 3) & ~3
        elif tok == FDT_END:
            return nodes
        elif tok != FDT_NOP:
            raise SystemExit("bad token %d" % tok)


def enabled(nodes, p):
    """A node is on unless it, or a node above it, says otherwise."""
    parts = p.split("/")
    for k in range(1, len(parts) + 1):
        status = nodes.get("/".join(parts[:k]) or "/", {}).get("status")
        if status is not None and status.rstrip(b"\0") not in (b"okay", b"ok"):
            return False
    return True


def main():
    if len(sys.argv) not in (2, 3):
        raise SystemExit(__doc__)
    nodes = parse(open(sys.argv[1], "rb").read())
    on = {p for p, props in nodes.items() if "compatible" in props and enabled(nodes, p)}
    if len(sys.argv) == 2:
        print("\n".join(sorted(on)))
        return 0
    want = {line.strip() for line in open(sys.argv[2]) if line.strip() and not line.startswith("#")}
    for p in sorted(on - want):
        print("FAIL switched on but not on the list:", p)
    for p in sorted(want - on):
        print("FAIL on the list but not switched on:", p)
    print("device list check: %s (%d devices)" % ("OK" if on == want else "FAILED", len(on)))
    return 0 if on == want else 1


if __name__ == "__main__":
    sys.exit(main())
