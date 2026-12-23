using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;

namespace scheme;

// %signal-handler-set! and %signal-wait, under set-signal-handler! in
// (scm system). A caught signal is queued; a thread of the library waits
// for it and calls the Scheme handler. PosixSignalRegistration cancels the
// default action ('ignore and 'catch); 'default disposes it. SIGUSR1 and
// SIGUSR2 have no PosixSignal value: their raw numbers are used.
public class PrimitiveSignal : Primitive
{
    internal static readonly string[] Names = { "int", "term", "hup", "usr1", "usr2", "tstp", "cont" };
    private static readonly BlockingCollection<string> queue = new();
    private static readonly Dictionary<string, PosixSignalRegistration> registrations = new();
    private static readonly ConcurrentDictionary<string, int> modes = new();
    private static readonly object installLock = new();
    // TSTP: how many arrived, and whether one is queued that still counts (none
    // from before the program was stopped and continued)
    private static long stopRequests;
    private static int stopQueued;

    [DllImport("libc", EntryPoint = "kill")]
    private static extern int Kill(int pid, int sig);
    [DllImport("libc", EntryPoint = "raise")]
    private static extern int Raise(int sig);
    private const int SIGWINCH = 28;

    private readonly string name;

    public PrimitiveSignal(string name)
    {
        this.name = name;
    }

    public override string Name() => name;

    public override string Info()
    {
        if (name == "suspend-program")
            return
                "Syntax: (suspend-program)\n" +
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
        if (name == "%signal-wait")
            return
                "Syntax: (%signal-wait timeout-ms)\n" +
                "Library: (scm system)\n" +
                "Description: Waits for a signal caught by %signal-handler-set! and returns its\n" +
                "  name ('int, 'term, 'hup, 'usr1, 'usr2, 'tstp, 'cont), or #f after timeout-ms milliseconds\n" +
                "  (#f: no limit). Internal: set-signal-handler! calls it.\n" +
                "Example:\n" +
                "  (%signal-wait 1000) => hup";
        return
            "Syntax: (%signal-handler-set! signal mode)\n" +
            "Library: (scm system)\n" +
            "Description: Sets what a signal ('int, 'term, 'hup, 'usr1, 'usr2, 'tstp, 'cont) does: 'default\n" +
            "  as at the start, 'ignore nothing, 'catch queues it for %signal-wait. Returns\n" +
            "  #f when the platform does not have the signal, else #t. Internal:\n" +
            "  set-signal-handler! calls it.\n" +
            "Example:\n" +
            "  (%signal-handler-set! 'hup 'catch) => #t";
    }

    internal static bool IsBsdLike =>
        RuntimeInformation.IsOSPlatform(OSPlatform.OSX) ||
        RuntimeInformation.IsOSPlatform(OSPlatform.FreeBSD);

    // The PosixSignal for a name, null when the platform does not have it
    private static PosixSignal? SignalOf(string sig)
    {
        bool windows = RuntimeInformation.IsOSPlatform(OSPlatform.Windows);
        switch (sig)
        {
            case "int": return PosixSignal.SIGINT;
            case "term": return PosixSignal.SIGTERM;
            case "hup": return windows ? null : PosixSignal.SIGHUP;
            case "usr1": return windows ? null : (PosixSignal) (IsBsdLike ? 30 : 10);
            case "usr2": return windows ? null : (PosixSignal) (IsBsdLike ? 31 : 12);
            case "tstp": return windows ? null : PosixSignal.SIGTSTP;
            case "cont": return windows ? null : PosixSignal.SIGCONT;
            default: return null;
        }
    }

    public override object Apply(SourcePos? pos, object[] arguments)
    {
        if (name == "suspend-program")
        {
            CheckArgs(pos, arguments, 0, 0);
            return Suspend() ? Value.T : Value.F;
        }
        if (name == "%signal-wait")
        {
            CheckArgs(pos, arguments, 1, 1);
            string? s;
            do
            {
                if (arguments[0].Equals(Value.F))
                    s = queue.Take();
                else
                {
                    long ms = Math.Max(0, Math.Min(int.MaxValue, IntegerMath.ToLong(arguments[0])));
                    if (!queue.TryTake(out s, (int) ms)) s = null;
                }
            } while (s == "tstp" && Interlocked.Exchange(ref stopQueued, 0) == 0);
            return s == null ? Value.F : Value.Intern(s);
        }
        CheckArgs(pos, arguments, 2, 2);
        string? sigName = Value.IsSymbol(arguments[0]) ? Value.AsSymbol(arguments[0]) : null;
        if (sigName == null || Array.IndexOf(Names, sigName) < 0)
            throw new SchemeError(pos, "%signal-handler-set!: expected 'int, 'term, 'hup, 'usr1, 'usr2, 'tstp or 'cont");
        string? modeName = Value.IsSymbol(arguments[1]) ? Value.AsSymbol(arguments[1]) : null;
        int mode = modeName == "default" ? 0 : modeName == "ignore" ? 1 : modeName == "catch" ? 2 : -1;
        if (mode < 0)
            throw new SchemeError(pos, "%signal-handler-set!: expected 'default, 'ignore or 'catch");
        PosixSignal? signal = SignalOf(sigName);
        if (signal == null) return Value.F;
        return Install(sigName, signal.Value, mode) ? Value.T : Value.F;
    }

    private static bool Install(string sigName, PosixSignal signal, int mode)
    {
        lock (installLock)
        {
            if (mode == 0)
            {
                modes.TryRemove(sigName, out _);
                if (registrations.Remove(sigName, out var r)) r.Dispose();
                return true;
            }
            modes[sigName] = mode;
            if (registrations.ContainsKey(sigName)) return true;
            try
            {
                string captured = sigName;
                registrations[sigName] = PosixSignalRegistration.Create(signal, ctx =>
                {
                    ctx.Cancel = true;
                    bool caught = modes.TryGetValue(captured, out int m) && m == 2;
                    if (captured == "tstp")
                    {
                        if (caught) Interlocked.Exchange(ref stopQueued, 1);
                        Interlocked.Increment(ref stopRequests);
                    }
                    if (caught) queue.Add(captured);
                });
            }
            catch (Exception)
            {
                modes.TryRemove(sigName, out _);
                return false;
            }
        }
        return true;
    }

    // Stop the process group, this process last and by the signal's default
    // action: only that lets the system drop it where no shell could continue
    // the program. raise sends it to this thread, so that it has taken effect,
    // and the program was continued, when it returns.
    private static bool Suspend()
    {
        if (RuntimeInformation.IsOSPlatform(OSPlatform.Windows)) return false;
        int tstp = IsBsdLike ? 18 : 20;
        lock (installLock)
        {
            int before = modes.TryGetValue("tstp", out int m) ? m : 0;
            if (!Install("tstp", PosixSignal.SIGTSTP, 1)) return false;
            long seen = Interlocked.Read(ref stopRequests);
            Kill(0, tstp);
            // ours is dropped, but must have come
            for (int i = 0; i < 1000 && Interlocked.Read(ref stopRequests) == seen; i++) Thread.Sleep(2);
            Install("tstp", PosixSignal.SIGTSTP, 0);
            Raise(tstp);
            Interlocked.Exchange(ref stopQueued, 0);
            if (before != 0) Install("tstp", PosixSignal.SIGTSTP, before);
            // the size of the terminal may have changed meanwhile
            Raise(SIGWINCH);
            return true;
        }
    }
}
