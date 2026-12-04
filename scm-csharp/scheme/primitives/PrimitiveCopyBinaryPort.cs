namespace scheme;

public class PrimitiveCopyBinaryPort : Primitive
{
    public override string Name() => "%copy-binary-port";

    public override string Info() =>
        "Syntax: (%copy-binary-port in out)\n" +
        "Library: (scm system)\n" +
        "Description: Copies the binary input port in to the binary output port out " +
        "until the end of in, each piece as soon as it can be read (out is flushed after " +
        "every piece), and returns the number of bytes copied. Stops early when out " +
        "cannot be written to (a program at the other end of a pipe has ended). " +
        "Neither port is closed. start-pipeline copies between programs with it.\n" +
        "Example:\n" +
        "  (%copy-binary-port (process-stdout a) (process-stdin b)) => 1024";

    public override object Apply(SourcePos? pos, object[] arguments)
    {
        CheckArgs(pos, arguments, 2, 2);
        if (arguments[0] is not BinaryInputStream input)
            throw new SchemeError(pos, "%copy-binary-port: not a binary input port");
        if (arguments[1] is not BinaryOutputStream output)
            throw new SchemeError(pos, "%copy-binary-port: not a binary output port");
        var buf = new byte[65536];
        long total = 0;
        while (true)
        {
            int n;
            try { n = input.ReadSome(buf, 0, buf.Length); }
            catch (System.IO.IOException e) { throw new SchemeError(pos, "%copy-binary-port: " + e.Message); }
            if (n == 0) break;
            try
            {
                output.Write(buf, 0, n);
                output.Flush();
            }
            catch (System.IO.IOException) { break; } // the reader is gone
            total += n;
        }
        return total;
    }
}
