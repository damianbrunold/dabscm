package scheme.primitives;
import scheme.*;

public class PrimitiveProcessStdout extends Primitive {
    @Override
    public String name() { return "process-stdout"; }

    @Override
    public String info() {
        return "Syntax: (process-stdout process)\n" +
               "Library: (scm system)\n" +
               "Description: Returns the input port onto the standard output of a process " +
               "started by start-program with 'stdout 'pipe, or #f without it: a UTF-8 text " +
               "port, or a binary port with 'binary #t (or 'binary with a list of stream names that holds it). It reaches its end when the process " +
               "closes its output, usually when it exits.\n" +
               "Example:\n" +
               "  (define p (start-program '(\"echo\" \"hi\") '((stdout pipe))))\n" +
               "  (read-line (process-stdout p)) => \"hi\"";
    }

    @Override
    public Object apply(SourcePos pos, Object[] arguments) {
        checkArgs(pos, arguments, 1, 1);
        Object port = ProcessUtil.processArg(pos, name(), arguments[0]).stdoutPort;
        return port == null ? Value.F : port;
    }
}
