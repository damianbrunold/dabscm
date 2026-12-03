package scheme;

import java.io.IOException;
import java.io.RandomAccessFile;
import java.nio.charset.StandardCharsets;
import java.util.Map;

// Unix file modes for entries of a finished ZIP archive. ZipOutputStream
// writes every entry as made by MS-DOS with no external attributes, and has
// no way to set them: afterwards the central directory records of the named
// entries are rewritten in place as made by Unix (version made by, high byte
// 3) with the mode in the high 16 bits of the external attributes, which is
// what unzip, 7-Zip and Python's zipfile restore on extraction.
public final class ZipUnixModes {
    private ZipUnixModes() {}

    // the archive's bytes, read and written at offsets
    interface Store {
        long length() throws IOException;
        byte[] read(long pos, int len) throws IOException;
        void write(long pos, byte[] bytes) throws IOException;
    }

    public static void apply(RandomAccessFile f, Map<String, Integer> modes) throws IOException {
        apply(new Store() {
            public long length() throws IOException { return f.length(); }
            public byte[] read(long pos, int len) throws IOException {
                byte[] b = new byte[len];
                f.seek(pos);
                f.readFully(b);
                return b;
            }
            public void write(long pos, byte[] bytes) throws IOException {
                f.seek(pos);
                f.write(bytes);
            }
        }, modes);
    }

    public static void apply(byte[] zip, Map<String, Integer> modes) throws IOException {
        apply(new Store() {
            public long length() { return zip.length; }
            public byte[] read(long pos, int len) throws IOException {
                if (pos < 0 || pos + len > zip.length) throw new IOException("truncated zip");
                byte[] b = new byte[len];
                System.arraycopy(zip, (int) pos, b, 0, len);
                return b;
            }
            public void write(long pos, byte[] bytes) {
                System.arraycopy(bytes, 0, zip, (int) pos, bytes.length);
            }
        }, modes);
    }

    static void apply(Store s, Map<String, Integer> modes) throws IOException {
        if (modes.isEmpty()) return;
        long len = s.length();
        // the end of central directory record, at most 64 KiB of comment before the end
        int tailLen = (int) Math.min(len, 22 + 65535);
        long tailPos = len - tailLen;
        byte[] tail = s.read(tailPos, tailLen);
        int e = -1;
        for (int i = tailLen - 22; i >= 0; i--) {
            if (u32(tail, i) == 0x06054b50L) { e = i; break; }
        }
        if (e < 0) throw new IOException("no end of central directory");
        long size = u32(tail, e + 12);
        long offset = u32(tail, e + 16);
        if (size == 0xFFFFFFFFL || offset == 0xFFFFFFFFL) {
            // zip64: the locator just before, pointing to the zip64 end record
            byte[] loc = s.read(tailPos + e - 20, 20);
            if (u32(loc, 0) != 0x07064b50L) throw new IOException("no zip64 locator");
            byte[] end = s.read(u64(loc, 8), 56);
            if (u32(end, 0) != 0x06064b50L) throw new IOException("no zip64 end record");
            size = u64(end, 40);
            offset = u64(end, 48);
        }
        if (size > Integer.MAX_VALUE) throw new IOException("central directory too large");
        byte[] cd = s.read(offset, (int) size);
        if (patch(cd, modes)) s.write(offset, cd);
    }

    // set the modes in the central directory records; true if any changed
    static boolean patch(byte[] cd, Map<String, Integer> modes) {
        boolean changed = false;
        int p = 0;
        while (p + 46 <= cd.length && u32(cd, p) == 0x02014b50L) {
            int nameLen = u16(cd, p + 28);
            int extraLen = u16(cd, p + 30);
            int commentLen = u16(cd, p + 32);
            String name = new String(cd, p + 46, nameLen, StandardCharsets.UTF_8);
            Integer mode = modes.get(name);
            if (mode != null) {
                cd[p + 5] = 3; // made by Unix; the low byte keeps the version
                long attrs = ((long) (0x8000 | (mode & 0xFFF))) << 16; // a regular file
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

    private static int u16(byte[] b, int i) {
        return (b[i] & 0xFF) | ((b[i + 1] & 0xFF) << 8);
    }

    private static long u32(byte[] b, int i) {
        return (u16(b, i) | ((long) u16(b, i + 2) << 16)) & 0xFFFFFFFFL;
    }

    private static long u64(byte[] b, int i) {
        return u32(b, i) | (u32(b, i + 4) << 32);
    }
}
