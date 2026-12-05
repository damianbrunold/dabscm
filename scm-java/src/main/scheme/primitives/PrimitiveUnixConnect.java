package scheme.primitives;
import scheme.*;

public class PrimitiveUnixConnect extends Primitive {
    @Override
    public String name() { return "unix-connect"; }

    @Override
    public String info() {
        return "Syntax: (unix-connect path)\n" +
               "Library: (scm net sockets)\n" +
               "Description: Connects to the server listening on the Unix domain socket at path (a file,\n" +
               "  as /run/postgresql/.s.PGSQL.5432 or /var/run/docker.sock). Returns a socket, used as\n" +
               "  one from tcp-connect. On Windows 10 (1803) and later too.\n" +
               "Example:\n" +
               "  (define sock (unix-connect \"/run/myapp/control.sock\"))";
    }

    @Override
    public Object apply(SourcePos pos, Object[] arguments) {
        checkArgs(pos, arguments, 1, 1);
        String path = new String(Value.asString(arguments[0]));
        try {
            return new NativeValue(new SchemeSocket(UnixSocket.connect(path)));
        } catch (Exception e) {
            throw new SchemeError(pos, "unix-connect: " + message(e, path));
        }
    }

    static String message(Exception e, String path) {
        String m = e.getMessage();
        if (e instanceof java.nio.file.NoSuchFileException || (m != null && m.contains("No such file")))
            return "No such file: " + path;
        if (m != null && m.contains("Connection refused")) return "Connection refused: " + path;
        return m == null ? e.toString() : m;
    }
}
