#!/usr/bin/env python3
"""Android recovery update.zip: build, whole-file sign (like `signapk -w`), and verify the way the
recovery does (AOSP bootable/recovery/install/verifier.cpp), without Java or AOSP tools.

    otazip.py build  OUT.zip --binary update-binary [--metadata K=V ...] [--file ZIPPATH=LOCALFILE ...]
                     --key KEY.pk8 --cert CERT.x509.pem
    otazip.py verify FILE.zip --cert CERT.x509.pem [--cert ...]
    otazip.py selftest KEY.pk8 CERT.x509.pem

Whole-file signature: the zip's End Of Central Directory comment holds a PKCS#7 SignedData (no
signed attributes) over every byte of the file up to, but not including, the EOCD comment-length
field, followed by a 6-byte footer: u16 signature_start (from the end of the file), 0xFF 0xFF,
u16 comment size. The recovery checks: the footer, the EOCD magic at the start of the EOCD, no
second EOCD magic inside the comment, then RSA PKCS#1 v1.5 over SHA-256 (the certificate is
sha256WithRSA) with a key from otacerts.zip.

The HY300 RK3326 firmware trusts otacerts.zip/testkey.x509.pem (serial 92A528C773D7A141), which is
the test key in Rockchip's Android SDK; its private key is public (FriendlyELEC's rk3399-android-8.1
mirror, build/make/target/product/security/testkey.pk8). That key has the same modulus as the firmware's certificate.
"""
import hashlib, io, os, struct, subprocess, sys, tempfile, time, zipfile

EOCD = b"PK\x05\x06"


