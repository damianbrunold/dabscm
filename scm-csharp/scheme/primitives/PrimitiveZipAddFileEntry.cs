using System;
using System.IO;
using System.IO.Compression;

namespace scheme;

public class PrimitiveZipAddFileEntry : Primitive
{
    public override string Name() => "zip-add-file-entry";

    public override string Info() =>
        "Syntax: (zip-add-file-entry zip name path [compress? [mode]])\n" +
        "Library: (scm zip)\n" +
        "Description: Adds the file at path to the ZIP archive zip as the entry named name, reading it in\n" +
        "  pieces, so the file may be larger than memory. The entry is stored uncompressed unless\n" +
        "  compress? is true: images, videos and other compressed formats gain nothing from deflating.\n" +
        "  With mode, an integer such as #o755, the entry is marked as made on Unix with that file mode,\n" +
        "  which unzip and 7-Zip restore on extraction (on any platform the archive is written on);\n" +
        "  without it no mode is set (an entry made by MS-DOS; .NET on Unix gives it 0644).\n" +
        "Example:\n" +
        "  (zip-add-file-entry zip \"assets/video.mp4\" \"/var/lib/app/video.mp4\")\n" +
        "  (zip-add-file-entry zip \"app/run\" \"build/run\" #t #o755)";

    public override object Apply(SourcePos? pos, object[] arguments)
    {
        CheckArgs(pos, arguments, 3, 5);
        try
        {
            ZipOutput output = (ZipOutput) Value.AsNativeValue(arguments[0]).value;
            string name = new(Value.AsString(arguments[1]));
            string path = new(Value.AsString(arguments[2]));
            bool compress = arguments.Length > 3 && arguments[3] != Value.F;
            int? mode = null;
            if (arguments.Length > 4 && arguments[4] != Value.F)
            {
                int m = IntegerMath.ToInt(arguments[4]);
                if (m < 0 || m > 0xFFF)
                    throw new SchemeError(pos, Name() + ": mode out of range: ~s", arguments[4]);
                mode = m;
            }
            output.FinishEntry();
            var entry = output.zip!.CreateEntry(name,
                compress ? CompressionLevel.Optimal : CompressionLevel.NoCompression);
            var modified = new DateTimeOffset(File.GetLastWriteTimeUtc(path));
            var zipEpoch = new DateTimeOffset(1980, 1, 1, 0, 0, 0, TimeSpan.Zero);
            entry.LastWriteTime = modified < zipEpoch ? zipEpoch : modified;
            using (var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read))
            using (var stream = entry.Open())
            {
                file.CopyTo(stream, 65536);
            }
            if (mode is int md) output.modes[name] = md;
            return new Values();
        }
        catch (Exception e) when (e is not SchemeError)
        {
            throw new SchemeError(pos, Name() + " failed, ~s", e.Message);
        }
    }
}
