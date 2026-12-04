package scheme.primitives;
import scheme.*;

public class PrimitiveProcessStderr extends Primitive {
    @Override
    public String name() { return "process-stderr"; }

    @Override
    public String info() {
        return "Syntax: (process-stderr process)\n" +
               "Library: (scm system)\n" +
               "Description: Returns the input port onto the standard error of a process " +
               "started by start-program with 'stderr 'pipe, or #f without it (see " +
               "process-stdout). Read stdout and stderr on separate threads: a process whose " +
               "unread pipe is full waits.\n" +
               "Example:\n" +
               "  (define p (start-program '(\"ls\" \"/none\") '((stderr pipe))))\n" +
               "  (read-line (process-stderr p)) => \"ls: cannot access '/none': ...\"";
    }

    @Override
    public Object apply(SourcePos pos, Object[] arguments) {
        checkArgs(pos, arguments, 1, 1);
        Object port = ProcessUtil.processArg(pos, name(), arguments[0]).stderrPort;
        return port == null ? Value.F : port;
    }
}
