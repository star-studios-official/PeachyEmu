using System.Text;
using Ryujinx.Graphics.Metal;

// Checks for the shader half of the Metal backend. Runs on any machine with the
// .NET SDK: no Metal device, no Apple SDK, no game.

int failures = 0;

void Check(string name, bool ok)
{
    Console.WriteLine($"{(ok ? "ok  " : "FAIL")} {name}");
    if (!ok)
    {
        failures++;
    }
}

// ---------------------------------------------------------------- shader keys

byte[] control = new byte[ShaderKey.MaxControlSectionSize];
byte[] code = new byte[128];
control[0] = 0x42;
code[0] = 0x7f;

string key = ShaderKey.Compute(control, code);
string again = ShaderKey.Compute(control, code);

Check("key is 16 hex digits", key.Length == 16 && key.All(Uri.IsHexDigit));
Check("same shader gives the same key", key == again);

code[0] = 0x80;
string otherCode = ShaderKey.Compute(control, code);
Check("same control, other code gives another key", otherCode != key);

code[0] = 0x7f;
control[1] = 1;
Check("other control gives another key", ShaderKey.Compute(control, code) != key);

// nxnative splits 0x880 by default, or the length word at +0x20 when shorter.
byte[] blob = new byte[0x900];
BitConverter.GetBytes(0x850).CopyTo(blob, 0x20);
var (splitControl, splitCode) = ShaderKey.Split(blob);
Check("declared 0x850 control section is respected", splitControl.Length == 0x850);
Check("the rest is code", splitCode.Length == blob.Length - 0x850);

byte[] plain = new byte[0x900];
var (plainControl, plainCode) = ShaderKey.Split(plain);
Check("no length word means 0x880", plainControl.Length == 0x880);
Check("plain code follows the control section", plainCode.Length == 0x80);

string chainA = ShaderKey.ChainVersion(new[] { "spirv-cross", "msl 2.1", "ryujinx translate" });
string chainB = ShaderKey.ChainVersion(new[] { "ryujinx translate", "spirv-cross", "msl 2.1" });
string chainC = ShaderKey.ChainVersion(new[] { "spirv-cross", "msl 2.0", "ryujinx translate" });
Check("chain version ignores input order", chainA == chainB);
Check("chain version changes with an input", chainA != chainC);
Check("chain version is 12 hex digits", chainA.Length == 12);

// ------------------------------------------------------------------- manifest

string manifestText = string.Join("\n", new[]
{
    "# recorded on a phone",
    "kind\tkey\tdetail",
    "S\taaa\tvertex",
    "S\tbbb\tfragment",
    "S\taaa\tfragment",      // duplicate key: dropped, order kept
    "R\tpso-1",
    "C\tcmp-1",
    "X\tignored",
    "S",
    "",
});

PsoManifest manifest = PsoManifest.Parse(manifestText);
Check("manifest drops duplicates and bad lines", manifest.Count == 4);
Check("manifest keeps order", manifest.Records[0].Key == "aaa" && manifest.Records[1].Key == "bbb");
Check("manifest reads pipelines", manifest.Records[2].Kind == PsoKind.RenderPipeline);
Check("manifest reads compute", manifest.Records[3].Kind == PsoKind.ComputePipeline);

string roundTrip = PsoManifest.Parse(manifest.ToText()).Count.ToString();
Check("manifest survives a round trip", roundTrip == "4");

// ---------------------------------------------------------------------- cache

string root = Path.Combine(Path.GetTempPath(), "peachy-metal-check", Guid.NewGuid().ToString("n"));
var cache = new MetalShaderCache(root, chainA);

Check("chain folder is named b-<version>", cache.Directory.EndsWith($"b-{chainA}"));
Check("a fresh cache is empty", cache.Keys().Count == 0);
Check("a fresh cache is not ready", !cache.IsReady("aaa"));

