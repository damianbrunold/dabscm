package scheme.primitives;
import scheme.*;

public class PrimitiveUnixListen extends Primitive {
    @Override
    public String name() { return "unix-listen"; }

    @Override
    public String info() {
        return "Syntax: (unix-listen path)\n" +
               "Library: (scm net sockets)\n" +
               "Description: Creates a listener on a Unix domain socket at path and starts listening;\n" +
               "  tcp-accept accepts its connections. A socket file left at path by a server that is gone\n" +
               "  is replaced; a live server or another kind of file there is an error. Closing the\n" +
               "  listener (socket-close) removes the socket file. Who may connect is decided by the\n" +
               "  permissions of the file (set-file-mode!) and of its directory.\n" +
               "Example:\n" +
               "  (define l (unix-listen \"/run/myapp/control.sock\"))";
    }

    @Override
    public Object apply(SourcePos pos, Object[] arguments) {
        checkArgs(pos, arguments, 1, 1);
        String path = new String(Value.asString(arguments[0]));
        try {
            return new NativeValue(new SchemeListener(UnixServerSocket.listen(path)));
        } catch (Exception e) {
            throw new SchemeError(pos, "unix-listen: " + PrimitiveUnixConnect.message(e, path));
        }
    }
}
