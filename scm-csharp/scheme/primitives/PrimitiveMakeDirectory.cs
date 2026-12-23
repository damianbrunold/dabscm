namespace scheme;

public class PrimitiveMakeDirectory : Primitive
{
    public override string Name()
    {
        return "make-directory";
    }

    public override string Info()
    {
        return
            "Syntax: (make-directory path)\n" +
            "Library: (scm fs)\n" +
            "Description: Creates the directory named by path, including all intermediate directories. Does nothing if it exists. Raises a file error if it cannot be created.\n" +
            "Example:\n" +
            "  (make-directory \"/tmp/new/dir\")";
    }
    
    public override object Apply(SourcePos? pos, object[] arguments)
    {
        CheckArgs(pos, arguments, 1, 1);
        var path = new String(Value.AsString(arguments[0]));
        try
        {
            // "", the directory part of a plain file name, is the current one
            if (path != "") Directory.CreateDirectory(LongPath.Wlp(path));
            return new Values();
        }
        catch (Exception e)
        {
            throw FileErrors.Of(pos, Name(), e, path);
        }
    }
}
