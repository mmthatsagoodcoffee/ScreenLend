// ScreenLend wire crypto (see docs/PROTOCOL.md). .NET Framework has no AES-GCM,
// so the cipher comes from Windows CNG (bcrypt.dll); everything else is HMAC-SHA256.
using System;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;

static class Pairing
{
    // 32 symbols, no 0/O/1/I, so a code can be read aloud or retyped.
    public const string Alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
    public const int CodeLength = 25; // 125 bits

    // Strip separators and case; returns null unless it is a well-formed code.
    public static string Normalize(string code)
    {
        if (code == null) return null;
        StringBuilder sb = new StringBuilder();
        foreach (char raw in code)
        {
            char c = char.ToUpperInvariant(raw);
            if (c == '-' || c == ' ' || c == '\t' || c == '\r' || c == '\n') continue;
            if (Alphabet.IndexOf(c) < 0) return null;
            sb.Append(c);
        }
        return sb.Length == CodeLength ? sb.ToString() : null;
    }

    public static string Format(string normalized)
    {
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < normalized.Length; i++)
        {
            if (i > 0 && i % 5 == 0) sb.Append('-');
            sb.Append(normalized[i]);
        }
        return sb.ToString();
    }

    // Long-term key: SHA-256("ScreenLend pairing v1\n" + code)
    public static byte[] KeyFromCode(string normalized)
    {
        using (SHA256 sha = SHA256.Create())
            return sha.ComputeHash(Encoding.ASCII.GetBytes("ScreenLend pairing v1\n" + normalized));
    }
}

static class Kdf
{
    public static byte[] Hmac(byte[] key, params byte[][] parts)
    {
        using (HMACSHA256 h = new HMACSHA256(key))
        {
            foreach (byte[] p in parts) h.TransformBlock(p, 0, p.Length, null, 0);
            h.TransformFinalBlock(new byte[0], 0, 0);
            return h.Hash;
        }
    }

    // HKDF-SHA256 (RFC 5869), one 32-byte output block.
    public static byte[] Hkdf32(byte[] ikm, byte[] salt, byte[] info)
    {
        byte[] prk = Hmac(salt, ikm);
        return Hmac(prk, info, new byte[] { 1 });
    }

    public static bool ConstantTimeEquals(byte[] a, byte[] b)
    {
        if (a == null || b == null || a.Length != b.Length) return false;
        int diff = 0;
        for (int i = 0; i < a.Length; i++) diff |= a[i] ^ b[i];
        return diff == 0;
    }
}

// AES-256-GCM with a fixed key. Not thread-safe; one instance per direction per connection.
sealed class AesGcm256 : IDisposable
{
    [StructLayout(LayoutKind.Sequential)]
    struct AuthInfo
    {
        public int cbSize, dwInfoVersion;
        public IntPtr pbNonce; public int cbNonce;
        public IntPtr pbAuthData; public int cbAuthData;
        public IntPtr pbTag; public int cbTag;
        public IntPtr pbMacContext; public int cbMacContext;
        public int cbAAD; public long cbData; public int dwFlags;
    }

    [DllImport("bcrypt.dll", CharSet = CharSet.Unicode)] static extern uint BCryptOpenAlgorithmProvider(out IntPtr hAlg, string algId, string impl, uint flags);
    [DllImport("bcrypt.dll", CharSet = CharSet.Unicode)] static extern uint BCryptSetProperty(IntPtr hObj, string prop, byte[] input, int cb, uint flags);
    [DllImport("bcrypt.dll")] static extern uint BCryptGenerateSymmetricKey(IntPtr hAlg, out IntPtr hKey, IntPtr keyObj, int cbKeyObj, byte[] secret, int cbSecret, uint flags);
    [DllImport("bcrypt.dll")] static extern uint BCryptDecrypt(IntPtr hKey, byte[] input, int cbInput, ref AuthInfo info, IntPtr iv, int cbIv, byte[] output, int cbOutput, out int result, uint flags);
    [DllImport("bcrypt.dll")] static extern uint BCryptEncrypt(IntPtr hKey, byte[] input, int cbInput, ref AuthInfo info, IntPtr iv, int cbIv, byte[] output, int cbOutput, out int result, uint flags);
    [DllImport("bcrypt.dll")] static extern uint BCryptDestroyKey(IntPtr hKey);
    [DllImport("bcrypt.dll")] static extern uint BCryptCloseAlgorithmProvider(IntPtr hAlg, uint flags);

    public const int NonceSize = 12, TagSize = 16;
    IntPtr hAlg, hKey;
    readonly IntPtr mem; // nonce(12) | aad(16) | tag(16)

    public AesGcm256(byte[] key)
    {
        if (key == null || key.Length != 32) throw new ArgumentException("key must be 32 bytes");
        Check(BCryptOpenAlgorithmProvider(out hAlg, "AES", null, 0), "open");
        byte[] mode = Encoding.Unicode.GetBytes("ChainingModeGCM\0");
        Check(BCryptSetProperty(hAlg, "ChainingMode", mode, mode.Length, 0), "mode");
        Check(BCryptGenerateSymmetricKey(hAlg, out hKey, IntPtr.Zero, 0, key, key.Length, 0), "key");
        mem = Marshal.AllocHGlobal(NonceSize + 16 + TagSize);
    }

    static void Check(uint status, string what)
    {
        if (status != 0) throw new CryptographicException("AES-GCM " + what + " failed: 0x" + status.ToString("X8"));
    }

    AuthInfo Prepare(byte[] nonce, byte[] aad)
    {
        if (nonce.Length != NonceSize || aad.Length > 16) throw new ArgumentException("bad nonce/aad");
        Marshal.Copy(nonce, 0, mem, NonceSize);
        Marshal.Copy(aad, 0, mem + NonceSize, aad.Length);
        AuthInfo info = new AuthInfo();
        info.cbSize = Marshal.SizeOf(typeof(AuthInfo));
        info.dwInfoVersion = 1;
        info.pbNonce = mem; info.cbNonce = NonceSize;
        info.pbAuthData = mem + NonceSize; info.cbAuthData = aad.Length;
        info.pbTag = mem + NonceSize + 16; info.cbTag = TagSize;
        return info;
    }

    // Returns false when the tag does not verify. output must hold `length` bytes.
    public bool Decrypt(byte[] nonce, byte[] aad, byte[] cipher, int length, byte[] tag, byte[] output)
    {
        AuthInfo info = Prepare(nonce, aad);
        Marshal.Copy(tag, 0, info.pbTag, TagSize);
        int written;
        uint st = BCryptDecrypt(hKey, cipher, length, ref info, IntPtr.Zero, 0, output, output.Length, out written, 0);
        if (st == 0xC000A002) return false; // STATUS_AUTH_TAG_MISMATCH
        Check(st, "decrypt");
        return written == length;
    }

    public void Encrypt(byte[] nonce, byte[] aad, byte[] plain, int length, byte[] cipherOut, byte[] tagOut)
    {
        AuthInfo info = Prepare(nonce, aad);
        int written;
        Check(BCryptEncrypt(hKey, plain, length, ref info, IntPtr.Zero, 0, cipherOut, cipherOut.Length, out written, 0), "encrypt");
        Marshal.Copy(info.pbTag, tagOut, 0, TagSize);
    }

    public void Dispose()
    {
        if (hKey != IntPtr.Zero) { BCryptDestroyKey(hKey); hKey = IntPtr.Zero; }
        if (hAlg != IntPtr.Zero) { BCryptCloseAlgorithmProvider(hAlg, 0); hAlg = IntPtr.Zero; }
        Marshal.FreeHGlobal(mem);
    }
}
