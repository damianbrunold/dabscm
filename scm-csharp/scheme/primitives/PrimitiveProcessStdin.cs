namespace scheme;

public class PrimitiveProcessStdin : Primitive
{
    public override string Name() => "process-stdin";

    public override string Info() =>
        "Syntax: (process-stdin process)\n" +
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

    public override object Apply(SourcePos? pos, object[] arguments)
    {
        CheckArgs(pos, arguments, 1, 1);
        var v = arguments[0] is NativeValue nv ? nv.value : null;
        if (v is not SchemeProcess sp)
            throw new SchemeError(pos, "process-stdin: not a process handle");
        return sp.stdinPort ?? Value.F;
    }
}
