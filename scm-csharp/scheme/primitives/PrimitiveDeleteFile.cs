namespace scheme;

public class PrimitiveDeleteFile : Primitive
{
    public override string Name()
    {
        return "delete-file";
    }

    public override string Info()
    {
        return
            "Syntax: (delete-file filename)\n" +
            "Library: (scheme file)\n" +
            "Description: Deletes the named file; of a symbolic link, the link itself. Raises a file error if the file does not exist or cannot be deleted.\n" +
            "Example:\n" +
            "  (delete-file \"temp.txt\")";
    }
    
    public override object Apply(SourcePos? pos, object[] arguments)
    {
        CheckArgs(pos, arguments, 1, 1);
        var raw = new String(Value.AsString(arguments[0]));
        var file = LongPath.Wlp(raw);
        try
        {
            if (FileErrors.LinkTarget(file) != null)
            {
                FileErrors.DeleteLink(file);
                return new Values();
            }
            if (!File.Exists(file))
                throw new SchemeError(pos, new FileErrorObject("delete-file: file does not exist: " + raw, new object[] { Value.AsString(arguments[0]) }));
            File.Delete(file);
            return new Values();
        }
        catch (SchemeError) { throw; }
        catch (Exception e)
        {
            throw new SchemeError(pos, new FileErrorObject("delete-file: " + e.Message, new object[] { Value.AsString(arguments[0]) }));
        }
    }
}
