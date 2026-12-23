namespace scheme;

public class PrimitiveDeleteDirectory : Primitive
{
    public override string Name()
    {
        return "delete-directory";
    }

    public override string Info()
    {
        return
            "Syntax: (delete-directory dir)\n" +
            "Library: (scm fs)\n" +
            "Description: Recursively deletes the directory at dir. Symbolic links are deleted, not followed. Raises a file error if dir does not exist, is not a directory or cannot be deleted.\n" +
            "Example:\n" +
            "  (delete-directory \"/tmp/old-dir\")";
    }
    
    public override object Apply(SourcePos? pos, object[] arguments)
    {
        CheckArgs(pos, arguments, 1, 1);
        var dir = new String(Value.AsString(arguments[0]));
        var path = LongPath.Wlp(dir);
        if (File.Exists(path) && !Directory.Exists(path) && FileErrors.LinkTarget(path) == null)
            throw FileErrors.Of(pos, Name(), FileErrors.NotDirectory, dir);
        try
        {
            if (FileErrors.LinkTarget(path) != null) FileErrors.DeleteLink(path);
            else Directory.Delete(path, true);
            return new Values();
        }
        catch (Exception e)
        {
            throw FileErrors.Of(pos, Name(), e, dir);
        }
    }
}
