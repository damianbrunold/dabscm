package scheme.primitives;

import java.nio.file.Files;
import java.nio.file.Path;
import scheme.LongPath;
import scheme.Primitive;
import scheme.SourcePos;
import scheme.Value;
import scheme.Values;

public class PrimitiveMakeDirectory extends Primitive {
    @Override
    public String name() {
        return "make-directory";
    }

    @Override
    public String info() {
        return "Syntax: (make-directory path)\n" +
               "Library: (scm fs)\n" +
               "Description: Creates the directory named by path, including all intermediate directories. Does nothing if it exists. Raises a file error if it cannot be created.\n" +
               "Example:\n" +
               "  (make-directory \"/tmp/new/dir\")";
    }

    @Override
    public Object apply(SourcePos pos, Object[] arguments) {
        checkArgs(pos, arguments, 1, 1);
        var path = new String(Value.asString(arguments[0]));
        try {
            Path dir = LongPath.of(path);
            // createDirectories may refuse a link to a directory
            if (!Files.isDirectory(dir)) Files.createDirectories(dir);
            return new Values();
        } catch (Exception e) {
            throw FileErrors.of(pos, name(), e, path);
        }
    }
}
