using System.Net.Sockets;

namespace scheme;

public class PrimitiveUnixConnect : Primitive
{
    public override string Name() => "unix-connect";

    public override string Info() =>
        "Syntax: (unix-connect path)\n" +
        "Library: (scm net sockets)\n" +
        "Description: Connects to the server listening on the Unix domain socket at path (a file,\n" +
        "  as /run/postgresql/.s.PGSQL.5432 or /var/run/docker.sock). Returns a socket, used as\n" +
        "  one from tcp-connect. On Windows 10 (1803) and later too.\n" +
        "Example:\n" +
        "  (define sock (unix-connect \"/run/myapp/control.sock\"))";

    public override object Apply(SourcePos? pos, object[] arguments)
    {
        CheckArgs(pos, arguments, 1, 1);
        string path = new String(Value.AsString(arguments[0]));
        try
        {
            return new NativeValue(new SchemeSocket(SocketListener.ConnectUnix(path)));
        }
        catch (Exception e)
        {
            throw new SchemeError(pos, "unix-connect: " + Message(e, path));
        }
    }

    internal static string Message(Exception e, string path)
    {
        if (e is SocketException se)
        {
            if (se.SocketErrorCode == SocketError.AddressNotAvailable || se.SocketErrorCode == SocketError.HostNotFound
                || !System.IO.File.Exists(path) && !System.IO.Directory.Exists(path))
                return "No such file: " + path;
            if (se.SocketErrorCode == SocketError.ConnectionRefused) return "Connection refused: " + path;
        }
        return e.Message;
    }
}
