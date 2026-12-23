package scheme.primitives;
import scheme.*;

public class PrimitiveKill extends Primitive {
    static final String[] SIGNALS = { "term", "kill", "int", "hup", "quit", "usr1", "usr2", "stop", "tstp", "cont" };

    // Java sends only TERM and KILL to another process: the others go
    // through kill(1), or sun.misc.Signal.raise for this process
    private static Object sendSignal(long pid, String sig) {
        if (System.getProperty("os.name", "").toLowerCase().startsWith("windows")) return Value.F;
        if (pid == ProcessHandle.current().pid() && !sig.equals("stop")) {
            try {
                Class<?> c = Class.forName("sun.misc.Signal");
                Object s = c.getConstructor(String.class).newInstance(sig.toUpperCase());
                c.getMethod("raise", c).invoke(null, s);
                return Value.T;
            } catch (Throwable t) {
                // a signal the JVM keeps (QUIT): kill(1)
            }
        }
        try {
            Process p = new ProcessBuilder("kill", "-s", sig.toUpperCase(), Long.toString(pid))
                .redirectErrorStream(true)
                .redirectOutput(ProcessBuilder.Redirect.DISCARD)
                .start();
            return p.waitFor() == 0 ? Value.T : Value.F;
        } catch (Exception e) {
            return Value.F;
        }
    }
    @Override
    public String name() { return "kill"; }

    @Override
    public String info() {
        return "Syntax: (kill pid [force?-or-signal])\n" +
               "Library: (scm system)\n" +
               "Description: Sends a termination request to the process with the given\n" +
               "  pid. With force? = #f (default) requests a normal termination\n" +
               "  (SIGTERM on Unix); with force? = #t kills forcefully (SIGKILL on Unix).\n" +
               "  A symbol instead sends that signal: 'term, 'kill, 'int, 'hup, 'quit,\n" +
               "  'usr1, 'usr2, 'stop, 'tstp or 'cont (on Windows only 'term and 'kill).\n" +
               "  Returns #t if the request was delivered, #f if the process does not\n" +
               "  exist or the caller lacks permission to signal it.\n" +
               "Example:\n" +
               "  (kill 12345)        ; graceful\n" +
               "  (kill 12345 #t)     ; force\n" +
               "  (kill 12345 'hup)   ; reload";
    }

    @Override
    public Object apply(SourcePos pos, Object[] arguments) {
        checkArgs(pos, arguments, 1, 2);
        long pid = IntegerMath.toLong(arguments[0]);
        String sig = arguments.length > 1 && Value.isSymbol(arguments[1])
            ? Value.asSymbol(arguments[1]) : null;
        if (sig != null && !java.util.Arrays.asList(SIGNALS).contains(sig))
            throw new SchemeError(pos, "kill: unknown signal: " + sig);
        boolean force = sig != null ? sig.equals("kill")
                                    : arguments.length > 1 && arguments[1] != Value.F;
        if (sig != null && !sig.equals("term") && !sig.equals("kill"))
            return sendSignal(pid, sig);
        var h = ProcessHandle.of(pid);
        if (!h.isPresent()) return Value.F;
        try {
            boolean ok = force ? h.get().destroyForcibly() : h.get().destroy();
            return ok ? Value.T : Value.F;
        } catch (Exception e) {
            return Value.F;
        }
    }
}
