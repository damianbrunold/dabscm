namespace scheme;

public class PrimitiveProcessStderr : Primitive
{
    public override string Name() => "process-stderr";

    public override string Info() =>
        "Syntax: (process-stderr process)\n" +
        "Library: (scm system)\n" +
        "Description: Returns the input port onto the standard error of a process " +
        "started by start-program with 'stderr 'pipe, or #f without it (see " +
        "process-stdout). Read stdout and stderr on separate threads: a process whose " +
        "unread pipe is full waits.\n" +
        "Example:\n" +
        "  (define p (start-program '(\"ls\" \"/none\") '((stderr pipe))))\n" +
        "  (read-line (process-stderr p)) => \"ls: cannot access '/none': ...\"";

    public override object Apply(SourcePos? pos, object[] arguments)
    {
        CheckArgs(pos, arguments, 1, 1);
        var v = arguments[0] is NativeValue nv ? nv.value : null;
        if (v is not SchemeProcess sp)
            throw new SchemeError(pos, "process-stderr: not a process handle");
        return sp.stderrPort ?? Value.F;
    }
}
