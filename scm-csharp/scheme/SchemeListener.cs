using System.Net.Sockets;

namespace scheme;

public class SchemeListener
{
    public SocketListener listener;

    public SchemeListener(SocketListener listener)
    {
        this.listener = listener;
    }

    public override string ToString() => "#<tcp-listener>";
}
