#!/usr/bin/env python3
"""Android boot images (header v0-v2) and Rockchip resource images (RSCE): unpack and pack.

    androidimg.py unpack  boot.img OUTDIR        kernel, ramdisk, second, recovery_dtbo, dtb, header.json
                                                 (and second/ unpacked when it is an RSCE resource image)
    androidimg.py pack    OUTDIR boot.img        the reverse, from header.json + the part files
    androidimg.py rsce    OUT.img NAME=FILE ...  a Rockchip resource image (e.g. rk-kernel.dtb=our.dtb)
    androidimg.py selftest [VENDOR_BOOT_IMG]     round trips, including a byte-identical repack of a
                                                 vendor image when one is given

Boot image v2 layout: 1660-byte header in a page; kernel, ramdisk, second, recovery_dtbo, dtb,
each padded to the page size. RSCE: a 512-byte header ("RSCE", u16 partition version, u16 index
table version, u8 header blocks, u8 table offset blocks, u8 entry blocks, a pad byte, u32 entry count), then
512-byte "ENTR" entries (name[220], hash[32], u32 hash size, u32 content block, u32 content size;
the vendor's hash is SHA1 of the content, size 20), then the contents,
each starting on a 512-byte block.
"""
import hashlib, json, os, struct, sys

HDR_V2 = 1660


def pg(n, ps):
    return (n + ps - 1) // ps * ps


def unpack(path, out):
    b = open(path, "rb").read()
    if b[:8] != b"ANDROID!":
        raise ValueError("not an Android boot image")
    ks, ka, rs, ra, ss, sa, ta, ps, ver, osv = struct.unpack_from("<10I", b, 8)
    h = {"kernel_addr": ka, "ramdisk_addr": ra, "second_addr": sa, "tags_addr": ta, "page_size": ps,
         "header_version": ver, "os_version": osv, "name": b[48:64].rstrip(b"\0").decode("latin1"),
         "cmdline": b[64:576].rstrip(b"\0").decode("latin1"), "id": b[576:608].hex(),
         "extra_cmdline": b[608:1632].rstrip(b"\0").decode("latin1")}
    sizes = [("kernel", ks), ("ramdisk", rs), ("second", ss)]
    if ver >= 1:
        rdo_size, rdo_off, hsz = struct.unpack_from("<IQI", b, 1632)
        h.update(recovery_dtbo_offset=rdo_off, header_size=hsz)
        sizes.append(("recovery_dtbo", rdo_size))
    if ver >= 2:
        dtb_size, dtb_addr = struct.unpack_from("<IQ", b, 1648)
        h["dtb_addr"] = dtb_addr
        sizes.append(("dtb", dtb_size))
    os.makedirs(out, exist_ok=True)
    off = ps
    for name, size in sizes:
        h[name + "_size"] = size
        if size:
            open(os.path.join(out, name), "wb").write(b[off:off + size])
        off += pg(size, ps)
    h["image_size"] = len(b)
    json.dump(h, open(os.path.join(out, "header.json"), "w"), indent=1)
    sec = os.path.join(out, "second")
    if os.path.exists(sec) and open(sec, "rb").read(4) == b"RSCE":
        rsce_unpack(sec, os.path.join(out, "second.d"))
    return h


