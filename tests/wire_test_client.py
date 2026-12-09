#!/usr/bin/env python3
"""Client half of the wire-protocol test: an independent implementation of the
receiver's side of protocol v2 (docs/PROTOCOL.md). Checks every record sent by
tests/wire_test_server.swift (the real Mac StreamServer), reports two monitors
and expects the server to answer with SHOW 1.

  python wire_test_client.py --code ABCDE-FGHJK-LMNPQ-RSTUV-WXYZ2 --port 48112
  python wire_test_client.py --code <wrong code> --port 48112 --expect-reject
  python wire_test_client.py --code <code> --port 48112 --old-version

Exit code 0 = behaved as expected. Needs: pip install cryptography
"""
import argparse, hashlib, hmac, os, socket, struct, sys
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

VIDEO, SHOW, MONITORS = 0x01, 0x02, 0x10


def key_from_code(code):
    norm = "".join(c for c in code.upper() if c not in "- \t\r\n")
    return hashlib.sha256(b"ScreenLend pairing v1\n" + norm.encode()).digest()


def hkdf32(ikm, salt, info):
    prk = hmac.new(salt, ikm, hashlib.sha256).digest()
    return hmac.new(prk, info + b"\x01", hashlib.sha256).digest()


def read_full(s, n):
    buf = b""
    while len(buf) < n:
        chunk = s.recv(n - len(buf))
        if not chunk:
            raise EOFError
        buf += chunk
    return buf


def seal(aead, counter, rtype, payload):
    plain = bytes([rtype]) + payload
    header = struct.pack(">I", len(plain))
    return header + aead.encrypt(b"\x00" * 4 + struct.pack(">Q", counter), plain, header)


def monitors_payload(current, monitors):
    out = bytes([current, len(monitors)])
    for width, height, primary, name in monitors:
        n = name.encode()
        out += struct.pack(">HHBB", width, height, 1 if primary else 0, len(n)) + n
    return out


def expected_frame(index, size):
    d = bytearray((index * 31 + i * 7) & 0xFF for i in range(size))
    d[0:4] = struct.pack(">I", index)
    return bytes(d)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--code", required=True)
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=48112)
    ap.add_argument("--expect-reject", action="store_true")
    ap.add_argument("--old-version", action="store_true", help="send the v1 magic; the server must close without replying")
    a = ap.parse_args()
    key = key_from_code(a.code)

    s = socket.create_connection((a.host, a.port), timeout=10)
    nc = os.urandom(32)
    if a.old_version:
        s.sendall(b"SLP1" + nc)
        s.settimeout(5)
        try:
            got = s.recv(64)
        except (socket.timeout, OSError):
            got = b"timeout"
        ok = got == b""
        print("old version test:", "PASS" if ok else "FAIL (server replied or kept the connection open)")
        sys.exit(0 if ok else 1)

    s.sendall(b"SLP2" + nc)
    reply = read_full(s, 64)
    ns, server_tag = reply[:32], reply[32:]
    server_ok = hmac.compare_digest(server_tag, hmac.new(key, b"ScreenLend v2 server" + nc + ns, hashlib.sha256).digest())
    client_tag = hmac.new(key, b"ScreenLend v2 client" + nc + ns, hashlib.sha256).digest()
    if a.expect_reject:
        # With the wrong code the server's proof must not verify, and it must send no video
        # after we answer with our (equally wrong) proof.
        s.sendall(client_tag)
        s.settimeout(3)
        try:
            leaked = s.recv(64)
        except (socket.timeout, OSError):
            leaked = b""
        ok = (not server_ok) and leaked == b""
        print("reject test:", "PASS" if ok else "FAIL (server_ok=%s leaked=%d bytes)" % (server_ok, len(leaked)))
        sys.exit(0 if ok else 1)

    if not server_ok:
        print("FAIL: server proof did not verify"); sys.exit(1)
    s.sendall(client_tag)
    from_mac = AESGCM(hkdf32(key, nc + ns, b"ScreenLend v2 mac to pc"))
    to_mac = AESGCM(hkdf32(key, nc + ns, b"ScreenLend v2 pc to mac"))
    # Record 0: an unknown type, which the server must skip. Record 1: the monitor list.
    s.sendall(seal(to_mac, 0, 0x7F, b"ignore me"))
    s.sendall(seal(to_mac, 1, MONITORS, monitors_payload(0, [(2560, 1440, True, "Display 1"), (1920, 1080, False, "B\u00fcro 2")])))

    counter = good = 0
    shows = []
    try:
        while True:
            header = read_full(s, 4)
            (length,) = struct.unpack(">I", header)
            body = read_full(s, length + 16)
            nonce = b"\x00" * 4 + struct.pack(">Q", counter)
            plain = from_mac.decrypt(nonce, body, header)  # raises on a bad tag
            counter += 1
            rtype, payload = plain[0], plain[1:]
            if rtype == SHOW:
                shows.append(payload)
                continue
            if rtype != VIDEO:
                print("FAIL: record %d has unexpected type 0x%02x" % (counter, rtype)); sys.exit(1)
            index = struct.unpack(">I", payload[:4])[0]
            if payload != expected_frame(index, len(payload)):
                print("FAIL: record %d has wrong contents" % counter); sys.exit(1)
            good += 1
    except (EOFError, socket.timeout, ConnectionError):
        pass
    print("decrypted and verified %d video records, SHOW records: %s" % (good, [p.hex() for p in shows]))
    sys.exit(0 if good > 0 and shows == [b"\x01"] else 1)


if __name__ == "__main__":
    main()