cache.Save("aaa", "// metal aaa", new byte[] { 1, 2, 3 }, ShaderReflection.Empty("aaa", "vertex"));
Check("saved shader is ready", cache.IsReady("aaa"));
Check("library reads back", cache.TryReadLibrary("aaa") is { Length: 3 });
Check("reflection reads back", cache.TryReadReflection("aaa")?.Stage == "vertex");
Check("keys lists the shader", cache.Keys().SequenceEqual(new[] { "aaa" }));

var otherChain = new MetalShaderCache(root, chainC);
Check("another chain version sees nothing", !otherChain.IsReady("aaa"));

// -------------------------------------------------------------------- prewarm

byte[] Spirv(string name) => Encoding.UTF8.GetBytes(name.PadRight(16, '\0'));

var translator = new FakeTranslator { Fails = { "bad" } };
var compiler = new FakeCompiler();

var prewarmCache = new MetalShaderCache(Path.Combine(root, "prewarm"), chainA);
prewarmCache.Save("ready", "// already here", new byte[] { 9 }, null);

var prewarmManifest = new PsoManifest();
prewarmManifest.Add(new PsoRecord(PsoKind.Shader, "ready", "vertex"));
prewarmManifest.Add(new PsoRecord(PsoKind.Shader, "good1", "vertex"));
prewarmManifest.Add(new PsoRecord(PsoKind.Shader, "good2", "fragment"));
prewarmManifest.Add(new PsoRecord(PsoKind.Shader, "bad", "fragment"));
prewarmManifest.Add(new PsoRecord(PsoKind.RenderPipeline, "pso-1", null));

var prewarmer = new ShaderPrewarmer(prewarmCache, translator, compiler, parallelism: 4);
var progress = new DirectProgress();

PrewarmReport report = prewarmer.Run(
    prewarmManifest.Records,
    k => k == "missing" ? null : Spirv(k),
    progress);

Check("prewarm asked for every distinct shader", report.Requested == 4);
Check("prewarm built the two new shaders", report.Built == 2);
Check("prewarm skipped the cached one", report.Skipped == 1);
Check("prewarm recorded one failure", report.Failed == 1);
Check("the failure names its key", report.FailedKeys.SequenceEqual(new[] { "bad" }));
Check("the failure says why", report.Shaders.First(s => s.Key == "bad").Error?.StartsWith("translate:") == true);
Check("report keeps manifest order", report.Shaders.Select(s => s.Key).SequenceEqual(new[] { "ready", "good1", "good2", "bad" }));
Check("pipelines are listed for later", report.PendingPipelines.SequenceEqual(new[] { "pso-1" }));
Check("progress reached the total", progress.Items.Count == 4);
// The cached shader needs no translation, so three keys reach the translator.
Check("every uncached key was translated once", translator.Calls == 3);
Check("the failed shader kept its compile attempt out of the cache", !prewarmCache.IsReady("bad"));

prewarmCache.WriteBuildReport(report);
Check("build report written", File.Exists(Path.Combine(prewarmCache.Directory, "_b_build.json")));

var second = new ShaderPrewarmer(prewarmCache, translator, compiler, parallelism: 4)
    .Run(prewarmManifest.Records, k => k == "missing" ? null : Spirv(k));

Check("second start builds nothing", second.Built == 0);
Check("second start skips the three it has", second.Skipped == 3);

// A late shader is recorded, and the next start builds it ahead of time.
string userManifest = Path.Combine(root, "pso_user.tsv");
ShaderPrewarmer.RecordLateShader(userManifest, "late-one", "compute");
ShaderPrewarmer.RecordLateShader(userManifest, "late-one", "compute");

PsoManifest user = PsoManifest.LoadFile(userManifest);
Check("a late shader is recorded once", user.Count == 1);
Check("the late shader is a shader", user.Records[0].Kind == PsoKind.Shader);

// --------------------------------------------------------- failure behaviour

var noSpirv = new ShaderPrewarmer(cache, translator, compiler)
    .Run(new[] { new PsoRecord(PsoKind.Shader, "nowhere", "vertex") }, _ => null);

