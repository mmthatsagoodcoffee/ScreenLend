# ScreenLend wire protocol (v2)

One TCP connection, Mac (server, port 48100) to PC (client). The PC must prove it holds the pairing key before the Mac sends any video, the Mac proves the same to the PC, and every record in both directions is encrypted and authenticated. No certificates, no accounts.

This is a small pre-shared-key protocol built from standard primitives (SHA-256, HMAC, HKDF, AES-256-GCM). It has not had an independent security review.

v2 adds a channel back from the PC (its monitor list) and a control record from the Mac ("show on monitor N"). v1 and v2 do not interoperate: each side closes the connection on the other's magic, so both apps must be updated together. Pairing codes carry over.

## Two displays

When the Mac offers two displays, each is an independent connection: the first display on port 48100, the second on port 48101, with the same pairing key and everything below applying to each. The PC opens one connection per monitor it lends. In MONITORS, `current` is the monitor showing that connection's display. The PC ignores a SHOW that names a monitor its other connection is using.

## Pairing key

The Mac generates a pairing code once: 25 symbols from `ABCDEFGHJKLMNPQRSTUVWXYZ23456789` (125 bits of randomness), shown as `XXXXX-XXXXX-XXXXX-XXXXX-XXXXX`. The user types it into the PC once.

```
K = SHA-256("ScreenLend pairing v1\n" || code)      code = the 25 symbols, upper case, no separators
```

The Mac stores the code in `~/.config/screenlend/pairing.code` (mode 0600). The PC stores it encrypted with DPAPI for the current Windows user.

## Handshake

```
PC  -> Mac   "SLP2" (4 bytes) || Nc (32 random bytes)
Mac -> PC    Ns (32 random bytes) || HMAC-SHA256(K, "ScreenLend v2 server" || Nc || Ns)
PC  -> Mac   HMAC-SHA256(K, "ScreenLend v2 client" || Nc || Ns)
```

- The Mac closes the connection without replying if the magic is not `SLP2`.
- The PC checks the Mac's tag and disconnects if it is wrong ("pairing code doesn't match").
- The Mac checks the PC's tag in constant time and closes the connection if it is wrong. Until then it has sent nothing but `Ns` and its tag, and an already connected viewer is not disturbed.
- Fresh nonces from both sides mean a recorded handshake cannot be replayed.
- Each connection is handled on its own thread with a 3 s handshake timeout, so a stalled connection does not delay the next one. At most 8 handshakes are pending at a time.

## Records

One key per direction:

```
Kmac = HKDF-SHA256(ikm = K, salt = Nc || Ns, info = "ScreenLend v2 mac to pc", 32 bytes)
Kpc  = HKDF-SHA256(ikm = K, salt = Nc || Ns, info = "ScreenLend v2 pc to mac", 32 bytes)
```

Both directions use the same framing:

```
length (u32, big endian) || ciphertext (length bytes) || tag (16 bytes)
```

- Cipher: AES-256-GCM, `Kmac` for records from the Mac, `Kpc` for records from the PC.
- Nonce: 4 zero bytes followed by a 64-bit big-endian record counter. Each direction counts from 0. Keys are unique per connection and per direction, so nonces never repeat under a key.
- Associated data: the 4 length bytes.
- Plaintext: `type (1 byte) || payload`.
- A record from the Mac longer than 8 MiB, a record from the PC longer than 4096 bytes, an empty record, or one whose tag fails, ends the connection.
- A record with an unknown type is decrypted and ignored.

| Type | Direction | Payload |
|---|---|---|
| `0x01` VIDEO | Mac to PC | Raw HEVC Annex-B (4:4:4, no B-frames), one access unit, with parameter sets repeated on key frames. |
| `0x02` SHOW | Mac to PC | 1 byte: index into the PC's latest MONITORS list. The PC moves the picture to that monitor. |
| `0x10` MONITORS | PC to Mac | The PC's monitors and which one shows the Mac. |

MONITORS payload:

```
current   u8    index of the monitor showing the Mac now, 0xFF if none
count     u8    1..16
count x:  width u16 BE, height u16 BE, flags u8 (bit 0 = primary), nameLen u8 (0..64), name (UTF-8)
```

- The PC sends MONITORS as its first record and again whenever the list or `current` changes.
- The PC ignores a SHOW whose index is out of range. It may move the picture by reconnecting, or by restarting its player on the same connection and sending MONITORS with the new `current`.
- The Mac sends a key frame at the start of each connection and each time it receives MONITORS, so a restarted player has a frame to start from.

## What it does and does not protect

- Someone on the same network cannot watch the screen, connect as a viewer, alter frames, read the PC's monitor list or move the picture without the pairing code.
- The pairing code is the whole secret. Anyone who has it and can reach the Mac can view the lent display. Use "New Pairing Code…" on the Mac to revoke it.
- No forward secrecy: someone who records the traffic and later obtains the pairing code can decrypt those recordings.
- Traffic analysis is not hidden: an observer can see that a stream exists and how much data it carries.

## Tests

- `tests/wire_test_server.swift` + `tests/wire_test_client.py`: the real Mac server against an independent Python client: video records, the monitor list and SHOW with the right code, then a wrong code and the v1 magic.
- `tests/fake_sender.py`: an independent Python sender for testing the Windows receiver.
- `ScreenLend.exe --self-test`: HKDF (RFC 5869) and AES-256-GCM known-answer tests.
