using System.IO.Compression;

namespace scheme;

public class ZipOutput : IDisposable
{
    public ZipArchive? zip;
    public Stream? bin_strm;
    public StreamWriter? text_strm;
    public MemoryStream? mem_strm;   // non-null for in-memory (bytevector) zips
    public string? path;             // the archive's file, null for bytevector zips
    // the Unix modes of entries (zip-add-file-entry's mode), set on Close
    public readonly Dictionary<string, int> modes = new();
    // the port of the binary entry being written: it buffers in front of
    // bin_strm
    public BinaryOutputStream? bin_port;

    // Before the next entry or the end of the zip: the entry port's
    // buffered output goes into its entry (it was lost unless flushed),
    // then the entry's stream is closed
    public void FinishEntry()
    {
        bin_port?.Flush();
        bin_port = null;
        text_strm?.Dispose();
        bin_strm?.Dispose();
        text_strm = null;
        bin_strm = null;
    }

    // Finish the archive, then give the entries their Unix modes
    public void Close()
    {
        FinishEntry();
        Dispose();
        if (modes.Count == 0) return;
        if (mem_strm != null)
            ZipUnixModes.Apply(mem_strm, modes);
        else if (path != null)
        {
            using var f = new FileStream(path, FileMode.Open, FileAccess.ReadWrite);
            ZipUnixModes.Apply(f, modes);
        }
        modes.Clear();
    }

    public void Dispose()
    {
        this.bin_strm?.Dispose();
        this.text_strm?.Dispose();
	    this.zip?.Dispose();
        // Do NOT dispose mem_strm here — needed for GetBytes() after zip is closed
    }

}
