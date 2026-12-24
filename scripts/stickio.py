#!/usr/bin/env python3
"""Write the stick image to a disk, or compare a disk with it. Used by scripts/write-stick.sh.

    stickio.py size IMAGE              print the image's unpacked size in bytes
    stickio.py write IMAGE DISK        write the image to a disk (a raw device, or a file)
    stickio.py compare IMAGE [DISK]    compare a disk with the image; standard input if no DISK

IMAGE is hy300-usb-linux.img or hy300-usb-linux.img.xz. write-stick.sh is what chooses and
checks the disk: this file writes wherever it is pointed, so use that script unless you
know which disk you mean.

The image has three areas, found from its own partition table: the first megabyte (the
partition table), partition 1 (FAT, holding the update package) and partition 2 (the Linux
system). In a comparison the first megabyte and partition 2 must match exactly. In
partition 1 a few changed sectors are accepted: a computer that mounts the stick straight
after writing (macOS does) updates the FAT's own bookkeeping, and the package checks its
files by hash before it uses them anyway.

Exit status of compare: 0 good, 5 differs, 6 the disk gave fewer bytes than the image holds.
On Linux, write also compares, before it lets go of the disk, and ends the same way. Of write only:
3 the disk is in use and nothing was written, 4 the image file is damaged and the disk half written,
8 written but not compared.
"""
import errno
import fcntl
import lzma
import os
import stat
import struct
import sys
import zlib

MIB = 1 << 20
SECTOR = 512
FAT_SECTORS_ALLOWED = 256


class PaddedXz(Exception):
    """An .xz file with padding after or between its streams."""


def open_image(path):
    if not path.endswith(".xz"):
        return open(path, "rb")
    try:
        xz_unpacked_size(path)
    except PaddedXz:
        # Python's lzma cannot read past such padding: between two streams it stops without an
        # error, as if the file ended there, and after the last one it reports a cut-off file.
        sys.exit("this .xz file has padding after or between its packed parts, which this script "
                 "cannot unpack. Unpack it first (xz -dk FILE) and use the .img.")
    return lzma.open(path, "rb")


def check_unpacked(image, done):
    """Stop if an .xz image unpacked to a different size than its own index says it holds."""
    want = xz_unpacked_size(image) if image.endswith(".xz") else None
    if want is not None and want != done:
        sys.exit("the image unpacked to %d bytes, but the file says it holds %d: the .xz file is damaged "
                 "or unusual. Unpack it first (xz -dk FILE) and use the .img." % (done, want))


def read_full(stream, n):
    out = bytearray()
    while len(out) < n:
        chunk = stream.read(n - len(out))
        if not chunk:
            break
        out += chunk
    return bytes(out)


