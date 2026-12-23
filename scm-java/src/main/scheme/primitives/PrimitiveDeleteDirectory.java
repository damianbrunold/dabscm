package scheme.primitives;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Comparator;
import java.util.stream.Stream;
import scheme.LongPath;
import scheme.Primitive;
import scheme.SchemeError;
import scheme.SourcePos;
import scheme.Value;
import scheme.Values;

public class PrimitiveDeleteDirectory extends Primitive {
    @Override
    public String name() {
        return "delete-directory";
    }

    @Override
    public String info() {
        return "Syntax: (delete-directory dir)\n" +
               "Library: (scm fs)\n" +
               "Description: Recursively deletes the directory at dir. Symbolic links are deleted, not followed. Raises a file error if dir does not exist, is not a directory or cannot be deleted.\n" +
               "Example:\n" +
               "  (delete-directory \"/tmp/old-dir\")";
    }

    @Override
    public Object apply(SourcePos pos, Object[] arguments) {
        checkArgs(pos, arguments, 1, 1);
        var dir = new String(Value.asString(arguments[0]));
        // the rest is deleted even if something cannot be
        var failed = new SchemeError[1];
        try {
            Path path = LongPath.of(dir);
            if (Files.exists(path) && !Files.isDirectory(path))
                throw FileErrors.of(pos, name(), FileErrors.NOT_DIRECTORY, dir);
            try (Stream<Path> tree = Files.walk(path)) {
                tree.sorted(Comparator.reverseOrder())
                    .forEach(p -> {
                        try {
                            Files.delete(p);
                        } catch (Exception e) {
                            if (failed[0] == null) failed[0] = FileErrors.of(pos, name(), e, p.toString());
                        }
                    });
            }
        } catch (SchemeError e) {
            throw e;
        } catch (Exception e) {
            throw FileErrors.of(pos, name(), e, dir);
        }
        if (failed[0] != null) throw failed[0];
        return new Values();
    }
}
