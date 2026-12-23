package scheme.primitives;

import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.util.HashMap;
import java.util.concurrent.ConcurrentHashMap;
import java.util.Map;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicLong;
import scheme.*;

/**
 * %signal-handler-set! and %signal-wait, under set-signal-handler! in
 * (scm system). A caught signal is queued; a thread of the library waits
 * for it and calls the Scheme handler. Handlers are installed through
 * reflection on sun.misc.Signal, as in PrimitiveInterrupt; 'ignore is a
 * handler that does nothing (not SIG_IGN, which children would inherit),
 * 'default puts back the handler from before (the JVM's: INT, TERM and HUP
 * run the shutdown hooks and exit).
 */
public class PrimitiveSignal extends Primitive {
    static final String[] NAMES = { "int", "term", "hup", "usr1", "usr2", "tstp", "cont" };
    private static final LinkedBlockingQueue<String> queue = new LinkedBlockingQueue<>();
    private static final Map<String, Object> originals = new HashMap<>();
    private static final Map<String, Integer> modes = new ConcurrentHashMap<>();
    // TSTP: how many arrived, and whether one is queued that still counts (none
    // from before the program was stopped and continued)
    private static final AtomicLong stopRequests = new AtomicLong();
    private static final AtomicLong continues = new AtomicLong();
    private static final AtomicBoolean stopQueued = new AtomicBoolean();

    private final String name;

    public PrimitiveSignal(String name) {
        this.name = name;
    }

    @Override
    public String name() { return name; }

    @Override
    public String info() {
        if (name.equals("suspend-program"))
            return "Syntax: (suspend-program)\n" +
                   "Library: (scm system)\n" +
                   "Description: Stops the program, as Ctrl+Z at the terminal does: the shell shows its\n" +
                   "  prompt again, and its command fg continues the program. Then suspend-program\n" +
                   "  returns #t. The whole job stops (the process group: also the program that\n" +
                   "  started this one, such as git, and those in the same pipeline). A handler for\n" +
                   "  'tstp is not called for it, one for 'cont is. A program in raw mode or on the\n" +
                   "  alternate screen restores the terminal before and sets it up again after,\n" +
                   "  asking for its size, which may have changed. Returns #t at once where no shell\n" +
                   "  could continue the program, and #f on Windows.\n" +
                   "Example:\n" +
                   "  (set-signal-handler! 'tstp\n" +
                   "    (lambda (sig) (terminal-raw! #f) (suspend-program) (terminal-raw! #t)))";
        if (name.equals("%signal-wait"))
            return "Syntax: (%signal-wait timeout-ms)\n" +
                   "Library: (scm system)\n" +
                   "Description: Waits for a signal caught by %signal-handler-set! and returns its\n" +
                   "  name ('int, 'term, 'hup, 'usr1, 'usr2, 'tstp, 'cont), or #f after timeout-ms milliseconds\n" +
                   "  (#f: no limit). Internal: set-signal-handler! calls it.\n" +
                   "Example:\n" +
                   "  (%signal-wait 1000) => hup";
        return "Syntax: (%signal-handler-set! signal mode)\n" +
               "Library: (scm system)\n" +
               "Description: Sets what a signal ('int, 'term, 'hup, 'usr1, 'usr2, 'tstp, 'cont) does: 'default\n" +
               "  as at the start, 'ignore nothing, 'catch queues it for %signal-wait. Returns\n" +
               "  #f when the platform does not have the signal, else #t. Internal:\n" +
               "  set-signal-handler! calls it.\n" +
               "Example:\n" +
               "  (%signal-handler-set! 'hup 'catch) => #t";
    }

    static int signalIndex(Object o) {
        if (!Value.isSymbol(o)) return -1;
        String s = Value.asSymbol(o);
        for (int i = 0; i < NAMES.length; i++) if (NAMES[i].equals(s)) return i;
        return -1;
    }

