namespace scheme;

public class PrimitiveProcessStdout : Primitive
{
    public override string Name() => "process-stdout";

    public override string Info() =>
        "Syntax: (process-stdout process)\n" +
        "Library: (scm system)\n" +
        "Description: Returns the input port onto the standard output of a process " +
        "started by start-program with 'stdout 'pipe, or #f without it: a UTF-8 text " +
        "port, or a binary port with 'binary #t (or 'binary with a list of stream names that holds it). It reaches its end when the process " +
        "closes its output, usually when it exits.\n" +
        "Example:\n" +
        "  (define p (start-program '(\"echo\" \"hi\") '((stdout pipe))))\n" +
        "  (read-line (process-stdout p)) => \"hi\"";

    public override object Apply(SourcePos? pos, object[] arguments)
    {
        CheckArgs(pos, arguments, 1, 1);
        var v = arguments[0] is NativeValue nv ? nv.value : null;
        if (v is not SchemeProcess sp)
            throw new SchemeError(pos, "process-stdout: not a process handle");
        return sp.stdoutPort ?? Value.F;
    }
}
