using System.Text.Json;

namespace Ryujinx.Graphics.Metal;

/// <summary>The reflection the replay layer needs for one shader.</summary>
public sealed record ShaderReflection(
    string Key,
    string Stage,
    string? EntryPoint,
    int[] TextureSlots,
    int[] SamplerSlots,
    int[] BufferSlots)
{
    public static ShaderReflection Empty(string key, string stage) =>
        new(key, stage, null, Array.Empty<int>(), Array.Empty<int>(), Array.Empty<int>());
}

/// <summary>
/// The on-disk shader cache.
///
/// Layout, the same shape as nxnative's:
/// <code>
///   &lt;root&gt;/b-&lt;chain&gt;/&lt;key&gt;_b.metal      the Metal source, for reading
///   &lt;root&gt;/b-&lt;chain&gt;/&lt;key&gt;_b.metallib   the compiled library, made on a desktop
///   &lt;root&gt;/b-&lt;chain&gt;/&lt;key&gt;_b.json       the reflection
///   &lt;root&gt;/b-&lt;chain&gt;/_b_build.json      what this run built, and what failed
/// </code>
/// The chain version is in the path, so a library built by another version of the
/// translator is never loaded by mistake.
/// </summary>
public sealed class MetalShaderCache
{
    private static readonly JsonSerializerOptions JsonOptions = new() { WriteIndented = true };

    private readonly string _root;
    private readonly string _chain;

    public MetalShaderCache(string rootDirectory, string chainVersion)
    {
        _root = rootDirectory;
        _chain = chainVersion;
        System.IO.Directory.CreateDirectory(Directory);
    }

    /// <summary>The folder for this chain version.</summary>
    public string Directory => Path.Combine(_root, $"b-{_chain}");

    public string ChainVersion => _chain;

    public string MetalPath(string key) => Path.Combine(Directory, $"{key}_b.metal");

    public string LibraryPath(string key) => Path.Combine(Directory, $"{key}_b.metallib");

    public string ReflectionPath(string key) => Path.Combine(Directory, $"{key}_b.json");

    /// <summary>True when this key needs no work at all.</summary>
    public bool IsReady(string key) =>
        File.Exists(MetalPath(key)) && File.Exists(LibraryPath(key));

    /// <summary>Reads a compiled library, or null.</summary>
    public byte[]? TryReadLibrary(string key)
    {
        string path = LibraryPath(key);
        return File.Exists(path) ? File.ReadAllBytes(path) : null;
    }

    public ShaderReflection? TryReadReflection(string key)
    {
        string path = ReflectionPath(key);
        if (!File.Exists(path))
        {
            return null;
        }

        try
        {
            return JsonSerializer.Deserialize<ShaderReflection>(File.ReadAllText(path));
        }
        catch (JsonException)
        {
            return null;
        }
    }

    /// <summary>
    /// Stores one shader. The source is written first, so a crash leaves a
    /// readable file that the next run replaces.
    /// </summary>
    public void Save(string key, string metal, byte[] library, ShaderReflection? reflection)
    {
        File.WriteAllText(MetalPath(key), metal);
        File.WriteAllBytes(LibraryPath(key), library);

        if (reflection is not null)
        {
            File.WriteAllText(ReflectionPath(key), JsonSerializer.Serialize(reflection, JsonOptions));
        }
    }

    /// <summary>Keeps the source and the reflection when the compile failed.</summary>
    public void SaveSourceOnly(string key, string metal, ShaderReflection? reflection)
    {
        File.WriteAllText(MetalPath(key), metal);
        if (reflection is not null)
        {
            File.WriteAllText(ReflectionPath(key), JsonSerializer.Serialize(reflection, JsonOptions));
        }
    }

    /// <summary>Every key this folder holds a library for.</summary>
    public IReadOnlyList<string> Keys()
    {
        if (!System.IO.Directory.Exists(Directory))
        {
            return Array.Empty<string>();
        }

        return System.IO.Directory
            .EnumerateFiles(Directory, "*_b.metallib")
            .Select(path => Path.GetFileName(path).Replace("_b.metallib", string.Empty))
            .OrderBy(key => key, StringComparer.Ordinal)
            .ToList();
    }

    /// <summary>Called before the game starts, once the prewarm has run.</summary>
    public void WriteBuildReport(PrewarmReport report)
    {
        File.WriteAllText(
            Path.Combine(Directory, "_b_build.json"),
            JsonSerializer.Serialize(report, JsonOptions));
    }
}
