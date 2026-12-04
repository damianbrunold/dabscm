package scheme.primitives;
import scheme.*;

public class PrimitiveProcessStdin extends Primitive {
    @Override
    public String name() { return "process-stdin"; }

    @Override
    public String info() {
        return "Syntax: (process-stdin process)\n" +
               "Library: (scm system)\n" +
               "Description: Returns the output port onto the standard input of a process " +
               "started by start-program with 'stdin 'pipe, or #f without it: a UTF-8 text " +
               "port, or a binary port with 'binary #t (or 'binary with a list of stream names that holds it). Output is buffered: flush the port for " +
               "the process to see it, close it to end the input.\n" +
               "Example:\n" +
               "  (define p (start-program '(\"sort\") '((stdin pipe) (stdout pipe))))\n" +
               "  (write-string \"b\\na\\n\" (process-stdin p))\n" +
               "  (close-port (process-stdin p))\n" +
               "  (read-line (process-stdout p)) => \"a\"";
    }

    @Override
    public Object apply(SourcePos pos, Object[] arguments) {
        checkArgs(pos, arguments, 1, 1);
        Object port = ProcessUtil.processArg(pos, name(), arguments[0]).stdinPort;
        return port == null ? Value.F : port;
    }
}
