using System.IO;

namespace scheme;

public class PrimitiveMoveFile : Primitive
{
    public override string Name()
    {
        return "move-file";
    }

    public override string Info()
    {
        return
            "Syntax: (move-file src dest)\n" +
            "Library: (scm fs)\n" +
            "Description: Moves (renames) the file from src to dest, overwriting dest if it exists. Raises a file error on failure.\n" +
            "Example:\n" +
            "  (move-file \"old.txt\" \"new.txt\")";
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
            try
            {
                File.Move(from, to, true);
            }
            catch (FileNotFoundException) when (FileErrors.LinkTarget(from) != null)
            {
                // .NET does not find a link to a directory, nor, for another
                // file system, one that points nowhere
                if (Path.GetFullPath(from) == Path.GetFullPath(to)) return new Values();
                PrimitiveCopyDirectory.CopyLink(from, FileErrors.LinkTarget(from)!, to);
                FileErrors.DeleteLink(from);
            }
            return new Values();
        }
        catch (Exception e)
        {
            throw FileErrors.Of(pos, Name(), e, src, dst);
        }
    }
}
