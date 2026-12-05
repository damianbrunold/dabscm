package scheme;

public class SchemeThread {
    public static final ThreadLocal<SchemeThread> currentThread = new ThreadLocal<>();

    public enum State { NEW, STARTED, TERMINATED }

    public Thread thread;
    public Object result = Value.NIL;
    public Lambda lambda;
    public Modules modules;
    public Object name = Value.F;
    public Object specific = Value.NIL;
    public Object exception;
    public SchemeError originalError;
    public volatile boolean terminated;
    public State state = State.NEW;

    // the mutexes this thread holds: when it ends, they are abandoned
    // (SRFI 18: the next mutex-lock! gets the mutex and raises
    // abandoned-mutex-exception)
    public final java.util.Set<SchemeMutex> heldMutexes =
        java.util.Collections.synchronizedSet(
            java.util.Collections.newSetFromMap(new java.util.IdentityHashMap<>()));

    /** At the end of the thread: abandons the mutexes it still holds. */
    public void abandonMutexes() {
        SchemeMutex[] held;
        synchronized (heldMutexes) {
            held = heldMutexes.toArray(new SchemeMutex[0]);
            heldMutexes.clear();
        }
        for (SchemeMutex m : held) {
            m.lock.lock();
            try {
                if (m.locked && m.owner == this) {
                    m.locked = false;
                    m.owner = null;
                    m.abandoned = true;
                    m.condition.signal();
                }
            } finally {
                m.lock.unlock();
            }
        }
    }

    // the one Scheme value of this thread, so that current-thread,
    // make-thread and mutex-state give eq? objects (SRFI 18)
    private NativeValue value;

    public synchronized NativeValue value() {
        if (value == null) value = new NativeValue(this);
        return value;
    }

    public SchemeThread(Lambda lambda, Modules modules) {
        this.lambda = lambda;
        this.modules = modules;
    }

    @Override
    public String toString() {
        return name != Value.F ? "#<thread " + Value.displayRep(name) + ">" : "#<thread>";
    }
}