def pack(src, out_path, sha1_id=True):
    h = json.load(open(os.path.join(src, "header.json")))
    ps, ver = h["page_size"], h["header_version"]
    names = ["kernel", "ramdisk", "second"] + (["recovery_dtbo"] if ver >= 1 else []) + (["dtb"] if ver >= 2 else [])
    data = {n: (open(os.path.join(src, n), "rb").read() if h.get(n + "_size") else b"") for n in names}
    hdr = bytearray(HDR_V2 if ver >= 2 else (1648 if ver == 1 else 1632))
    hdr[0:8] = b"ANDROID!"
    struct.pack_into("<10I", hdr, 8, len(data["kernel"]), h["kernel_addr"], len(data["ramdisk"]), h["ramdisk_addr"],
                     len(data["second"]), h["second_addr"], h["tags_addr"], ps, ver, h["os_version"])
    hdr[48:64] = h["name"].encode("latin1")[:16].ljust(16, b"\0")
    cmd = h["cmdline"].encode("latin1")
    extra = h.get("extra_cmdline", "").encode("latin1")
    if len(cmd) > 511 or len(extra) > 1023:
        raise ValueError("command line too long")
    hdr[64:576] = cmd.ljust(512, b"\0")
    hdr[608:1632] = extra.ljust(1024, b"\0")
    if ver >= 1:
        # recovery_dtbo offset: as given (0 when absent)
        struct.pack_into("<IQI", hdr, 1632, len(data["recovery_dtbo"]), h.get("recovery_dtbo_offset", 0), len(hdr))
    if ver >= 2:
        struct.pack_into("<IQ", hdr, 1648, len(data["dtb"]), h.get("dtb_addr", 0))
    if sha1_id:
        # mkbootimg's id: SHA1 over each part followed by its size (u32), as in AOSP mkbootimg
        s = hashlib.sha1()
        for n in names:
            s.update(data[n]); s.update(struct.pack("<I", len(data[n])))
        hdr[576:608] = s.digest().ljust(32, b"\0")
    else:
        hdr[576:608] = bytes.fromhex(h["id"])
    blob = bytearray(bytes(hdr).ljust(ps, b"\0"))
    for n in names:
        blob += data[n] + bytes(pg(len(data[n]), ps) - len(data[n]))
    if "image_size" in h and h["image_size"] > len(blob) and not sha1_id:
        blob += bytes(h["image_size"] - len(blob))      # vendor images may be padded to the partition
    open(out_path, "wb").write(blob)
    return len(blob)


def rsce_unpack(path, out):
    b = open(path, "rb").read()
    if b[:4] != b"RSCE":
        raise ValueError("not an RSCE resource image")
    pver, iver, hblk, tblk, eblk, count = struct.unpack_from("<HHBBBxI", b, 4)
    os.makedirs(out, exist_ok=True)
    meta = {"partition_version": pver, "index_version": iver, "header_blocks": hblk, "table_block": tblk,
            "entry_blocks": eblk, "entries": []}
    for i in range(count):
        e = (tblk + i * eblk) * 512
        if b[e:e + 4] != b"ENTR":
            raise ValueError("entry %d has no ENTR tag" % i)
        name = b[e + 4:e + 224].split(b"\0")[0].decode("latin1")
        hsz, blk, size = struct.unpack_from("<III", b, e + 256)
        open(os.path.join(out, name.replace("/", "_")), "wb").write(b[blk * 512: blk * 512 + size])
        content = b[blk * 512: blk * 512 + size]
        if hsz and b[e + 224:e + 224 + hsz] != hashlib.sha1(content).digest()[:hsz]:
            raise ValueError("entry %s: stored hash does not match SHA1 of its content" % name)
        meta["entries"].append({"name": name, "block": blk, "size": size, "hash_size": hsz})
    meta["image_size"] = len(b)
    json.dump(meta, open(os.path.join(out, "rsce.json"), "w"), indent=1)
    return meta


