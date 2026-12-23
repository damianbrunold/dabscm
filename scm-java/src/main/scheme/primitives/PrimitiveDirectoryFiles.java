package scheme.primitives;

import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;

import scheme.*;

public class PrimitiveDirectoryFiles extends Primitive {
    @Override
    public String name() {
        return "directory-files";
    }

    @Override
    public String info() {
        return "Syntax: (directory-files dirname)\n" +
               "Library: (scm fs)\n" +
               "Description: Returns a list of the names (not full paths) of the files in the\n" +
               "  directory dirname, without its subdirectories (directory-entries lists\n" +
               "  both).\n" +
               "  A file error if the directory does not exist or cannot be read.\n" +
               "Example:\n" +
               "  (directory-files \"/tmp\") => (\"file1.txt\" \"file2.txt\" ...)";
    }

    @Override
    public Object apply(SourcePos pos, Object[] arguments) {
        checkArgs(pos, arguments, 1, 1);
        var dir = new String(Value.asString(arguments[0]));
        Object result = Value.NIL;
        try (DirectoryStream<Path> stream = Files.newDirectoryStream(LongPath.of(dir))) {
            ArrayList<Path> entries = new ArrayList<>();
            for (Path p : stream) entries.add(p);
            for (int i = entries.size() - 1; i >= 0; i--) {
                if (Files.isDirectory(entries.get(i))) continue;
                result = new Pair(entries.get(i).getFileName().toString().toCharArray(), result);
            }
        } catch (Exception e) {
            throw FileErrors.of(pos, name(), e, dir);
        }
        return result;
    }
}
