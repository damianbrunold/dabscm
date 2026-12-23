package scheme.primitives;

import java.io.IOException;
import java.nio.file.DirectoryIteratorException;
import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import scheme.LongPath;
import scheme.Primitive;
import scheme.SchemeError;
import scheme.SourcePos;
import scheme.Value;
import scheme.Values;

public class PrimitiveCopyDirectory extends Primitive {
    @Override
    public String name() {
        return "copy-directory";
    }

    @Override
    public String info() {
        return "Syntax: (copy-directory src dest)\n" +
               "Library: (scm fs)\n" +
               "Description: Recursively copies the contents of the directory at src to dest, which is created if it does not exist; files that exist there are replaced. Symbolic links are copied as links, with the same target, not followed (src itself may be a link to a directory). Raises a file error, and stops, if something cannot be copied or dest is within src.\n" +
               "Example:\n" +
               "  (copy-directory \"/src/dir\" \"/dst/dir\")";
    }

    @Override
    public Object apply(SourcePos pos, Object[] arguments) {
        checkArgs(pos, arguments, 2, 2);
        var src = new String(Value.asString(arguments[0]));
        var dst = new String(Value.asString(arguments[1]));
        try {
            Path from = LongPath.of(src);
            Path to = LongPath.of(dst);
            if (!Files.exists(from)) throw FileErrors.of(pos, name(), FileErrors.NOT_FOUND, src);
            if (!Files.isDirectory(from)) throw FileErrors.of(pos, name(), FileErrors.NOT_DIRECTORY, src);
            if (isWithin(to, from))
                throw FileErrors.of(pos, name(), "Cannot copy a directory into itself", src, dst);
            if (!Files.isDirectory(to)) Files.createDirectories(to);
            copyContents(pos, from, to);
            return new Values();
        } catch (SchemeError e) {
            throw e;
        } catch (Exception e) {
            throw FileErrors.of(pos, name(), e, src, dst);
        }
    }

    /** Whether path, which need not exist, is dir or in it. */
    private static boolean isWithin(Path path, Path dir) throws IOException {
        Path p = path.toAbsolutePath().normalize();
        while (p != null && !Files.exists(p)) p = p.getParent();
        return p != null && p.toRealPath().startsWith(dir.toRealPath());
    }

    /** Files and links first, then the subdirectories. */
    private void copyContents(SourcePos pos, Path src, Path dest) {
        ArrayList<Path> entries = new ArrayList<>();
        try (DirectoryStream<Path> stream = Files.newDirectoryStream(src)) {
            for (Path p : stream) entries.add(p);
        } catch (IOException | DirectoryIteratorException e) {
            throw FileErrors.of(pos, name(), e, src.toString());
        }
        for (Path p : entries) {
            if (Files.isDirectory(p, LinkOption.NOFOLLOW_LINKS)) continue;
            Path to = dest.resolve(p.getFileName().toString());
            try {
                if (Files.isDirectory(to, LinkOption.NOFOLLOW_LINKS))
                    throw FileErrors.of(pos, name(), FileErrors.IS_DIRECTORY, p.toString(), to.toString());
                Files.copy(p, to, StandardCopyOption.REPLACE_EXISTING, LinkOption.NOFOLLOW_LINKS);
            } catch (IOException e) {
                throw FileErrors.of(pos, name(), e, p.toString(), to.toString());
            }
        }
        for (Path p : entries) {
            if (!Files.isDirectory(p, LinkOption.NOFOLLOW_LINKS)) continue;
            Path to = dest.resolve(p.getFileName().toString());
            try {
                // not through a link, which may lead anywhere, also into src
                if (Files.exists(to, LinkOption.NOFOLLOW_LINKS)
                    && !Files.isDirectory(to, LinkOption.NOFOLLOW_LINKS))
                    throw FileErrors.of(pos, name(), FileErrors.EXISTS, p.toString(), to.toString());
                Files.createDirectories(to);
            } catch (IOException e) {
                throw FileErrors.of(pos, name(), e, p.toString(), to.toString());
            }
            copyContents(pos, p, to);
        }
    }
}
