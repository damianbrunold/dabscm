using System.Text;

namespace scheme;

// Unix file modes for entries of a finished ZIP archive. ZipArchive marks
// entries as made by the platform it runs on, so on Windows unzip ignores
// any mode in ExternalAttributes, and it has no way to change that:
// afterwards the central directory records of the named entries are
// rewritten in place as made by Unix (version made by, high byte 3) with the
// mode in the high 16 bits of the external attributes, which is what unzip,
// 7-Zip and Python's zipfile restore on extraction. As the JVM's
// ZipUnixModes.
public static class ZipUnixModes
{
    public static void Apply(Stream s, IReadOnlyDictionary<string, int> modes)
    {
        if (modes.Count == 0) return;
        long len = s.Length;
        // the end of central directory record, at most 64 KiB of comment before the end
        int tailLen = (int) Math.Min(len, 22 + 65535);
        long tailPos = len - tailLen;
        byte[] tail = Read(s, tailPos, tailLen);
        int e = -1;
        for (int i = tailLen - 22; i >= 0; i--)
        {
            if (U32(tail, i) == 0x06054b50u) { e = i; break; }
        }
        if (e < 0) throw new IOException("no end of central directory");
        ulong size = U32(tail, e + 12);
        ulong offset = U32(tail, e + 16);
        if (size == 0xFFFFFFFFu || offset == 0xFFFFFFFFu)
        {
            // zip64: the locator just before, pointing to the zip64 end record
            byte[] loc = Read(s, tailPos + e - 20, 20);
            if (U32(loc, 0) != 0x07064b50u) throw new IOException("no zip64 locator");
            byte[] end = Read(s, (long) U64(loc, 8), 56);
            if (U32(end, 0) != 0x06064b50u) throw new IOException("no zip64 end record");
            size = U64(end, 40);
            offset = U64(end, 48);
        }
        if (size > int.MaxValue) throw new IOException("central directory too large");
        byte[] cd = Read(s, (long) offset, (int) size);
        if (Patch(cd, modes))
        {
            s.Seek((long) offset, SeekOrigin.Begin);
            s.Write(cd, 0, cd.Length);
            s.Flush();
        }
    }

    // set the modes in the central directory records; true if any changed
    static bool Patch(byte[] cd, IReadOnlyDictionary<string, int> modes)
    {
        bool changed = false;
        int p = 0;
        while (p + 46 <= cd.Length && U32(cd, p) == 0x02014b50u)
        {
            int nameLen = U16(cd, p + 28);
            int extraLen = U16(cd, p + 30);
            int commentLen = U16(cd, p + 32);
            string name = Encoding.UTF8.GetString(cd, p + 46, nameLen);
            if (modes.TryGetValue(name, out int mode))
            {
                cd[p + 5] = 3; // made by Unix; the low byte keeps the version
                uint attrs = (uint) (0x8000 | (mode & 0xFFF)) << 16; // a regular file
                cd[p + 38] = (byte) attrs;
                cd[p + 39] = (byte) (attrs >> 8);
                cd[p + 40] = (byte) (attrs >> 16);
                cd[p + 41] = (byte) (attrs >> 24);
                changed = true;
            }
            p += 46 + nameLen + extraLen + commentLen;
        }
        return changed;
    }

    static byte[] Read(Stream s, long pos, int len)
    {
        var b = new byte[len];
        s.Seek(pos, SeekOrigin.Begin);
        s.ReadExactly(b, 0, len);
        return b;
    }

    static int U16(byte[] b, int i) => b[i] | (b[i + 1] << 8);

    static uint U32(byte[] b, int i) => (uint) U16(b, i) | ((uint) U16(b, i + 2) << 16);

    static ulong U64(byte[] b, int i) => U32(b, i) | ((ulong) U32(b, i + 4) << 32);
}
