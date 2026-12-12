using System.Diagnostics;
using System.Runtime.InteropServices;

namespace Ryujinx.Graphics.Metal;

/// <summary>Turns one SPIR-V module into Metal Shading Language.</summary>
public interface IShaderTranslator
{
    bool TryTranslate(ReadOnlySpan<byte> spirv, string label, out string metal, out string reflectionJson, out string error);
}

/// <summary>Turns Metal source into a compiled library the Metal API can load.</summary>
public interface IMetalCompiler
{
    bool TryCompile(string label, string metal, out byte[] library, out string error);
}

/// <summary>
/// SPIRV-Cross through the in-app C shim.
///
/// The shim owns the SPIRV-Cross ABI. C# passes bytes and gets text back, so a
/// change in SPIRV-Cross is one C file to fix, not a hundred P/Invoke signatures.
/// This is the path the phone uses: no subprocess, no compiler on the device.
/// </summary>
public sealed class SpirvCrossLibrary : IShaderTranslator, IDisposable
{
    private const string Library = "peachy_spvc";
    private bool _missing;

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern int peachy_spvc_translate(
        byte[] words,
        nuint wordCount,
        out IntPtr source,
        out IntPtr reflection,
        out IntPtr error);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern void peachy_spvc_free(IntPtr text);

    public bool TryTranslate(
        ReadOnlySpan<byte> spirv,
        string label,
        out string metal,
        out string reflectionJson,
        out string error)
    {
        metal = string.Empty;
        reflectionJson = string.Empty;
        error = string.Empty;

        if (_missing)
        {
            error = "peachy_spvc is not loaded";
            return false;
        }

        if (spirv.Length % 4 != 0)
        {
            error = "SPIR-V length is not a multiple of 4";
            return false;
        }

        try
        {
            int status = peachy_spvc_translate(
                spirv.ToArray(),
                (nuint)(spirv.Length / 4),
                out IntPtr source,
                out IntPtr reflectionJsonPointer,
                out IntPtr errorPointer);

            error = errorPointer == IntPtr.Zero ? string.Empty : Marshal.PtrToStringUTF8(errorPointer) ?? string.Empty;

            if (status != 0)
            {
                return false;
            }

            metal = Marshal.PtrToStringUTF8(source) ?? string.Empty;
            reflectionJson = reflectionJsonPointer == IntPtr.Zero
                ? string.Empty
                : Marshal.PtrToStringUTF8(reflectionJsonPointer) ?? string.Empty;

            return metal.Length > 0;
        }
        catch (DllNotFoundException)
        {
            _missing = true;
            error = "peachy_spvc is not in the app bundle";
            return false;
        }
        catch (EntryPointNotFoundException)
        {
            _missing = true;
            error = "peachy_spvc_translate is missing";
            return false;
        }
    }

    public void Dispose()
    {
        // The context lives inside the shim, one per process.
    }
}

/// <summary>
/// SPIRV-Cross as a program, for a desktop.
///
/// A build machine runs this to fill the cache before the app ships, so the
/// phone starts with every shader premade. nxnative uses the same idea with its
/// in-repo <c>spirv_cross_bin/spirv-cross</c>.
/// </summary>
public sealed class SpirvCrossProcess : IShaderTranslator
{
    private readonly string _binary;

    public SpirvCrossProcess(string binaryPath)
    {
        _binary = binaryPath;
    }

    public bool TryTranslate(
        ReadOnlySpan<byte> spirv,
        string label,
        out string metal,
        out string reflectionJson,
        out string error)
    {
        metal = string.Empty;
        reflectionJson = string.Empty;
        error = string.Empty;

        string folder = Path.Combine(Path.GetTempPath(), "peachy-spvc", Guid.NewGuid().ToString("n"));
        Directory.CreateDirectory(folder);

        try
        {
            string input = Path.Combine(folder, $"{label}.spv");
            string output = Path.Combine(folder, $"{label}.metal");
            string reflection = Path.Combine(folder, $"{label}.json");

            File.WriteAllBytes(input, spirv.ToArray());

            if (!Run(new[] { input, "--msl", "--output", output }, out error))
            {
                return false;
            }

            if (!File.Exists(output))
            {
                error = "spirv-cross wrote no output";
                return false;
            }

            metal = File.ReadAllText(output);

            // Reflection is optional: a missing file must not fail the shader.
            if (File.Exists(reflection))
            {
                reflectionJson = File.ReadAllText(reflection);
            }

            return metal.Length > 0;
        }
        finally
        {
            try { Directory.Delete(folder, recursive: true); } catch (IOException) { }
        }
    }

    private bool Run(IEnumerable<string> arguments, out string error)
    {
        error = string.Empty;

        var startInfo = new ProcessStartInfo(_binary)
        {
            RedirectStandardError = true,
            RedirectStandardOutput = true,
            UseShellExecute = false,
        };

        foreach (string argument in arguments)
        {
            startInfo.ArgumentList.Add(argument);
        }

        using Process? process = Process.Start(startInfo);
        if (process is null)
        {
            error = "could not start spirv-cross";
            return false;
        }

        error = process.StandardError.ReadToEnd();
        process.WaitForExit();
        return process.ExitCode == 0;
    }
}

/// <summary>
/// Metal source to a compiled library, through the in-app Objective-C shim.
///
/// On the phone the shim calls <c>MTLDevice.newLibraryWithSource:</c> and keeps
/// the library in a table, so the pipeline builder looks it up by label. The
/// bytes returned here are the shim's handle, not a separate file format.
/// </summary>
public sealed class MetalDeviceCompiler : IMetalCompiler
{
    private const string Library = "peachy_metal";
    private bool _missing;

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern int peachy_metal_compile(
        [MarshalAs(UnmanagedType.LPUTF8Str)] string label,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string source,
        out IntPtr error);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern int peachy_metal_library_count();

    public bool TryCompile(string label, string metal, out byte[] library, out string error)
    {
        library = Array.Empty<byte>();
        error = string.Empty;

        if (_missing)
        {
            error = "peachy_metal is not loaded";
            return false;
        }

        try
        {
            int status = peachy_metal_compile(label, metal, out IntPtr errorPointer);
            error = errorPointer == IntPtr.Zero ? string.Empty : Marshal.PtrToStringUTF8(errorPointer) ?? string.Empty;

            if (status != 0)
            {
                return false;
            }

            // The shim holds the library; the handle is its index.
            library = BitConverter.GetBytes(peachy_metal_library_count());
            return true;
        }
        catch (DllNotFoundException)
        {
            _missing = true;
            error = "peachy_metal is not in the app bundle";
            return false;
        }
        catch (EntryPointNotFoundException)
        {
            _missing = true;
            error = "peachy_metal_compile is missing";
            return false;
        }
    }
}

/// <summary>
/// A compiler that keeps the source only, for a machine with no Metal.
///
/// The cache then holds <c>.metal</c> and no <c>.metallib</c>, and the device
/// compiles once, at the prewarm, which still happens before the first frame.
/// </summary>
public sealed class SourceOnlyCompiler : IMetalCompiler
{
    public bool TryCompile(string label, string metal, out byte[] library, out string error)
    {
        library = Array.Empty<byte>();
        error = "no Metal compiler on this machine";
        return false;
    }
}
