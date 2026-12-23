namespace scheme;

public class PrimitiveCopyDirectory : Primitive
{
    public override string Name()
    {
        return "copy-directory";
    }

    public override string Info()
    {
        return
            "Syntax: (copy-directory src dest)\n" +
            "Library: (scm fs)\n" +
            "Description: Recursively copies the contents of the directory at src to dest, which is created if it does not exist; files that exist there are replaced. Symbolic links are copied as links, with the same target, not followed (src itself may be a link to a directory). Raises a file error, and stops, if something cannot be copied or dest is within src.\n" +
            "Example:\n" +
            "  (copy-directory \"/src/dir\" \"/dst/dir\")";
    }
    
    public override object Apply(SourcePos? pos, object[] arguments)
    {
        CheckArgs(pos, arguments, 2, 2);
        var src = new String(Value.AsString(arguments[0]));
        var dst = new String(Value.AsString(arguments[1]));
        try
        {
            var from = LongPath.Wlp(src);
            var to = LongPath.Wlp(dst);
            if (File.Exists(from) && !Directory.Exists(from))
                throw FileErrors.Of(pos, Name(), FileErrors.NotDirectory, src);
            if (!Directory.Exists(from)) throw FileErrors.Of(pos, Name(), FileErrors.NotFound, src);
            if (IsWithin(to, from))
                throw FileErrors.Of(pos, Name(), "Cannot copy a directory into itself", src, dst);
            Directory.CreateDirectory(to);
            CopyContents(pos, from, to);
            return new Values();
        }
        catch (SchemeError) { throw; }
        catch (Exception e)
        {
            throw FileErrors.Of(pos, Name(), e, src, dst);
        }
    }

    // whether path, which need not exist, is dir or in it
    static bool IsWithin(string path, string dir)
    {
        string? p = Path.GetFullPath(path);
        while (p != null && !Path.Exists(p)) p = Path.GetDirectoryName(p);
        if (p == null || PrimitiveFileMode.RealPath(p) is not string real
            || PrimitiveFileMode.RealPath(dir) is not string top) return false;
        real = Path.TrimEndingDirectorySeparator(real);
        top = Path.TrimEndingDirectorySeparator(top);
        var how = OperatingSystem.IsWindows() ? StringComparison.OrdinalIgnoreCase : StringComparison.Ordinal;
        if (!Path.EndsInDirectorySeparator(top)) top += Path.DirectorySeparatorChar;
        return (real + Path.DirectorySeparatorChar).StartsWith(top, how);
    }

    /// <summary>Make a link at dest like the one at src, replacing a file or link.</summary>
    internal static void CopyLink(string src, string target, string dest)
    {
        if (FileErrors.LinkTarget(dest) != null) FileErrors.DeleteLink(dest);
        else File.Delete(dest);
        if (Directory.Exists(src)) Directory.CreateSymbolicLink(dest, target);
        else File.CreateSymbolicLink(dest, target);
    }

    // files and links first, then the subdirectories
    void CopyContents(SourcePos? pos, string src, string dest)
    {
        FileSystemInfo[] entries;
        try
        {
            entries = new DirectoryInfo(src).GetFileSystemInfos();
        }
        catch (Exception e)
        {
            throw FileErrors.Of(pos, Name(), e, src);
        }
        foreach (var entry in entries)
        {
            var target = entry.LinkTarget;
            if (target == null && entry is DirectoryInfo) continue;
            var to = Path.Combine(dest, entry.Name);
            try
            {
                bool link = FileErrors.LinkTarget(to) != null;
                if (!link && Directory.Exists(to))
                    throw FileErrors.Of(pos, Name(), FileErrors.IsDirectory, entry.FullName, to);
                // replaced, not written through
                if (link) FileErrors.DeleteLink(to);
                if (target == null) File.Copy(entry.FullName, to, true);
                else CopyLink(entry.FullName, target, to);
            }
            catch (SchemeError) { throw; }
            catch (Exception e)
            {
                throw FileErrors.Of(pos, Name(), e, entry.FullName, to);
            }
        }
        foreach (var entry in entries)
        {
            if (entry.LinkTarget != null || entry is not DirectoryInfo) continue;
            var to = Path.Combine(dest, entry.Name);
            try
            {
                // not through a link, which may lead anywhere, also into src
                if (FileErrors.LinkTarget(to) != null || File.Exists(to))
                    throw FileErrors.Of(pos, Name(), FileErrors.Exists, entry.FullName, to);
                Directory.CreateDirectory(to);
            }
            catch (SchemeError) { throw; }
            catch (Exception e)
            {
                throw FileErrors.Of(pos, Name(), e, entry.FullName, to);
            }
            CopyContents(pos, entry.FullName, to);
        }
    }
}
