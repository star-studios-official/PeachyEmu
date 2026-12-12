using System.Collections.Concurrent;
using System.Diagnostics;

namespace Ryujinx.Graphics.Metal;

public enum PrewarmStatus
{
    Built,
    Skipped,
    Failed,
}

public readonly record struct PrewarmProgress(int Done, int Total, string Key, PrewarmStatus Status);

public sealed record PrewarmEntry(string Key, PrewarmStatus Status, string? Error, long Milliseconds);

/// <summary>
/// What a warm-up did. Written to <c>_b_build.json</c> beside the libraries.
/// </summary>
public sealed record PrewarmReport(
    string ChainVersion,
    int Requested,
    int Built,
    int Skipped,
    int Failed,
    long Milliseconds,
    IReadOnlyList<PrewarmEntry> Shaders,
    IReadOnlyList<string> PendingPipelines)
{
    public bool Complete => Failed == 0 && PendingPipelines.Count == 0;

    public IReadOnlyList<string> FailedKeys =>
        Shaders.Where(s => s.Status == PrewarmStatus.Failed).Select(s => s.Key).ToList();
}

/// <summary>
/// Builds every shader the game will need before the first frame.
///
/// This is the answer to "make the shaders premade". The flow is:
///
/// 1. read the seed manifest that ships with the app;
/// 2. read the device manifest, appended whenever a shader was built on the spot;
/// 3. for each shader key, if the cache has a library, do nothing;
/// 4. otherwise translate SPIR-V to Metal, compile it, and store it;
/// 5. report progress, so the app can show "Preparing shaders".
///
/// The game then starts with every shader already a Metal library. Nothing
/// compiles during play, so there is no hitch on the first draw of a new effect.
///
/// Builds run in parallel, one per key, and a failure is recorded once and never
/// retried in the same run. A failed shader does not stop the others.
/// </summary>
public sealed class ShaderPrewarmer
{
    private readonly MetalShaderCache _cache;
    private readonly IShaderTranslator _translator;
    private readonly IMetalCompiler _compiler;
    private readonly int _parallelism;
    private readonly ConcurrentDictionary<string, PrewarmEntry> _built = new(StringComparer.OrdinalIgnoreCase);

    public ShaderPrewarmer(
        MetalShaderCache cache,
        IShaderTranslator translator,
        IMetalCompiler compiler,
        int parallelism = 0)
    {
        _cache = cache;
        _translator = translator;
        _compiler = compiler;
        _parallelism = parallelism > 0 ? parallelism : Math.Max(1, Environment.ProcessorCount - 1);
    }

    /// <summary>
    /// Runs the warm-up. <paramref name="spirvFor"/> supplies the SPIR-V for a
    /// key: on a device it comes from Ryujinx.Graphics.Shader for a guest shader
    /// the manifest names, on a desktop from a dumped shader package.
    /// </summary>
    public PrewarmReport Run(
        IReadOnlyList<PsoRecord> records,
        Func<string, ReadOnlyMemory<byte>?> spirvFor,
        IProgress<PrewarmProgress>? progress = null,
        CancellationToken cancellationToken = default)
    {
        var stopwatch = Stopwatch.StartNew();

        List<string> shaderKeys = records
            .Where(r => r.Kind == PsoKind.Shader)
            .Select(r => r.Key)
            .Distinct(StringComparer.OrdinalIgnoreCase)
            .ToList();

        List<string> pipelineKeys = records
            .Where(r => r.Kind != PsoKind.Shader)
            .Select(r => r.Key)
            .Distinct(StringComparer.OrdinalIgnoreCase)
            .ToList();

        int done = 0;

        var options = new ParallelOptions
        {
            MaxDegreeOfParallelism = _parallelism,
            CancellationToken = cancellationToken,
        };

        Parallel.ForEach(shaderKeys, options, key =>
        {
            PrewarmEntry entry = BuildOnce(key, spirvFor);
            _built[key] = entry;

            int count = Interlocked.Increment(ref done);
            progress?.Report(new PrewarmProgress(count, shaderKeys.Count, key, entry.Status));
        });

        stopwatch.Stop();

        // Report in manifest order, not completion order: the report is compared
        // between runs and must not move.
        List<PrewarmEntry> ordered = new(shaderKeys.Count);
        foreach (string key in shaderKeys)
        {
            ordered.Add(_built.TryGetValue(key, out PrewarmEntry entry)
                ? entry
                : new PrewarmEntry(key, PrewarmStatus.Failed, "not built", 0));
        }

        return new PrewarmReport(
            _cache.ChainVersion,
            shaderKeys.Count,
            ordered.Count(e => e.Status == PrewarmStatus.Built),
            ordered.Count(e => e.Status == PrewarmStatus.Skipped),
            ordered.Count(e => e.Status == PrewarmStatus.Failed),
            stopwatch.ElapsedMilliseconds,
            ordered,
            pipelineKeys);
    }

    private PrewarmEntry BuildOnce(string key, Func<string, ReadOnlyMemory<byte>?> spirvFor)
    {
        var stopwatch = Stopwatch.StartNew();

        if (_cache.IsReady(key))
        {
            stopwatch.Stop();
            return new PrewarmEntry(key, PrewarmStatus.Skipped, null, stopwatch.ElapsedMilliseconds);
        }

        ReadOnlyMemory<byte>? spirv = spirvFor(key);
        if (spirv is null || spirv.Value.Length == 0)
        {
            stopwatch.Stop();
            return new PrewarmEntry(key, PrewarmStatus.Failed, "no SPIR-V for this key", stopwatch.ElapsedMilliseconds);
        }

        if (!_translator.TryTranslate(spirv.Value.Span, key, out string metal, out string reflectionJson, out string translateError))
        {
            stopwatch.Stop();
            return new PrewarmEntry(key, PrewarmStatus.Failed, $"translate: {translateError}", stopwatch.ElapsedMilliseconds);
        }

        ShaderReflection? reflection = null;
        if (reflectionJson.Length > 0)
        {
            try
            {
                reflection = System.Text.Json.JsonSerializer.Deserialize<ShaderReflection>(reflectionJson);
            }
            catch (System.Text.Json.JsonException)
            {
                reflection = null;
            }
        }

        if (!_compiler.TryCompile(key, metal, out byte[] library, out string compileError))
        {
            // Keep the source: the next run, or a device with Metal, compiles it
            // without translating again.
            _cache.SaveSourceOnly(key, metal, reflection);
            stopwatch.Stop();
            return new PrewarmEntry(key, PrewarmStatus.Failed, $"compile: {compileError}", stopwatch.ElapsedMilliseconds);
        }

        _cache.Save(key, metal, library, reflection);
        stopwatch.Stop();
        return new PrewarmEntry(key, PrewarmStatus.Built, null, stopwatch.ElapsedMilliseconds);
    }

    /// <summary>
    /// Records a shader that had to be built on the spot, so the next start
    /// builds it ahead of time. This is the device manifest growing.
    /// </summary>
    public static void RecordLateShader(string userManifestPath, string key, string stage)
    {
        PsoManifest.AppendUserRecord(userManifestPath, new PsoRecord(PsoKind.Shader, key, stage));
    }
}
