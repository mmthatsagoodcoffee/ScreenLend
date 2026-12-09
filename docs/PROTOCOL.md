# ScreenLend wire protocol (v1)

One TCP connection, Mac (server, port 48100) to PC (client). The PC must prove it holds the pairing key before the Mac sends any video, the Mac proves the same to the PC, and every frame is encrypted and authenticated. No certificates, no accounts.

This is a small pre-shared-key protocol built from standard primitives (SHA-256, HMAC, HKDF, AES-256-GCM). It has not had an independent security review.

## Pairing key

The Mac generates a pairing code once: 25 symbols from `ABCDEFGHJKLMNPQRSTUVWXYZ23456789` (125 bits of randomness), shown as `XXXXX-XXXXX-XXXXX-XXXXX-XXXXX`. The user types it into the PC once.

```
K = SHA-256("ScreenLend pairing v1\n" || code)      code = the 25 symbols, upper case, no separators
```

The Mac stores the code in `~/.config/screenlend/pairing.code` (mode 0600). The PC stores it encrypted with DPAPI for the current Windows user.

## Handshake

```
PC  -> Mac   "SLP1" (4 bytes) || Nc (32 random bytes)
Mac -> PC    Ns (32 random bytes) || HMAC-SHA256(K, "ScreenLend v1 server" || Nc || Ns)
PC  -> Mac   HMAC-SHA256(K, "ScreenLend v1 client" || Nc || Ns)
```

- The PC checks the Mac's tag and disconnects if it is wrong ("pairing code doesn't match").
- The Mac checks the PC's tag in constant time and closes the connection if it is wrong. Until then it has sent nothing but `Ns` and its tag, and an already connected viewer is not disturbed.
- Fresh nonces from both sides mean a recorded handshake cannot be replayed.

## Stream

```
Ks = HKDF-SHA256(ikm = K, salt = Nc || Ns, info = "ScreenLend v1 stream", 32 bytes)
```

After the handshake only the Mac sends. Each encoded frame is one record:

```
length (u32, big endian) || ciphertext (length bytes) || tag (16 bytes)
```

- Cipher: AES-256-GCM with key `Ks`.
- Nonce: 4 zero bytes followed by a 64-bit big-endian record counter starting at 0. `Ks` is unique per connection, so nonces never repeat under a key.
- Associated data: the 4 length bytes.
- A record longer than 8 MiB, or one whose tag fails, ends the connection.

The plaintext is raw HEVC Annex-B (4:4:4, no B-frames), one access unit per record, with parameter sets repeated on key frames.

## What it does and does not protect

- Someone on the same network cannot watch the screen, connect as a viewer, or alter frames without the pairing code.
- The pairing code is the whole secret. Anyone who has it and can reach the Mac can view the lent display. Use "New Pairing Code…" on the Mac to revoke it.
- No forward secrecy: someone who records the traffic and later obtains the pairing code can decrypt those recordings.
- Traffic analysis is not hidden: an observer can see that a stream exists and how much data it carries.

## Tests

- `tests/wire_test_server.swift` + `tests/wire_test_client.py`: the real Mac server against an independent Python client, with the right and a wrong code.
- `tests/fake_sender.py`: an independent Python sender for testing the Windows receiver.
- `ScreenLend.exe --self-test`: HKDF (RFC 5869) and AES-256-GCM known-answer tests.