Check("a shader with no SPIR-V fails alone", noSpirv.Failed == 1 && noSpirv.Built == 0);

// --------------------------------------------------------------- draw encoder

MetalColorTarget Target(ulong handle) =>
    new(handle, MetalPixelFormat.Bgra8Unorm, Load: false, RgbaColor.Black);

bool Throws<T>(Action action, string fragment) where T : Exception
{
    try
    {
        action();
        return false;
    }
    catch (T error)
    {
        return error.Message.Contains(fragment, StringComparison.OrdinalIgnoreCase);
    }
    catch
    {
        return false;
    }
}

var encoder = new MetalEncoder();
encoder.SetRenderTargets(new[] { Target(1) }, null, 1920, 1080);
encoder.SetPipeline("pso-A");
encoder.SetViewport(new MetalViewport(0, 0, 3840, 2160, 0, 1));
encoder.SetScissor(new MetalRect(-10, -10, 5000, 5000));
encoder.Draw(3);

Check("a draw opens one pass", encoder.Ops.OfType<BeginPassOp>().Count() == 1);
Check("the pass names the attachment", encoder.Ops[0] is BeginPassOp { Colors.Count: 1 } first && first.Colors[0].Handle == 1);
Check("the pipeline is set inside the pass", encoder.Ops[1] is SetPipelineOp { Key: "pso-A" });
Check("the viewport is clamped to the pass", encoder.Ops.OfType<SetViewportOp>().Single().Viewport.Width == 1920);
Check("the scissor is clipped to the pass", encoder.Ops.OfType<SetScissorOp>().Single().Rect == new MetalRect(0, 0, 1920, 1080));
Check("the draw is last", encoder.Ops[^1] is DrawOp { VertexCount: 3 });
Check("the pass holds five commands", encoder.Ops.Count == 5);

encoder.Draw(3);
Check("a second draw reuses the pass", encoder.Ops.OfType<BeginPassOp>().Count() == 1);
Check("a second draw sets no pipeline again", encoder.Ops.OfType<SetPipelineOp>().Count() == 1);
Check("a second draw sets no viewport again", encoder.Ops.OfType<SetViewportOp>().Count() == 1);

encoder.SetPipeline("pso-B");
encoder.Draw(3);
Check("a new pipeline is set inside the same pass", encoder.Ops.OfType<SetPipelineOp>().Count() == 2);
Check("only one pass is opened", encoder.Ops.OfType<BeginPassOp>().Count() == 1);

encoder.EndPass();
Check("a pass closes", encoder.Ops[^1] is EndPassOp);
Check("no pass stays open", !encoder.IsPassOpen);

// A caller mistake is an error, not a silent no-op.
var strict = new MetalEncoder();
strict.SetRenderTargets(new[] { Target(2) }, null, 64, 64);
Check("a draw without a pipeline throws", Throws<InvalidOperationException>(() => strict.Draw(3), "pipeline"));

strict.SetPipeline("p");
Check("an indexed draw without an index buffer throws", Throws<InvalidOperationException>(() => strict.DrawIndexed(3), "index buffer"));

var noSize = new MetalEncoder();
noSize.SetRenderTargets(new[] { Target(3) });
noSize.SetPipeline("p");
Check("a draw without a pass size throws", Throws<InvalidOperationException>(() => noSize.Draw(3), "pass size"));

// An indexed draw binds the index buffer inside the pass, once.
var indexed = new MetalEncoder();
indexed.SetRenderTargets(new[] { Target(4) }, null, 64, 64);
indexed.SetPipeline("p");
indexed.SetIndexBuffer(7, 16, wide: true);
indexed.DrawIndexed(6);
indexed.DrawIndexed(6);

List<MetalOp> indexedOps = indexed.Ops.ToList();
int firstIndexOp = indexedOps.FindIndex(op => op is SetIndexBufferOp);
int firstDrawOp = indexedOps.FindIndex(op => op is DrawIndexedOp);