def rsce_pack(out_path, items, pver=0, iver=0):
    """items: [(name, bytes)]. Header 1 block, table from block 1, one block per entry, contents after."""
    count = len(items)
    blob = bytearray(512 * (1 + count))
    blob[0:4] = b"RSCE"
    struct.pack_into("<HHBBBxI", blob, 4, pver, iver, 1, 1, 1, count)
    blk = 1 + count
    for i, (name, data) in enumerate(items):
        e = (1 + i) * 512
        blob[e:e + 4] = b"ENTR"
        blob[e + 4:e + 224] = name.encode("latin1")[:219].ljust(220, b"\0")
        blob[e + 224:e + 244] = hashlib.sha1(data).digest()
        struct.pack_into("<III", blob, e + 256, 20, blk, len(data))
        blob += data + bytes((len(data) + 511) // 512 * 512 - len(data))
        blk += (len(data) + 511) // 512
    open(out_path, "wb").write(blob)
    return len(blob)


def selftest(vendor=None):
    import tempfile
    bad = 0
    def check(name, ok):
        nonlocal bad
        print("%s  %s" % ("PASS" if ok else "FAIL", name)); bad += 0 if ok else 1
    with tempfile.TemporaryDirectory() as d:
        k, r, dtb = os.urandom(5000), os.urandom(3000), b"\xd0\x0d\xfe\xed" + os.urandom(900)
        rs = os.path.join(d, "res.img")
        rsce_pack(rs, [("rk-kernel.dtb", dtb), ("logo.bmp", os.urandom(1200))])
        m = rsce_unpack(rs, os.path.join(d, "res.d"))
        check("RSCE round trip: names and contents", [e["name"] for e in m["entries"]] == ["rk-kernel.dtb", "logo.bmp"]
              and open(os.path.join(d, "res.d", "rk-kernel.dtb"), "rb").read() == dtb)
        src = os.path.join(d, "src"); os.makedirs(src)
        for n, v in (("kernel", k), ("ramdisk", r), ("second", open(rs, "rb").read()), ("dtb", dtb)):
            open(os.path.join(src, n), "wb").write(v)
        json.dump({"kernel_addr": 0x10008000, "ramdisk_addr": 0x11000000, "second_addr": 0x10f00000, "tags_addr": 0x10000100,
                   "page_size": 2048, "header_version": 2, "os_version": 0, "name": "", "cmdline": "console=ttyS2",
                   "extra_cmdline": "", "kernel_size": 1, "ramdisk_size": 1, "second_size": 1, "recovery_dtbo_size": 0,
                   "dtb_size": 1, "dtb_addr": 0x18300000}, open(os.path.join(src, "header.json"), "w"))
        img = os.path.join(d, "b.img"); pack(src, img)
        h = unpack(img, os.path.join(d, "u"))
        check("boot image v2 round trip: every part intact",
              all(open(os.path.join(d, "u", n), "rb").read() == v for n, v in (("kernel", k), ("ramdisk", r), ("dtb", dtb))))
        check("header: version 2, page 2048, cmdline kept", h["header_version"] == 2 and h["page_size"] == 2048 and h["cmdline"] == "console=ttyS2")
        check("the second stage was recognised as RSCE and unpacked", os.path.exists(os.path.join(d, "u", "second.d", "rk-kernel.dtb")))
        if vendor and os.path.exists(vendor):
            v = os.path.join(d, "vendor"); unpack(vendor, v)
            out = os.path.join(d, "repack.img"); pack(v, out, sha1_id=False)
            a, b2 = open(vendor, "rb").read(), open(out, "rb").read()
            n = len(b2.rstrip(b"\0"))
            check("vendor image repacked byte-identical over its content (%d bytes)" % n, a[:n] == b2[:n] and not a[n:].strip(b"\0"))
            sec = os.path.join(v, "second")
            if os.path.exists(sec) and open(sec, "rb").read(4) == b"RSCE":
                m = json.load(open(os.path.join(v, "second.d", "rsce.json")))
                items = [(e["name"], open(os.path.join(v, "second.d", e["name"].replace("/", "_")), "rb").read()) for e in m["entries"]]
                r2 = os.path.join(d, "r2.img"); rsce_pack(r2, items, m["partition_version"], m["index_version"])
                orig = open(sec, "rb").read()
                check("vendor RSCE resource repacked byte-identical", open(r2, "rb").read() == orig[:os.path.getsize(r2)]
                      and not orig[os.path.getsize(r2):].strip(b"\0"))
    print("selftest: %d failed" % bad)
    return 1 if bad else 0


def main(a):
    if not a:
        print(__doc__); return 2
    if a[0] == "unpack":
        print(json.dumps(unpack(a[1], a[2]), indent=1)); return 0
    if a[0] == "pack":
        print("wrote %s (%d bytes)" % (a[2], pack(a[1], a[2]))); return 0
    if a[0] == "rsce":
        items = [(s.split("=", 1)[0], open(s.split("=", 1)[1], "rb").read()) for s in a[2:]]
        print("wrote %s (%d bytes)" % (a[1], rsce_pack(a[1], items))); return 0
    if a[0] == "selftest":
        return selftest(a[1] if len(a) > 1 else None)
    print(__doc__); return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
