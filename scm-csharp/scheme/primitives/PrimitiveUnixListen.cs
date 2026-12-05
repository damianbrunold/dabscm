namespace scheme;

public class PrimitiveUnixListen : Primitive
{
    public override string Name() => "unix-listen";

    public override string Info() =>
        "Syntax: (unix-listen path)\n" +
        "Library: (scm net sockets)\n" +
        "Description: Creates a listener on a Unix domain socket at path and starts listening;\n" +
        "  tcp-accept accepts its connections. A socket file left at path by a server that is gone\n" +
        "  is replaced; a live server or another kind of file there is an error. Closing the\n" +
        "  listener (socket-close) removes the socket file. Who may connect is decided by the\n" +
        "  permissions of the file (set-file-mode!) and of its directory.\n" +
        "Example:\n" +
        "  (define l (unix-listen \"/run/myapp/control.sock\"))";

    public override object Apply(SourcePos? pos, object[] arguments)
    {
        CheckArgs(pos, arguments, 1, 1);
        string path = new String(Value.AsString(arguments[0]));
        try
        {
            return new NativeValue(new SchemeListener(SocketListener.ListenUnix(path)));
        }
        catch (Exception e)
        {
            throw new SchemeError(pos, "unix-listen: " + PrimitiveUnixConnect.Message(e, path));
        }
    }
}
