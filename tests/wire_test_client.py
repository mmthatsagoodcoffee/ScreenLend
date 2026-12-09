#!/usr/bin/env python3
"""Client half of the wire-protocol test: an independent implementation of the
receiver's handshake and record decryption. Checks every record sent by
tests/wire_test_server.swift (the real Mac StreamServer).

  python wire_test_client.py --code ABCDE-FGHJK-LMNPQ-RSTUV-WXYZ2 --port 48112
  python wire_test_client.py --code <wrong code> --port 48112 --expect-reject

Exit code 0 = behaved as expected. Needs: pip install cryptography
"""
import argparse, hashlib, hmac, os, socket, struct, sys
from cryptography.hazmat.primitives.ciphers.aead import AESGCM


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
    a = ap.parse_args()
    key = key_from_code(a.code)

    s = socket.create_connection((a.host, a.port), timeout=10)
    nc = os.urandom(32)
    s.sendall(b"SLP1" + nc)
    reply = read_full(s, 64)
    ns, server_tag = reply[:32], reply[32:]
    server_ok = hmac.compare_digest(server_tag, hmac.new(key, b"ScreenLend v1 server" + nc + ns, hashlib.sha256).digest())
    if a.expect_reject:
        # With the wrong code the server's proof must not verify, and it must send no video
        # after we answer with our (equally wrong) proof.
        s.sendall(hmac.new(key, b"ScreenLend v1 client" + nc + ns, hashlib.sha256).digest())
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
    s.sendall(hmac.new(key, b"ScreenLend v1 client" + nc + ns, hashlib.sha256).digest())
    aead = AESGCM(hkdf32(key, nc + ns, b"ScreenLend v1 stream"))
    counter = good = 0
    try:
        while True:
            header = read_full(s, 4)
            (length,) = struct.unpack(">I", header)
            body = read_full(s, length + 16)
            nonce = b"\x00" * 4 + struct.pack(">Q", counter)
            plain = aead.decrypt(nonce, body, header)  # raises on a bad tag
            counter += 1
            index = struct.unpack(">I", plain[:4])[0]
            if plain != expected_frame(index, len(plain)):
                print("FAIL: record %d has wrong contents" % counter); sys.exit(1)
            good += 1
    except (EOFError, socket.timeout, ConnectionError):
        pass
    print("decrypted and verified %d records" % good)
    sys.exit(0 if good > 0 else 1)


if __name__ == "__main__":
    main()