def progress(done, doing):
    """A running figure on a terminal; a plain line every 512 MB when the output goes to a file."""
    if sys.stderr.isatty():
        if (done // MIB) % 64 == 0:
            sys.stderr.write("\r  %d MB" % (done // MIB))
            sys.stderr.flush()
    elif done % (512 * MIB) == 0:
        sys.stderr.write("  %d MB %s\n" % (done // MIB, doing))
        sys.stderr.flush()


def end_progress():
    if sys.stderr.isatty():
        sys.stderr.write("\r" + " " * 24 + "\r")


def partitions(first_sector):
    """(first sector, sector count) of partitions 1 and 2 from an MBR."""
    if len(first_sector) < SECTOR or first_sector[510:512] != b"\x55\xaa":
        sys.exit("the image has no partition table: not a stick image")
    found = []
    for n in range(2):
        start, count = struct.unpack_from("<II", first_sector, 446 + 16 * n + 8)
        if not start or not count:
            sys.exit("the image's partition table has no partition %d: not a stick image" % (n + 1))
        found.append((start, count))
    return found


def xz_unpacked_size(path):
    """The unpacked size of an .xz file, read from the index at its end without unpacking it.

    An .xz file is one or more streams: a 12-byte header, the packed blocks, an index listing
    each block's packed and unpacked size, and a 12-byte footer that says how long the index
    is. This walks the streams from the last to the first. It returns None when anything is
    not as expected, and the caller then unpacks the file and counts. Padding after a stream,
    which the format allows and the xz program does not write, raises PaddedXz.
    """
    def number(buf, pos):
        value = shift = 0
        while True:
            byte = buf[pos]
            pos += 1
            value |= (byte & 0x7F) << shift
            if not byte & 0x80:
                return value, pos
            shift += 7
            if shift > 63:
                raise ValueError("number too long")

    try:
        total = 0
        with open(path, "rb") as f:
            end = f.seek(0, os.SEEK_END)
            if end == 0:
                return None
            while end > 0:
                if end >= 4:                         # padding after a stream: zero bytes in fours
                    f.seek(end - 4)
                    if f.read(4) == b"\0\0\0\0":
                        raise PaddedXz()
                if end < 32:
                    return None
                f.seek(end - 12)
                footer = f.read(12)
                if footer[10:12] != b"YZ" or zlib.crc32(footer[4:10]) != struct.unpack("<I", footer[:4])[0]:
                    return None
                index_size = (struct.unpack("<I", footer[4:8])[0] + 1) * 4
                index_start = end - 12 - index_size
                if index_start < 12:
                    return None
                f.seek(index_start)
                index = f.read(index_size)
                if index[0] != 0 or zlib.crc32(index[:-4]) != struct.unpack("<I", index[-4:])[0]:
                    return None
                count, pos = number(index, 1)
                packed = 0
                for _ in range(count):
                    block, pos = number(index, pos)
                    unpacked, pos = number(index, pos)
                    packed += (block + 3) & ~3
                    total += unpacked
                start = index_start - packed - 12
                if start < 0:
                    return None
                f.seek(start)
                if f.read(6) != b"\xfd7zXZ\0":
                    return None
                end = start
        return total
    except (OSError, ValueError, IndexError, struct.error):
        return None


def cmd_size(image):
    with open_image(image) as img:
        first = read_full(img, MIB)
        _p1, (p2, p2n) = partitions(first[:SECTOR])
        total = xz_unpacked_size(image) if image.endswith(".xz") else os.path.getsize(image)
        if total is None or total < len(first):
            total = len(first)               # the slow way: unpack it all and count
            try:
                while True:
                    block = img.read(4 * MIB)
                    if not block:
                        break
                    total += len(block)
            except (lzma.LZMAError, EOFError):
                sys.exit("the image file is damaged or cut short. Download it (or build it) again.")
    if total < (p2 + p2n) * SECTOR:
        sys.exit("the image is cut short: %d bytes, and its partition table needs %d. Download it (or build it) again."
                 % (total, (p2 + p2n) * SECTOR))
    print(total)
    return 0


def open_stick(path):
    """Open the stick for writing. On Linux it is claimed for this script alone: the system refuses if
    anything on it is mounted or otherwise in use, and nothing can mount it half way through. (A Mac
    does the first of these for every disk.)"""
    flags = os.O_RDWR
    if sys.platform.startswith("linux") and stat.S_ISBLK(os.stat(path).st_mode):
        flags |= os.O_EXCL
    try:
        return os.fdopen(os.open(path, flags), "r+b", buffering=0)
    except OSError as e:
        if e.errno != errno.EBUSY:
            raise
        print("This computer is still using %s: something on it is mounted, or a program has it open." % path)
        sys.exit(3)


def cmd_write(image, disk):
    done = 0
    with open_image(image) as img, open_stick(disk) as out:
        while True:
            try:
                block = read_full(img, 4 * MIB)
            except (lzma.LZMAError, EOFError) as e:
                end_progress()
                print("the image file cannot be unpacked: %s" % e)
                return 4
            if not block:
                break
            if done == 0:
                partitions(block[:SECTOR])
            if len(block) % SECTOR:
                sys.exit("the image is not a whole number of sectors: not a stick image")
            view = memoryview(block)
            while view:
                view = view[out.write(view):]
            done += len(block)
            progress(done, "written")
        os.fsync(out.fileno())
        end_progress()
        check_unpacked(image, done)
        print("wrote %d bytes" % done)
        if sys.platform.startswith("linux") and stat.S_ISBLK(os.fstat(out.fileno()).st_mode):
            # Compare while the stick is still claimed. As soon as it is let go, many desktops mount it,
            # and that alone changes it.
            fcntl.ioctl(out, 0x1261)        # BLKFLSBUF: forget what is in memory, so that the stick itself is read
            print("Reading it back to check ...", flush=True)
            return cmd_compare(image, disk, fat_allowed=0)      # nobody else can have changed anything yet
    return 8


def cmd_compare(image, disk, fat_allowed=FAT_SECTORS_ALLOWED):
    img = open_image(image)
    src = open(disk, "rb", buffering=0) if disk else sys.stdin.buffer
    (p1, p1n), (p2, _p2n) = (0, 0), (0, 0)
    bad_table = False
    bad_fat = []          # sector numbers inside partition 1
    bad_root = []         # megabyte numbers from the start of the disk
    done = 0
    short = False
    while True:
        want = read_full(img, MIB)
        if not want:
            break
        if done == 0:
            (p1, p1n), (p2, _p2n) = partitions(want[:SECTOR])
        got = read_full(src, len(want))
        if len(got) != len(want):
            done += len(got)
            short = True
            break
        if want != got:
            for off in range(0, len(want), SECTOR):
                if want[off:off + SECTOR] == got[off:off + SECTOR]:
                    continue
                sector = (done + off) // SECTOR
                if p1 <= sector < p1 + p1n:
                    bad_fat.append(sector - p1)
                elif sector >= p2:
                    if not bad_root or bad_root[-1] != done // MIB:
                        bad_root.append(done // MIB)
                else:
                    bad_table = True
        done += len(want)
        progress(done, "checked")
    end_progress()
    if not short:
        check_unpacked(image, done)

    if short:
        print("SHORT READ: the stick gave only %d bytes and then stopped (pulled out, or too small for this image)." % done)
        print("What was compared before it stopped:")
    else:
        print("read %d bytes, the whole image" % done)
    print("partition table (first megabyte): " + ("DIFFERS" if bad_table else "identical"))
    line = "partition 1 (FAT, the update package): "
    if bad_fat:
        line += "%d of %d sectors differ (first: %s%s)" % (
            len(bad_fat), p1n, ", ".join(str(s) for s in bad_fat[:8]), " ..." if len(bad_fat) > 8 else "")
    else:
        line += "identical"
    print(line)
    if bad_root:
        print("partition 2 (the Linux system): DIFFERS in %d megabyte blocks, first at megabyte %d" % (len(bad_root), bad_root[0]))
    else:
        print("partition 2 (the Linux system): identical" + (" as far as it was read" if short else ""))

    good = not bad_table and not bad_root and len(bad_fat) <= fat_allowed
    if short:
        print("RESULT: NOT CHECKED TO THE END" + ("" if good else ", and differences were already found"))
        return 6
    if not good and not bad_table and not bad_root:
        print("RESULT: NOT A FRESH COPY. The Linux system matches; only partition 1 differs. That is "
              "expected on a stick that has been used in a projector, which keeps files there. On a "
              "stick written a moment ago it means a bad write: write it again.")
        return 5
    if not good:
        print("RESULT: NOT GOOD. If this stick was written a moment ago, write it again; if it fails twice, "
              "try another stick. If it has been started in a projector since then, or plugged into a Linux "
              "computer that opens sticks by itself, this is expected and says nothing about the stick.")
        return 5
    if bad_fat:
        print("RESULT: GOOD. Only the FAT's own bookkeeping differs, which a computer changes when it mounts the stick.")
    else:
        print("RESULT: GOOD. The stick matches the image exactly.")
    return 0


def main():
    args = sys.argv[1:]
    if len(args) == 2 and args[0] == "size":
        return cmd_size(args[1])
    if len(args) == 3 and args[0] == "write":
        return cmd_write(args[1], args[2])
    if len(args) in (2, 3) and args[0] == "compare":
        return cmd_compare(args[1], args[2] if len(args) == 3 else None)
    sys.exit(__doc__.strip())


if __name__ == "__main__":
    sys.exit(main())
