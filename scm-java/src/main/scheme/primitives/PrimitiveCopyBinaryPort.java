package scheme.primitives;
import scheme.*;

public class PrimitiveCopyBinaryPort extends Primitive {
    @Override
    public String name() { return "%copy-binary-port"; }

    @Override
    public String info() {
        return "Syntax: (%copy-binary-port in out)\n" +
               "Library: (scm system)\n" +
               "Description: Copies the binary input port in to the binary output port out " +
               "until the end of in, each piece as soon as it can be read (out is flushed after " +
               "every piece), and returns the number of bytes copied. Stops early when out " +
               "cannot be written to (a program at the other end of a pipe has ended). " +
               "Neither port is closed. start-pipeline copies between programs with it.\n" +
               "Example:\n" +
               "  (%copy-binary-port (process-stdout a) (process-stdin b)) => 1024";
    }

    @Override
    public Object apply(SourcePos pos, Object[] arguments) {
        checkArgs(pos, arguments, 2, 2);
        if (!(arguments[0] instanceof BinaryInputStream))
            throw new SchemeError(pos, "%copy-binary-port: not a binary input port");
        if (!(arguments[1] instanceof BinaryOutputStream))
            throw new SchemeError(pos, "%copy-binary-port: not a binary output port");
        BinaryInputStream in = (BinaryInputStream) arguments[0];
        BinaryOutputStream out = (BinaryOutputStream) arguments[1];
        byte[] buf = new byte[65536];
        long total = 0;
        try {
            while (true) {
                int n = in.readSome(buf, 0, buf.length);
                if (n == 0) break;
                try {
                    out.write(buf, 0, n);
                    out.flush();
                } catch (java.io.IOException e) {
                    break; // the reader is gone
                }
                total += n;
            }
        } catch (java.io.IOException e) {
            throw new SchemeError(pos, "%copy-binary-port: " + e.getMessage());
        }
        return total;
    }
}