Check("the index buffer is set before the draw", firstIndexOp >= 0 && firstIndexOp < firstDrawOp);
Check("the index buffer keeps its handle and width", indexedOps[firstIndexOp] is SetIndexBufferOp { Handle: 7, Wide: true });
Check("the index buffer is set once", indexed.Ops.OfType<SetIndexBufferOp>().Count() == 1);
Check("two indexed draws are recorded", indexed.Ops.OfType<DrawIndexedOp>().Count() == 2);
Check("the indexed draw keeps its count", indexed.Ops[^1] is DrawIndexedOp { IndexCount: 6 });

// A clear is a load action on the pass that follows it.
var clear = new MetalEncoder();
clear.SetRenderTargets(new[] { new MetalColorTarget(5, MetalPixelFormat.Bgra8Unorm, Load: true, RgbaColor.Black) }, null, 100, 100);
clear.ClearColor(0, new RgbaColor(1, 0, 0, 1));
clear.SetPipeline("p");
clear.Draw(3);

BeginPassOp clearedPass = clear.Ops.OfType<BeginPassOp>().Last();
Check("a clear turns the load into a clear", !clearedPass.Colors[0].Load);
Check("the clear value reaches the pass", clearedPass.Colors[0].ClearColor == new RgbaColor(1, 0, 0, 1));
Check("a clear is recorded once", clear.Ops.OfType<ClearColorOp>().Count() == 1);
Check("a clear outside the target range throws", Throws<ArgumentOutOfRangeException>(() => clear.ClearColor(4, RgbaColor.Black), "colour attachment"));

// Argument buffers go out in stage order, once per pass.
var arguments = new MetalEncoder();
arguments.SetRenderTargets(new[] { Target(6) }, null, 8, 8);
arguments.SetPipeline("p");
arguments.SetArgumentBuffer(1, 100, 0);
arguments.SetArgumentBuffer(0, 200, 32);
arguments.Draw(3);
arguments.Draw(3);

Check("argument buffers are set in stage order", arguments.Ops.OfType<SetArgumentBufferOp>().Select(a => a.Stage).SequenceEqual(new[] { 0, 1 }));
Check("argument buffers are set once per pass", arguments.Ops.OfType<SetArgumentBufferOp>().Count() == 2);

// Present ends the pass first.
var presentation = new MetalEncoder();
presentation.SetRenderTargets(new[] { Target(7) }, null, 10, 10);
presentation.SetPipeline("p");
presentation.Draw(3);
presentation.Present(7, 10, 10);

Check("present closes the pass first", presentation.Ops[^2] is EndPassOp && presentation.Ops[^1] is PresentOp);

// A dispatch is its own encoder, so the render pass ends first.
var dispatch = new MetalEncoder();
dispatch.SetPipeline("compute-A");
dispatch.Dispatch(4, 1, 1);
Check("a dispatch is recorded", dispatch.Ops[^1] is DispatchOp { Pipeline: "compute-A", GroupsX: 4 });
Check("a dispatch without a pipeline throws", Throws<InvalidOperationException>(() => new MetalEncoder().Dispatch(1, 1, 1), "compute pipeline"));

// Take hands over the list and leaves the encoder empty.
MetalOp[] taken = encoder.Take();
Check("take returns the commands", taken.Length > 0);
Check("take empties the encoder", encoder.Ops.Count == 0);

// ------------------------------------------------------------------ replay

var replayEncoder = new MetalEncoder();
replayEncoder.SetRenderTargets(new[] { Target(9) }, null, 320, 240);
replayEncoder.SetPipeline("pso-R");
replayEncoder.SetViewport(new MetalViewport(0, 0, 320, 240, 0, 1));
replayEncoder.SetIndexBuffer(11, 0, wide: false);
replayEncoder.DrawIndexed(9);
replayEncoder.Present(9, 320, 240);

var recording = new RecordingMetalBackend();
MetalReplay.Run(replayEncoder.Take(), recording);

