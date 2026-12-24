#!/usr/bin/env python3
"""Check the pin voltages in the finished device tree (run by linux/build.sh).

    check_pinvolt.py TREE.dtb vccio1     exit 1 unless the tree gives this group of pins a voltage and no
                                         other group one, and the supply it names is a fixed one of 1.8 V

If the tree says 1.8 V for a group of pins that really runs at 3.3 V, that can damage the processor. So the
build stops unless the tree says exactly what is expected. (Without a group, the tree must give none a voltage.)
"""
import struct
import sys


def nodes(blob):
    """Yield (path, {property: bytes}) for every node of a flattened device tree."""
    magic, _total, off_struct, off_strings = struct.unpack(">4I", blob[:16])
    if magic != 0xD00DFEED:
        sys.exit("not a device tree blob")

    def name_at(off):
        end = blob.index(b"\0", off_strings + off)
        return blob[off_strings + off:end].decode()

    pos, path, props = off_struct, [], []
    while True:
        (token,) = struct.unpack(">I", blob[pos:pos + 4])
        pos += 4
        if token == 1:  # node begins
            end = blob.index(b"\0", pos)
            path.append(blob[pos:end].decode())
            props.append({})
            pos = (end + 4) & ~3
        elif token == 2:  # node ends
            yield "/".join(path) or "/", props.pop()
            path.pop()
        elif token == 3:  # property
            length, name_off = struct.unpack(">II", blob[pos:pos + 8])
            pos += 8
            props[-1][name_at(name_off)] = blob[pos:pos + length]
            pos = (pos + length + 3) & ~3
        elif token == 9:
            return


def main():
    tree = sys.argv[1]
    want = set(sys.argv[2:])
    blob = open(tree, "rb").read()
    by_phandle, given = {}, {}
    for path, props in nodes(blob):
        if "phandle" in props:
            by_phandle[props["phandle"]] = (path, props)
        if path.rsplit("/", 1)[-1] == "io-domains":
            for name, value in props.items():
                if name.endswith("-supply"):
                    given[name[:-len("-supply")]] = (path, value)
    if set(given) != want:
        sys.exit("%s: pin groups given a voltage: %s; expected: %s"
                 % (tree, sorted(given) or "none", sorted(want) or "none"))
    for group, (path, phandle) in given.items():
        target = by_phandle.get(phandle)
        if target is None:
            sys.exit("%s: %s/%s-supply points at nothing" % (tree, path, group))
        tpath, tprops = target
        volts = (tprops.get("regulator-min-microvolt"), tprops.get("regulator-max-microvolt"))
        fixed = b"regulator-fixed\0" in tprops.get("compatible", b"") + b""
        if not fixed or volts != (struct.pack(">I", 1800000),) * 2:
            sys.exit("%s: %s-supply points at %s, which is not a fixed 1.8 V regulator" % (tree, group, tpath))
    print("%s: pin voltages OK (%s)" % (tree.rsplit("/", 1)[-1], ", ".join("%s at 1.8 V" % g for g in sorted(given)) or "none given"))


if __name__ == "__main__":
    main()
