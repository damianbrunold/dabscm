namespace scheme;

public class PrimitiveMoveDirectory : Primitive
{
    public override string Name()
    {
        return "move-directory";
    }

    public override string Info()
    {
        return
            "Syntax: (move-directory src dest)\n" +
            "Library: (scm fs)\n" +
            "Description: Moves (renames) the directory from src to dest. Raises a file error on failure.\n" +
            "Example:\n" +
            "  (move-directory \"/tmp/old\" \"/tmp/new\")";
    }
    
    public override object Apply(SourcePos? pos, object[] arguments)
    {
        CheckArgs(pos, arguments, 2, 2);
        var src = new String(Value.AsString(arguments[0]));
        var dst = new String(Value.AsString(arguments[1]));
        try
        {
            Directory.Move(LongPath.Wlp(src), LongPath.Wlp(dst));
            return new Values();
        }
        catch (Exception e)
        {
            throw FileErrors.Of(pos, Name(), e, src, dst);
        }
    }
}
