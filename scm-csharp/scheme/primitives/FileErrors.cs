using System.IO;

namespace scheme;

/// <summary>
/// The file error (file-error?) of an operation on files that failed: the
/// message "copy-file: No such file or directory", the paths as irritants.
/// </summary>
static class FileErrors
{
    public const string IsDirectory = "Is a directory";
    public const string NotDirectory = "Not a directory";
    public const string NotFound = "No such file or directory";
    public const string Exists = "File exists";

    public static SchemeError Of(SourcePos? pos, string who, Exception e, params string[] paths)
    {
        return Of(pos, who, Reason(e), paths);
    }

    public static SchemeError Of(SourcePos? pos, string who, string reason, params string[] paths)
    {
        var irritants = new object[paths.Length];
        for (int i = 0; i < paths.Length; i++) irritants[i] = LongPath.Strip(paths[i]).ToCharArray();
        return new SchemeError(pos, new FileErrorObject(who + ": " + reason, irritants));
    }

    static string Reason(Exception e)
    {
        if (e is FileNotFoundException || e is DirectoryNotFoundException) return NotFound;
        if (e is UnauthorizedAccessException) return "Permission denied";
        // the system's text, without the path .NET adds: "... : '/a/b'"
        int i = e.Message.IndexOf(" : '", StringComparison.Ordinal);
        return i > 0 ? e.Message.Substring(0, i) : e.Message;
    }

    /// <summary>What list gets from the directory at path, or a file error.</summary>
    public static T[] Listing<T>(SourcePos? pos, string who, string path, Func<DirectoryInfo, T[]> list)
    {
        try
        {
            return list(new DirectoryInfo(path));
        }
        catch (Exception e)
        {
            if (File.Exists(path)) throw Of(pos, who, NotDirectory, path);
            throw Of(pos, who, e, path);
        }
    }

    /// <summary>The target of the symbolic link at path, or null if it is none.</summary>
    public static string? LinkTarget(string path)
    {
        return new FileInfo(path).LinkTarget;
    }

    /// <summary>Delete the link at path, not what it points to.</summary>
    public static void DeleteLink(string path)
    {
        // on Windows a link to a directory is a directory
        if (OperatingSystem.IsWindows() && Directory.Exists(path)) Directory.Delete(path);
        else File.Delete(path);
    }
}
