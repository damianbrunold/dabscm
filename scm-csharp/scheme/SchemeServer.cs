using System.Net.Sockets;
using System.Threading;
using System.Threading.Tasks;

namespace scheme;

public class SchemeServer
{
    public CancellationTokenSource cts;
    public Task task;
    public SocketListener listener;
    public SemaphoreSlim? sem;
    public int maxThreads;
    public int admitted;     // capacity of sem: max-threads + max-queued
    public int gracefulStopMs;

    public SchemeServer(CancellationTokenSource cts, Task task, SocketListener listener)
    {
        this.cts = cts;
        this.task = task;
        this.listener = listener;
    }

    public override string ToString() => "#<server>";
}
