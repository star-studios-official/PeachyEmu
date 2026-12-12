using System.Security.Cryptography;
using System.Text;

namespace Ryujinx.Graphics.Metal;

/// <summary>
/// The identity of one guest shader.
///
/// The key is nxnative's: the first 16 hexadecimal digits of the SHA-256 of the
/// shader's control section followed by its code area. Two shaders with the same
/// control section but different code get different keys, which matters: many
/// first-party shaders share a control section.
///
/// The same key is computed at build time and at run time, so a library built on
/// a desktop is found on the phone without a lookup table.
/// </summary>
public static class ShaderKey
{
    /// <summary>The control section is at most this long.</summary>
    public const int MaxControlSectionSize = 0x880;

    /// <summary>16 hexadecimal digits, lowercase.</summary>
    public const int Length = 16;

    /// <summary>
    /// Hashes the control section and the code area together.
    /// </summary>
    public static string Compute(ReadOnlySpan<byte> controlSection, ReadOnlySpan<byte> code)
    {
        using var sha = SHA256.Create();

        byte[] buffer = new byte[controlSection.Length + code.Length];
        controlSection.CopyTo(buffer);
        code.CopyTo(buffer.AsSpan(controlSection.Length));

        byte[] hash = sha.ComputeHash(buffer);
        return Convert.ToHexString(hash)[..Length].ToLowerInvariant();
    }

    /// <summary>
    /// Splits a guest shader blob into its control section and its code area.
    ///
    /// The control section is 0x880 bytes, unless the length word at +0x20 says
    /// otherwise. SDK 10 ships 0x850-byte sections, and using 0x880 for those
    /// would mix code bytes into the key.
    /// </summary>
    public static (ReadOnlyMemory<byte> Control, ReadOnlyMemory<byte> Code) Split(ReadOnlyMemory<byte> shader)
    {
        if (shader.Length < 4)
        {
            return (shader, ReadOnlyMemory<byte>.Empty);
        }

        int declared = BitConverter.ToInt32(shader.Span[0x20..0x24]);

        int size = MaxControlSectionSize;
        if (declared > 0 && declared < shader.Length)
        {
            size = Math.Min(declared, MaxControlSectionSize);
        }

        size = Math.Min(size, shader.Length);
        return (shader[..size], shader[size..]);
    }

    /// <summary>Key of a whole guest shader blob.</summary>
    public static string FromShader(ReadOnlyMemory<byte> shader)
    {
        var (control, code) = Split(shader);
        return Compute(control.Span, code.Span);
    }

    /// <summary>
    /// The translation chain version, written as 12 hexadecimal digits.
    ///
    /// Cached libraries live in <c>b-&lt;version&gt;/</c>. Change one file in the
    /// chain and every library is stale, so the version is part of the path and
    /// a stale folder is never read by accident.
    /// </summary>
    public static string ChainVersion(IEnumerable<string> inputs)
    {
        using var sha = SHA256.Create();
        using var stream = new MemoryStream();

        foreach (string input in inputs.OrderBy(x => x, StringComparer.Ordinal))
        {
            byte[] bytes = Encoding.UTF8.GetBytes(input);
            stream.Write(bytes, 0, bytes.Length);
            stream.WriteByte(0);
        }

        stream.Position = 0;
        return Convert.ToHexString(sha.ComputeHash(stream))[..12].ToLowerInvariant();
    }
}
