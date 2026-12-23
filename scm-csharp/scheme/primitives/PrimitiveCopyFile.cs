namespace scheme;

public class PrimitiveCopyFile : Primitive
{
    public override string Name()
    {
        return "copy-file";
    }

    public override string Info()
    {
        return
            "Syntax: (copy-file src dest)\n" +
            "Library: (scm fs)\n" +
            "Description: Copies the file at src to dest, overwriting dest if it exists. Raises a file error on failure.\n" +
            "Example:\n" +
            "  (copy-file \"data.txt\" \"backup.txt\")";
    }
    
    public override object Apply(SourcePos? pos, object[] arguments)
    {
        CheckArgs(pos, arguments, 2, 2);
        var src = new String(Value.AsString(arguments[0]));
        var dst = new String(Value.AsString(arguments[1]));
        if (Directory.Exists(LongPath.Wlp(src)))
            throw FileErrors.Of(pos, Name(), FileErrors.IsDirectory, src, dst);
        try
        {
            File.Copy(LongPath.Wlp(src), LongPath.Wlp(dst), true);
            return new Values();
        }
        catch (Exception e)
        {
            throw FileErrors.Of(pos, Name(), e, src, dst);
        }
    }
}
