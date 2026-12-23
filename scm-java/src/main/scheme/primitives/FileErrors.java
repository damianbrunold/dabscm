package scheme.primitives;

import java.io.IOException;
import java.io.UncheckedIOException;
import java.nio.file.AccessDeniedException;
import java.nio.file.DirectoryIteratorException;
import java.nio.file.DirectoryNotEmptyException;
import java.nio.file.FileAlreadyExistsException;
import java.nio.file.FileSystemException;
import java.nio.file.NoSuchFileException;
import java.nio.file.NotDirectoryException;

import scheme.FileErrorObject;
import scheme.LongPath;
import scheme.SchemeError;
import scheme.SourcePos;

/** The file error (file-error?) of an operation on files that failed: the
 *  message "copy-file: No such file or directory", the paths as irritants. */
final class FileErrors {
    private FileErrors() {}

    static final String IS_DIRECTORY = "Is a directory";
    static final String NOT_DIRECTORY = "Not a directory";
    static final String NOT_FOUND = "No such file or directory";
    static final String EXISTS = "File exists";

    static SchemeError of(SourcePos pos, String who, Exception e, String... paths) {
        return of(pos, who, reason(e), paths);
    }

    static SchemeError of(SourcePos pos, String who, String reason, String... paths) {
        Object[] irritants = new Object[paths.length];
        for (int i = 0; i < paths.length; i++) irritants[i] = LongPath.strip(paths[i]).toCharArray();
        return new SchemeError(pos, new FileErrorObject(who + ": " + reason, irritants));
    }

    private static String reason(Exception e) {
        if (e instanceof UncheckedIOException || e instanceof DirectoryIteratorException)
            e = (IOException) e.getCause();
        if (e instanceof NoSuchFileException) return NOT_FOUND;
        if (e instanceof AccessDeniedException) return "Permission denied";
        if (e instanceof FileAlreadyExistsException) return EXISTS;
        if (e instanceof DirectoryNotEmptyException) return "Directory not empty";
        if (e instanceof NotDirectoryException) return NOT_DIRECTORY;
        if (e instanceof FileSystemException && ((FileSystemException) e).getReason() != null)
            return ((FileSystemException) e).getReason();
        return e.getMessage() == null ? e.getClass().getSimpleName() : e.getMessage();
    }
}