Check("replay opens the pass first", recording.Calls[0] == "begin:320x240:1c:no-depth");
Check("replay sets the pipeline", recording.Calls.Contains("pipeline:pso-R"));
Check("replay sets the viewport", recording.Calls.Contains("viewport:320x240"));
Check("replay sets the index buffer as 16-bit", recording.Calls.Contains("index:11+0:u16"));
Check("replay records the indexed draw", recording.Calls.Contains("draw-indexed:9:1:0:0:0"));
Check("replay closes the pass", recording.Calls.Contains("end"));
Check("replay presents last", recording.Calls[^1] == "present:9:320x240");

// The replay refuses a list that breaks the rules, instead of guessing.
Check(
    "replay refuses a draw outside a pass",
    Throws<InvalidOperationException>(
        () => MetalReplay.Run(new MetalOp[] { new DrawOp(3, 1, 0, 0) }, new RecordingMetalBackend()),
        "open pass"));

Check(
    "replay refuses a list that ends inside a pass",
    Throws<InvalidOperationException>(
        () => MetalReplay.Run(new MetalOp[] { new BeginPassOp(4, 4, new[] { Target(1) }, null) }, new RecordingMetalBackend()),
        "ends inside a pass"));

Check(
    "replay refuses a dispatch inside a pass",
    Throws<InvalidOperationException>(
        () => MetalReplay.Run(
            new MetalOp[]
            {
                new BeginPassOp(4, 4, new[] { Target(1) }, null),
                new DispatchOp("c", 1, 1, 1),
                new EndPassOp(),
            },
            new RecordingMetalBackend()),
        "own encoder"));

var dispatchReplay = new RecordingMetalBackend();
MetalReplay.Run(new MetalOp[] { new DispatchOp("c", 8, 1, 1) }, dispatchReplay);
Check("replay dispatches without a pass", dispatchReplay.Calls.SequenceEqual(new[] { "dispatch:c:8x1x1" }));

var presentReplay = new RecordingMetalBackend();
MetalReplay.Run(new MetalOp[] { new PresentOp(5, 8, 8) }, presentReplay);
Check("replay presents without a pass", presentReplay.Calls.SequenceEqual(new[] { "present:5:8x8" }));

Console.WriteLine();
Console.WriteLine(failures == 0
    ? "all checks passed"
    : $"{failures} check(s) failed");

return failures == 0 ? 0 : 1;

/// <summary>Records progress at once, without a thread hop.</summary>
sealed class DirectProgress : IProgress<PrewarmProgress>
{
    public List<PrewarmProgress> Items { get; } = new();

    public void Report(PrewarmProgress value)
    {
        lock (Items)
        {
            Items.Add(value);
        }
    }
}

sealed class FakeTranslator : IShaderTranslator
{
    private int _calls;

    public HashSet<string> Fails { get; } = new(StringComparer.Ordinal);

    /// <summary>Prewarm runs in parallel, so count without losing updates.</summary>
    public int Calls => Volatile.Read(ref _calls);

    public bool TryTranslate(ReadOnlySpan<byte> spirv, string label, out string metal, out string reflectionJson, out string error)
    {
        Interlocked.Increment(ref _calls);
        metal = string.Empty;
        reflectionJson = string.Empty;
        error = string.Empty;

        if (Fails.Contains(label))
        {
            error = "guest shader uses an unsupported instruction";
            return false;
        }

        metal = $"// MSL for {label}";
        reflectionJson = $$"""{"Key":"{{label}}","Stage":"vertex","EntryPoint":null,"TextureSlots":[0],"SamplerSlots":[0],"BufferSlots":[0]}""";
        return true;
    }
}

sealed class FakeCompiler : IMetalCompiler
{
    public bool TryCompile(string label, string metal, out byte[] library, out string error)
    {
        library = Encoding.UTF8.GetBytes(metal);
        error = string.Empty;
        return true;
    }
}
