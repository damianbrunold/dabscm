package scheme.primitives;

import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.util.HashMap;
import java.util.concurrent.ConcurrentHashMap;
import java.util.Map;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;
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
    static final String[] NAMES = { "int", "term", "hup", "usr1", "usr2" };
    private static final LinkedBlockingQueue<String> queue = new LinkedBlockingQueue<>();
    private static final Map<String, Object> originals = new HashMap<>();
    private static final Map<String, Integer> modes = new ConcurrentHashMap<>();

    private final String name;

    public PrimitiveSignal(String name) {
        this.name = name;
    }

    @Override
    public String name() { return name; }

    @Override
    public String info() {
        if (name.equals("%signal-wait"))
            return "Syntax: (%signal-wait timeout-ms)\n" +
                   "Library: (scm system)\n" +
                   "Description: Waits for a signal caught by %signal-handler-set! and returns its\n" +
                   "  name ('int, 'term, 'hup, 'usr1, 'usr2), or #f after timeout-ms milliseconds\n" +
                   "  (#f: no limit). Internal: set-signal-handler! calls it.\n" +
                   "Example:\n" +
                   "  (%signal-wait 1000) => hup";
        return "Syntax: (%signal-handler-set! signal mode)\n" +
               "Library: (scm system)\n" +
               "Description: Sets what a signal ('int, 'term, 'hup, 'usr1, 'usr2) does: 'default\n" +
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
        if (name.equals("%signal-wait")) {
            checkArgs(pos, arguments, 1, 1);
            try {
                String s;
                if (arguments[0] == Value.F) {
                    s = queue.take();
                } else {
                    long ms = IntegerMath.toLong(arguments[0]);
                    s = queue.poll(Math.max(0, ms), TimeUnit.MILLISECONDS);
                }
                return s == null ? Value.F : Value.intern(s);
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
                return Value.F;
            }
        }
        checkArgs(pos, arguments, 2, 2);
        int i = signalIndex(arguments[0]);
        if (i < 0)
            throw new SchemeError(pos, "%signal-handler-set!: expected 'int, 'term, 'hup, 'usr1 or 'usr2");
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
}
