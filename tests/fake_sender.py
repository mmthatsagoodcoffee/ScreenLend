#!/usr/bin/env python3
"""Stand-in for the Mac sender: speaks the ScreenLend protocol v2 (docs/PROTOCOL.md)
and streams a raw HEVC Annex-B file. An independent implementation of the wire
format, used to test the Windows receiver without a Mac.

  python fake_sender.py --code ABCDE-FGHJK-LMNPQ-RSTUV-WXYZ2 --file test.h265
  python fake_sender.py --code ... --file test.h265 --show 1 --show-after 3

It prints every MONITORS record the PC sends. With --show it asks the PC once to
move the picture to that monitor. After each MONITORS record the file restarts
from the beginning, the way the Mac sends a key frame then.

Needs: pip install cryptography
"""
import argparse, hashlib, hmac, os, socket, struct, sys, threading, time
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
VIDEO, SHOW, MONITORS = 0x01, 0x02, 0x10
MAX_FROM_PC = 4096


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


def parse_monitors(payload):
    current, count = payload[0], payload[1]
    off, out = 2, []
    for _ in range(count):
        w, h, flags, name_len = struct.unpack_from(">HHBB", payload, off)
        off += 6
        name = payload[off:off + name_len].decode("utf-8")
        off += name_len
        out.append((w, h, flags, name))
    if off != len(payload):
        raise ValueError("trailing bytes in MONITORS")
    return current, out


class Session:
    def __init__(self, conn, mac_key, pc_key):
        self.conn = conn
        self.send_aead, self.recv_aead = AESGCM(mac_key), AESGCM(pc_key)
        self.send_counter = 0
        self.send_lock = threading.Lock()
        self.restart = threading.Event()   # set when the PC sends MONITORS
        self.monitors_seen = 0
        self.closed = False

    def send(self, kind, payload):
        plain = bytes([kind]) + payload
        header = struct.pack(">I", len(plain))
        with self.send_lock:
            nonce = b"\x00" * 4 + struct.pack(">Q", self.send_counter)
            self.send_counter += 1
            self.conn.sendall(header + self.send_aead.encrypt(nonce, plain, header))  # ciphertext || tag

    def reader(self):
        counter = 0
        try:
            while True:
                header = read_full(self.conn, 4)
                (length,) = struct.unpack(">I", header)
                if length < 1 or length > MAX_FROM_PC:
                    print("  PC sent a record of %d bytes, dropping the connection" % length); break
                body = read_full(self.conn, length + 16)
                nonce = b"\x00" * 4 + struct.pack(">Q", counter)
                counter += 1
                plain = self.recv_aead.decrypt(nonce, body, header)
                if plain[0] == MONITORS:
                    current, mons = parse_monitors(plain[1:])
                    self.monitors_seen += 1
                    print("  MONITORS: current = %s" % ("none" if current == 0xFF else current))
                    for i, (w, h, flags, name) in enumerate(mons):
                        print("    %d: %s (%d x %d)%s%s" % (i, name, w, h, " primary" if flags & 1 else "",
                                                             "  <- showing the Mac" if i == current else ""))
                    self.restart.set()
                else:
                    print("  ignored record type 0x%02x from the PC" % plain[0])
                sys.stdout.flush()
        except (EOFError, OSError):
            pass
        except Exception as e:  # authentication failure or a malformed record
            print("  bad record from the PC:", repr(e))
        self.closed = True
        try:
            self.conn.close()
        except OSError:
            pass


def serve_one(conn, key, data, seconds, chunk, show, show_after):
    conn.settimeout(5)
    hello = read_full(conn, 36)
    if hello[:4] != b"SLP2":
        print("  not a ScreenLend v2 client (magic %r), closing" % hello[:4]); return
    nc = hello[4:]
    ns = os.urandom(32)
    conn.sendall(ns + hmac.new(key, b"ScreenLend v2 server" + nc + ns, hashlib.sha256).digest())
    try:
        client_tag = read_full(conn, 32)
    except (EOFError, socket.timeout):
        print("  client hung up after our proof (its pairing code differs)"); return
    if not hmac.compare_digest(client_tag, hmac.new(key, b"ScreenLend v2 client" + nc + ns, hashlib.sha256).digest()):
        print("  client failed authentication"); return
    print("  client authenticated, streaming", flush=True)
    conn.settimeout(None)
    s = Session(conn,
                hkdf32(key, nc + ns, b"ScreenLend v2 mac to pc"),
                hkdf32(key, nc + ns, b"ScreenLend v2 pc to mac"))
    threading.Thread(target=s.reader, daemon=True).start()

    delay = seconds / max(1, len(data) / chunk)
    started = time.time()
    show_sent = show is None
    sent = 0
    off = 0
    while off < len(data) and not s.closed:
        if s.restart.is_set():          # key frame on MONITORS: start the file again
            s.restart.clear()
            off = 0
        if not show_sent and time.time() - started >= show_after:
            print("  sending SHOW %d" % show, flush=True)
            s.send(SHOW, bytes([show]))
            show_sent = True
        s.send(VIDEO, data[off:off + chunk])
        sent += 1
        off += chunk
        time.sleep(delay)
    print("  sent %d video records, got %d MONITORS" % (sent, s.monitors_seen))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--code", required=True)
    ap.add_argument("--file", required=True, help="raw HEVC Annex-B stream")
    ap.add_argument("--bind", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=48100)
    ap.add_argument("--seconds", type=float, default=8, help="pace the file over this long")
    ap.add_argument("--chunk", type=int, default=16384)
    ap.add_argument("--once", action="store_true")
    ap.add_argument("--show", type=int, help="ask the PC once to show the Mac on this monitor index")
    ap.add_argument("--show-after", type=float, default=3, help="seconds into the stream to send --show")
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
            serve_one(conn, key, data, a.seconds, a.chunk, a.show, a.show_after)
        except (OSError, EOFError) as e:
            print("  ended:", e)
        finally:
            try:
                conn.close()
            except OSError:
                pass
        sys.stdout.flush()
        if a.once:
            break


if __name__ == "__main__":
    main()
