using System.Threading;
using System.Threading.Tasks;

namespace scheme;

public enum SchemeThreadState { NEW, STARTED, TERMINATED }

public class SchemeThread
{
    [ThreadStatic]
    public static SchemeThread? CurrentThread;

    // the one Scheme value of this thread, so that current-thread,
    // make-thread and mutex-state give eq? objects (SRFI 18)
    private NativeValue? value;

    public NativeValue AsValue()
    {
        lock (this)
        {
            value ??= new NativeValue(this);
            return value;
        }
    }

    public Task? task;
    public object result = Value.NIL;
    public Lambda? lambda;
    public Modules? modules;   // null for a host thread's primordial thread
    public object name = Value.F;
    public object specific = Value.NIL;
    public object? exception;
    public SchemeError? originalError;
    public volatile bool terminated;
    public SchemeThreadState state = SchemeThreadState.NEW;

    // the mutexes this thread holds: when it ends, they are abandoned
    // (SRFI 18: the next mutex-lock! gets the mutex and raises
    // abandoned-mutex-exception)
    public readonly HashSet<SchemeMutex> heldMutexes = new(ReferenceEqualityComparer.Instance);

    // At the end of the thread: abandons the mutexes it still holds.
    public void AbandonMutexes()
    {
        SchemeMutex[] held;
        lock (heldMutexes)
        {
            held = heldMutexes.ToArray();
            heldMutexes.Clear();
        }
        foreach (var m in held)
        {
            lock (m.Lock)
            {
                if (m.locked && m.owner == this)
                {
                    m.locked = false;
                    m.owner = null;
                    m.abandoned = true;
                    Monitor.Pulse(m.Lock);
                }
            }
        }
    }

    public SchemeThread(Lambda? lambda, Modules? modules)
    {
        this.lambda = lambda;
        this.modules = modules;
    }

    public override string ToString() =>
        !name.Equals(Value.F) ? "#<thread " + Value.DisplayRep(name) + ">" : "#<thread>";
}