def _openssl(args, data=None):
    p = subprocess.run(["openssl"] + args, input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if p.returncode != 0:
        raise RuntimeError("openssl %s: %s" % (args[0], p.stderr.decode(errors="replace").strip()[-300:]))
    return p.stdout


def key_pem(pk8_path):
    """PKCS#8 DER (testkey.pk8) -> PEM, in a temporary file the caller deletes."""
    pem = _openssl(["pkcs8", "-inform", "DER", "-nocrypt", "-in", pk8_path])
    fd, path = tempfile.mkstemp(suffix=".pem"); os.write(fd, pem); os.close(fd)
    return path


def build_zip(files, when=(2026, 1, 1, 0, 0, 0)):
    """files: [(zip path, bytes, mode)]. Fixed timestamps: the same inputs give the same zip."""
    bio = io.BytesIO()
    with zipfile.ZipFile(bio, "w", zipfile.ZIP_DEFLATED) as z:
        for name, data, mode in files:
            zi = zipfile.ZipInfo(name, date_time=when)
            zi.external_attr = (mode & 0xFFFF) << 16
            zi.compress_type = zipfile.ZIP_STORED if name.endswith("update-binary") else zipfile.ZIP_DEFLATED
            z.writestr(zi, data)
    b = bio.getvalue()
    if b[-22:-18] != EOCD or b[-2:] != b"\0\0":
        raise ValueError("unexpected zip tail: expected an EOCD with an empty comment")
    return b


def sign_whole_file(zip_bytes, pk8, cert):
    signed = zip_bytes[:-2]                    # everything up to the comment-length field
    kp = key_pem(pk8)
    try:
        with tempfile.NamedTemporaryFile() as t:
            t.write(signed); t.flush()
            sig = _openssl(["cms", "-sign", "-binary", "-noattr", "-md", "sha256", "-signer", cert, "-inkey", kp,
                            "-outform", "DER", "-in", t.name])
    finally:
        os.unlink(kp)
    total = len(sig) + 6
    if total > 0xFFFF:
        raise ValueError("signature too large for the comment")
    comment = sig + struct.pack("<H", total) + b"\xff\xff" + struct.pack("<H", total)
    if EOCD in comment:
        raise ValueError("the signature contains an EOCD marker: change the zip contents and sign again")
    return signed + struct.pack("<H", len(comment)) + comment


# ---- verification, following AOSP verifier.cpp ----

def _der_len(b, i):
    n = b[i]; i += 1
    if n < 0x80:
        return n, i
    k = n & 0x7F
    return int.from_bytes(b[i:i + k], "big"), i + k


def _der_next(b, i):
    """(tag, content_start, content_end, next_index)"""
    tag = b[i]; ln, j = _der_len(b, i + 1)
    return tag, j, j + ln, j + ln


def pkcs7_signature(der):
    """The RSA signature OCTET STRING of the first SignerInfo, walking the structure exactly as
    verifier.cpp's read_pkcs7 does (and failing where it would fail, e.g. on signed attributes)."""
    tag, s, e, _ = _der_next(der, 0); assert tag == 0x30, "ContentInfo"
    tag, s2, e2, nx = _der_next(der, s); assert tag == 0x06, "contentType OID"          # skip OID
    tag, s3, e3, _ = _der_next(der, nx); assert tag == 0xA0, "[0] explicit"
    tag, s4, e4, _ = _der_next(der, s3); assert tag == 0x30, "SignedData"
    i = s4
    for what in ("version", "digestAlgorithms", "contentInfo"):
        _, _, _, i = _der_next(der, i)
    while der[i] & 0xE0 == 0xA0:                                                       # [0] certs, [1] crls
        _, _, _, i = _der_next(der, i)
    tag, ss, se, _ = _der_next(der, i); assert tag == 0x31, "signerInfos SET"
    tag, si, sie, _ = _der_next(der, ss); assert tag == 0x30, "SignerInfo"
    j = si
    for what in ("version", "issuerAndSerial", "digestAlgorithm", "digestEncryptionAlgorithm"):
        tag, _, _, j = _der_next(der, j)
        if what == "digestEncryptionAlgorithm" and tag != 0x30:
            raise ValueError("SignerInfo has signed attributes: the recovery's parser rejects this")
    tag, os_, oe, _ = _der_next(der, j)
    if tag != 0x04:
        raise ValueError("no signature OCTET STRING where the recovery expects it")
    return der[os_:oe]


def verify(blob, certs):
    """Return (ok, message)."""
    if len(blob) < 6 + 22:
        return False, "too short"
    f = blob[-6:]
    if f[2] != 0xFF or f[3] != 0xFF:
        return False, "footer is wrong"
    comment_size = f[4] | (f[5] << 8)
    signature_start = f[0] | (f[1] << 8)
    if signature_start > comment_size:
        return False, "signature start beyond the comment"
    eocd_size = comment_size + 22
    if eocd_size > len(blob):
        return False, "EOCD larger than the file"
    eocd = blob[-eocd_size:]
    if eocd[:4] != EOCD:
        return False, "signature length does not match the EOCD marker"
    if EOCD in eocd[4:]:
        return False, "EOCD marker occurs after the start of the EOCD"
    signed_len = len(blob) - eocd_size + 22 - 2
    digest = hashlib.sha256(blob[:signed_len]).digest()
    sig_der = eocd[eocd_size - signature_start: eocd_size - 6]
    try:
        rsa_sig = pkcs7_signature(sig_der)
    except (AssertionError, ValueError, IndexError) as e:
        return False, "PKCS#7 not accepted: %s" % e
    for cert in certs:
        pub = _openssl(["x509", "-in", cert, "-pubkey", "-noout"])
        with tempfile.NamedTemporaryFile() as pk, tempfile.NamedTemporaryFile() as sg:
            pk.write(pub); pk.flush(); sg.write(rsa_sig); sg.flush()
            try:
                rec = _openssl(["pkeyutl", "-verifyrecover", "-pubin", "-inkey", pk.name, "-in", sg.name])
            except RuntimeError:
                continue
        # DigestInfo for SHA-256: 30 31 30 0d 06 09 60 86 48 01 65 03 04 02 01 05 00 04 20 || hash
        prefix = bytes.fromhex("3031300d060960864801650304020105000420")
        if rec == prefix + digest:
            return True, "signature verified with %s (SHA-256 over %d bytes)" % (os.path.basename(cert), signed_len)
    return False, "no key in the list verifies the signature"


def selftest(pk8, cert):
    bad = 0
    def check(name, ok):
        nonlocal bad
        print("%s  %s" % ("PASS" if ok else "FAIL", name)); bad += 0 if ok else 1
    files = [("META-INF/com/google/android/update-binary", b"#!/system/bin/sh\necho hi\n", 0o755),
             ("META-INF/com/android/metadata", b"ota-type=BLOCK\n", 0o644)]
    z = sign_whole_file(build_zip(files), pk8, cert)
    ok, msg = verify(z, [cert]); check("signed zip verifies: " + msg, ok)
    check("it is still a valid zip with both entries", sorted(zipfile.ZipFile(io.BytesIO(z)).namelist()) == sorted(n for n, _, _ in files))
    t = bytearray(z); t[100] ^= 1
    check("one flipped byte in the signed region is rejected", not verify(bytes(t), [cert])[0])
    t = bytearray(z); t[-1] ^= 1
    check("a damaged footer is rejected", not verify(bytes(t), [cert])[0])
    with tempfile.TemporaryDirectory() as d:
        _openssl(["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", d + "/k.pem", "-out", d + "/c.pem",
                  "-days", "1", "-subj", "/CN=other", "-sha256"])
        check("a zip signed by another key is rejected", not verify(z, [d + "/c.pem"])[0])
        # signed attributes must make the recovery's parser fail, as on the device
        kp = key_pem(pk8)
        try:
            with tempfile.NamedTemporaryFile() as tt:
                tt.write(build_zip(files)[:-2]); tt.flush()
                sig = _openssl(["cms", "-sign", "-binary", "-md", "sha256", "-signer", cert, "-inkey", kp, "-outform", "DER", "-in", tt.name])
        finally:
            os.unlink(kp)
        try:
            pkcs7_signature(sig); caught = False
        except ValueError:
            caught = True
        check("a signature with signed attributes is refused by the parser", caught)
    # independent check of the signature with openssl's own CMS verifier (detached content)
    eocd_size = (z[-2] | (z[-1] << 8)) + 22
    sstart = z[-6] | (z[-5] << 8)
    der = z[-eocd_size:][eocd_size - sstart: eocd_size - 6]
    with tempfile.NamedTemporaryFile() as c, tempfile.NamedTemporaryFile() as s:
        c.write(z[:len(z) - eocd_size + 20]); c.flush(); s.write(der); s.flush()
        p = subprocess.run(["openssl", "cms", "-verify", "-binary", "-inform", "DER", "-in", s.name, "-content", c.name,
                            "-noverify", "-certfile", cert], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        check("openssl cms -verify accepts the detached signature too", p.returncode == 0)
    print("selftest: %d failed" % bad)
    return 1 if bad else 0


def main(a):
    if not a:
        print(__doc__); return 2
    if a[0] == "selftest":
        return selftest(a[1], a[2])
    if a[0] == "verify":
        certs = [a[i + 1] for i, x in enumerate(a) if x == "--cert"]
        ok, msg = verify(open(a[1], "rb").read(), certs); print(("OK  " if ok else "BAD ") + msg); return 0 if ok else 1
    if a[0] == "build":
        out = a[1]
        files = [("META-INF/com/google/android/update-binary", open(a[a.index("--binary") + 1], "rb").read(), 0o755)]
        meta = [a[i + 1] for i, x in enumerate(a) if x == "--metadata"]
        files.append(("META-INF/com/android/metadata", ("\n".join(meta) + "\n").encode(), 0o644))
        for i, x in enumerate(a):
            if x == "--file":
                zp, lf = a[i + 1].split("=", 1); files.append((zp, open(lf, "rb").read(), 0o644))
        z = sign_whole_file(build_zip(files), a[a.index("--key") + 1], a[a.index("--cert") + 1])
        open(out, "wb").write(z)
        ok, msg = verify(z, [a[a.index("--cert") + 1]])
        print("wrote %s (%d bytes); %s" % (out, len(z), msg)); return 0 if ok else 1
    print(__doc__); return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
