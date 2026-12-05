using System.IO;
using System.Net;
using System.Net.Sockets;

namespace scheme;

// A listener on a TCP port (tcp-listen, tcp-http-serve) or on a Unix domain
// socket (unix-listen, tcp-http-serve with a path). Connections come as
// TcpClients in both cases, so the socket ports, the HTTP server and
// WebSockets need not tell them apart. Stopping a Unix listener removes its
// socket file.
public sealed class SocketListener
{
    private readonly TcpListener? tcp;
    private readonly Socket? unix;
    public readonly string? UnixPath;
    private int stopped;

    public SocketListener(TcpListener tcp) { this.tcp = tcp; }

    private SocketListener(Socket unix, string path)
    {
        this.unix = unix;
        UnixPath = path;
    }

    // A listener at path. A socket file left there by a server that is gone
    // (one that crashed) is removed first; a live server or another kind of
    // file is an error.
    public static SocketListener ListenUnix(string path)
    {
        RemoveStale(path);
        var s = new Socket(AddressFamily.Unix, SocketType.Stream, ProtocolType.Unspecified);
        try
        {
            s.Bind(new UnixDomainSocketEndPoint(path));
            s.Listen(128);
        }
        catch
        {
            s.Dispose();
            throw;
        }
        return new SocketListener(s, path);
    }

    // A connection to the server listening at path
    public static TcpClient ConnectUnix(string path)
    {
        var s = new Socket(AddressFamily.Unix, SocketType.Stream, ProtocolType.Unspecified);
        try
        {
            s.Connect(new UnixDomainSocketEndPoint(path));
        }
        catch
        {
            s.Dispose();
            throw;
        }
        return Wrap(s);
    }

    private static TcpClient Wrap(Socket s) => new TcpClient { Client = s };

    private static void RemoveStale(string path)
    {
        var fi = new FileInfo(path);
        bool exists = fi.Exists || Directory.Exists(path) || fi.LinkTarget != null;
        if (!exists) return;
        if (!IsSocketFile(path))
            throw new IOException("Address already in use (not a socket): " + path);
        try
        {
            ConnectUnix(path).Dispose();
        }
        catch (SocketException)
        {
            File.Delete(path); // a server is not listening there
            return;
        }
        throw new IOException("Address already in use: " + path);
    }

    // Whether path is a socket file (not a directory, link or regular file)
    private static bool IsSocketFile(string path)
    {
        if (Directory.Exists(path)) return false;
        var fi = new FileInfo(path);
        if (fi.LinkTarget != null) return false;
        if (OperatingSystem.IsWindows())
            return (fi.Attributes & FileAttributes.ReparsePoint) != 0;
        // open() of a socket fails (ENXIO); of a regular file it succeeds
        try
        {
            using var h = File.OpenHandle(path, FileMode.Open, FileAccess.Read);
            return false;
        }
        catch (IOException)
        {
            return true;
        }
        catch (UnauthorizedAccessException)
        {
            return false;
        }
    }

    public TcpClient Accept()
    {
        if (tcp != null) return tcp.AcceptTcpClient();
        try
        {
            return Wrap(unix!.Accept());
        }
        catch (ObjectDisposedException)
        {
            throw new SocketException((int)SocketError.OperationAborted);
        }
    }

    public async ValueTask<TcpClient> AcceptAsync(CancellationToken token)
    {
        if (tcp != null) return await tcp.AcceptTcpClientAsync(token);
        return Wrap(await unix!.AcceptAsync(token));
    }

    public void Stop()
    {
        if (Interlocked.Exchange(ref stopped, 1) == 1) return;
        if (tcp != null)
        {
            tcp.Stop();
            return;
        }
        try { unix!.Dispose(); }
        finally
        {
            try { File.Delete(UnixPath!); } catch { }
        }
    }
}
