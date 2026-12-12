using System.Text;

namespace Ryujinx.Graphics.Metal;

public enum PsoKind
{
    /// <summary>A shader library to translate and compile.</summary>
    Shader,

    /// <summary>A render pipeline to build from its state key.</summary>
    RenderPipeline,

    /// <summary>A compute pipeline to build.</summary>
    ComputePipeline,
}

/// <summary>One line of a warm-up manifest.</summary>
public readonly record struct PsoRecord(PsoKind Kind, string Key, string? Detail)
{
    public string ToLine()
    {
        string kind = Kind switch
        {
            PsoKind.Shader => "S",
            PsoKind.RenderPipeline => "R",
            PsoKind.ComputePipeline => "C",
            _ => "?",
        };

        return string.IsNullOrEmpty(Detail) ? $"{kind}\t{Key}" : $"{kind}\t{Key}\t{Detail}";
    }
}

/// <summary>
/// The list of shaders and pipelines to build before the first frame.
///
/// This is nxnative's <c>pso_manifest.tsv</c> (the seed, shipped with the app)
/// and <c>pso_user.tsv</c> (appended on the device when a shader had to be built
/// on the spot, then built ahead of time at the next start).
///
/// The order is the build order: first use. Do not sort it.
///
/// A "premade shader" is this list plus the cache it fills. The game starts,
/// every shader on the list is already a Metal library, and the first frame
/// compiles nothing.
/// </summary>
public sealed class PsoManifest
{
    private readonly List<PsoRecord> _records = new();
    private readonly HashSet<(PsoKind, string)> _seen = new();

    public IReadOnlyList<PsoRecord> Records => _records;

    public int Count => _records.Count;

    /// <summary>Adds a record. A duplicate of the same kind and key is ignored.</summary>
    public bool Add(PsoRecord record)
    {
        if (string.IsNullOrWhiteSpace(record.Key))
        {
            return false;
        }

        if (!_seen.Add((record.Kind, record.Key)))
        {
            return false;
        }

        _records.Add(record);
        return true;
    }

    public int AddRange(IEnumerable<PsoRecord> records)
    {
        int added = 0;
        foreach (PsoRecord record in records)
        {
            if (Add(record))
            {
                added++;
            }
        }
        return added;
    }

    /// <summary>
    /// Reads a manifest. A line it cannot read is skipped, never fatal: a
    /// manifest recorded on one device must not stop another from starting.
    /// </summary>
    public static PsoManifest Parse(string text)
    {
        var manifest = new PsoManifest();

        foreach (string raw in text.Split('\n'))
        {
            string line = raw.TrimEnd('\r');
            if (line.Length == 0 || line[0] == '#')
            {
                continue;
            }

            string[] parts = line.Split('\t');
            if (parts.Length < 2)
            {
                continue;
            }

            PsoKind kind = parts[0] switch
            {
                "S" or "s" => PsoKind.Shader,
                "R" or "r" => PsoKind.RenderPipeline,
                "C" or "c" => PsoKind.ComputePipeline,
                // A header row, as a hand-written manifest often has.
                _ => (PsoKind)(-1),
            };

            if ((int)kind < 0)
            {
                continue;
            }

            manifest.Add(new PsoRecord(kind, parts[1].Trim(), parts.Length > 2 ? parts[2].Trim() : null));
        }

        return manifest;
    }

    public static PsoManifest LoadFile(string path)
    {
        return File.Exists(path) ? Parse(File.ReadAllText(path)) : new PsoManifest();
    }

    public string ToText()
    {
        var builder = new StringBuilder();
        builder.Append("# PeachyEmu shader warm-up manifest. Order is build order.\n");
        builder.Append("# S <shader key> <stage>   R <pipeline key>   C <compute key>\n");
        foreach (PsoRecord record in _records)
        {
            builder.Append(record.ToLine()).Append('\n');
        }
        return builder.ToString();
    }

    public void SaveFile(string path)
    {
        string? folder = Path.GetDirectoryName(path);
        if (!string.IsNullOrEmpty(folder))
        {
            Directory.CreateDirectory(folder);
        }
        File.WriteAllText(path, ToText());
    }

    /// <summary>
    /// Adds a record to the device's own manifest, the one built ahead of time
    /// at the next start.
    /// </summary>
    public static void AppendUserRecord(string path, PsoRecord record)
    {
        PsoManifest existing = LoadFile(path);
        if (existing.Add(record))
        {
            existing.SaveFile(path);
        }
    }
}