    @Override
    public Object apply(SourcePos pos, Object[] arguments) {
        if (name.equals("suspend-program")) {
            checkArgs(pos, arguments, 0, 0);
            return suspend() ? Value.T : Value.F;
        }
        if (name.equals("%signal-wait")) {
            checkArgs(pos, arguments, 1, 1);
            try {
                String s;
                do {
                    if (arguments[0] == Value.F) {
                        s = queue.take();
                    } else {
                        long ms = IntegerMath.toLong(arguments[0]);
                        s = queue.poll(Math.max(0, ms), TimeUnit.MILLISECONDS);
                    }
                } while ("tstp".equals(s) && !stopQueued.getAndSet(false));
                return s == null ? Value.F : Value.intern(s);
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
                return Value.F;
            }
        }
        checkArgs(pos, arguments, 2, 2);
        int i = signalIndex(arguments[0]);
        if (i < 0)
            throw new SchemeError(pos, "%signal-handler-set!: expected 'int, 'term, 'hup, 'usr1, 'usr2, 'tstp or 'cont");
        int m = -1;
        if (Value.isSymbol(arguments[1])) {
            switch (Value.asSymbol(arguments[1])) {
                case "default": m = 0; break;
                case "ignore": m = 1; break;
                case "catch": m = 2; break;
                default: break;
            }
        }
        if (m < 0)
            throw new SchemeError(pos, "%signal-handler-set!: expected 'default, 'ignore or 'catch");
        try {
            install(NAMES[i], m);
            return Value.T;
        } catch (Throwable t) {
            // no such signal here (Windows), or no sun.misc.Signal
            return Value.F;
        }
    }

    private static synchronized void install(String sig, int mode) throws Exception {
        Class<?> signalClass = Class.forName("sun.misc.Signal");
        Class<?> handlerClass = Class.forName("sun.misc.SignalHandler");
        Method handle = signalClass.getMethod("handle", signalClass, handlerClass);
        Object signal = signalClass.getConstructor(String.class).newInstance(sig.toUpperCase());
        boolean ours = originals.containsKey(sig);
        if (mode == 0) {
            if (ours) {
                handle.invoke(null, signal, originals.remove(sig));
                modes.remove(sig);
            }
            return;
        }
        modes.put(sig, mode);
        if (ours) return;
        InvocationHandler ih = (Object proxy, Method method, Object[] args) -> {
            switch (method.getName()) {
                case "handle":
                    Integer cur = modes.get(sig);
                    if (sig.equals("tstp")) {
                        if (cur != null && cur == 2) stopQueued.set(true);
                        stopRequests.incrementAndGet();
                    } else if (sig.equals("cont")) continues.incrementAndGet();
                    if (cur != null && cur == 2) queue.offer(sig);
                    return null;
                case "hashCode": return System.identityHashCode(proxy);
                case "equals": return proxy == args[0];
                case "toString": return "scm-signal-handler";
                default: return null;
            }
        };
        Object handler = Proxy.newProxyInstance(handlerClass.getClassLoader(),
                                                new Class<?>[] { handlerClass }, ih);
        originals.put(sig, handle.invoke(null, signal, handler));
    }

    /** Stop the process group, this process last and by the signal's default
     *  action: only that lets the system drop it where no shell could continue
     *  the program. */
    private static synchronized boolean suspend() {
        if (System.getProperty("os.name", "").toLowerCase().startsWith("windows")) return false;
        try {
            Integer stopMode = modes.get("tstp");
            Integer contMode = modes.get("cont");
            install("tstp", 1);
            if (contMode == null) install("cont", 1);
            long seen = stopRequests.get();
            // it stops itself with the group: not to be waited for
            startKill("0");
            // ours is dropped, but must have come
            for (int i = 0; i < 1000 && stopRequests.get() == seen; i++) Thread.sleep(2);
            install("tstp", 0);
            // Signal.raise takes only signals with a handler
            long continued = continues.get();
            startKill(Long.toString(ProcessHandle.current().pid())).waitFor();
            // Stopped here, until CONT comes; it does not if the system dropped
            // the signal. Rounds, not the clock, which goes on while stopped
            for (int i = 0; i < 100 && continues.get() == continued; i++) Thread.sleep(2);
            stopQueued.set(false);
            if (stopMode != null) install("tstp", stopMode);
            if (contMode == null) install("cont", 0);
            // the size of the terminal may have changed meanwhile
            TerminalState.resized();
            return true;
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            return false;
        } catch (Exception e) {
            return false;
        }
    }

    private static Process startKill(String target) throws java.io.IOException {
        return new ProcessBuilder("kill", "-s", "TSTP", target)
            .redirectErrorStream(true)
            .redirectOutput(ProcessBuilder.Redirect.DISCARD)
            .start();
    }
}
