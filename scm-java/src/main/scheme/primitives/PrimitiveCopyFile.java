package scheme.primitives;

import static java.nio.file.StandardCopyOption.COPY_ATTRIBUTES;
import static java.nio.file.StandardCopyOption.REPLACE_EXISTING;
import java.nio.file.Files;
import java.nio.file.Path;
import scheme.LongPath;
import scheme.Primitive;
import scheme.SchemeError;
import scheme.SourcePos;
import scheme.Value;
import scheme.Values;

public class PrimitiveCopyFile extends Primitive {
    @Override
    public String name() {
        return "copy-file";
    }

    @Override
    public String info() {
        return "Syntax: (copy-file src dest)\n" +
               "Library: (scm fs)\n" +
               "Description: Copies the file at src to dest, overwriting dest if it exists. Raises a file error on failure.\n" +
               "Example:\n" +
               "  (copy-file \"data.txt\" \"backup.txt\")";
    }

    @Override
    public Object apply(SourcePos pos, Object[] arguments) {
        checkArgs(pos, arguments, 2, 2);
        var src = new String(Value.asString(arguments[0]));
        var dst = new String(Value.asString(arguments[1]));
        try {
            Path from = LongPath.of(src);
            // Files.copy would make an empty directory
            if (Files.isDirectory(from)) throw FileErrors.of(pos, name(), FileErrors.IS_DIRECTORY, src, dst);
            Files.copy(from, LongPath.of(dst), REPLACE_EXISTING, COPY_ATTRIBUTES);
            return new Values();
        } catch (SchemeError e) {
            throw e;
        } catch (Exception e) {
            throw FileErrors.of(pos, name(), e, src, dst);
        }
    }
}
