#!/usr/bin/env python3
"""Stand-in for the Mac sender: speaks the ScreenLend protocol (docs/PROTOCOL.md)
and streams a raw HEVC Annex-B file. An independent implementation of the wire
format, used to test the Windows receiver without a Mac.

  python fake_sender.py --code ABCDE-FGHJK-LMNPQ-RSTUV-WXYZ2 --file test.h265

Needs: pip install cryptography
"""
import argparse, hashlib, hmac, os, socket, struct, sys, time
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"


def key_from_code(code: str) -> bytes:
    norm = "".join(c for c in code.upper() if c not in "- \t\r\n")
    if len(norm) != 25 or any(c not in ALPHABET for c in norm):
        sys.exit("pairing code must be 25 characters from " + ALPHABET)
    return hashlib.sha256(b"ScreenLend pairing v1\n" + norm.encode()).digest()


def hkdf32(ikm: bytes, salt: bytes, info: bytes) -> bytes:
    prk = hmac.new(salt, ikm, hashlib.sha256).digest()
    return hmac.new(prk, info + b"\x01", hashlib.sha256).digest()


def read_full(conn, n):
    buf = b""
    while len(buf) < n:
        chunk = conn.recv(n - len(buf))
        if not chunk:
            raise EOFError
        buf += chunk
    return buf


def serve_one(conn, key, data, seconds, chunk):
    conn.settimeout(5)
    hello = read_full(conn, 36)
    if hello[:4] != b"SLP1":
        print("  not a ScreenLend client"); return
    nc = hello[4:]
    ns = os.urandom(32)
    conn.sendall(ns + hmac.new(key, b"ScreenLend v1 server" + nc + ns, hashlib.sha256).digest())
    try:
        client_tag = read_full(conn, 32)
    except (EOFError, socket.timeout):
        print("  client hung up after our proof (its pairing code differs)"); return
    if not hmac.compare_digest(client_tag, hmac.new(key, b"ScreenLend v1 client" + nc + ns, hashlib.sha256).digest()):
        print("  client failed authentication"); return
    print("  client authenticated, streaming")
    aead = AESGCM(hkdf32(key, nc + ns, b"ScreenLend v1 stream"))
    counter = 0
    delay = seconds / max(1, len(data) / chunk)
    for off in range(0, len(data), chunk):
        plain = data[off:off + chunk]
        header = struct.pack(">I", len(plain))
        nonce = b"\x00" * 4 + struct.pack(">Q", counter)
        counter += 1
        conn.sendall(header + aead.encrypt(nonce, plain, header))  # ciphertext || 16-byte tag
        time.sleep(delay)
    print("  sent %d records" % counter)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--code", required=True)
    ap.add_argument("--file", required=True, help="raw HEVC Annex-B stream")
    ap.add_argument("--bind", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=48100)
    ap.add_argument("--seconds", type=float, default=8, help="pace the file over this long")
    ap.add_argument("--chunk", type=int, default=16384)
    ap.add_argument("--once", action="store_true")
    a = ap.parse_args()
    key = key_from_code(a.code)
    data = open(a.file, "rb").read()
    srv = socket.socket()
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind((a.bind, a.port))
    srv.listen(1)
    print("listening on %s:%d" % (a.bind, a.port), flush=True)
    while True:
        conn, peer = srv.accept()
        print("connection from", peer[0], flush=True)
        try:
            serve_one(conn, key, data, a.seconds, a.chunk)
        except (OSError, EOFError) as e:
            print("  ended:", e)
        finally:
            conn.close()
        sys.stdout.flush()
        if a.once:
            break


if __name__ == "__main__":
    main()
