using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Runtime.InteropServices;

namespace scheme;

// %signal-handler-set! and %signal-wait, under set-signal-handler! in
// (scm system). A caught signal is queued; a thread of the library waits
// for it and calls the Scheme handler. PosixSignalRegistration cancels the
// default action ('ignore and 'catch); 'default disposes it. SIGUSR1 and
// SIGUSR2 have no PosixSignal value: their raw numbers are used.
public class PrimitiveSignal : Primitive
{
    internal static readonly string[] Names = { "int", "term", "hup", "usr1", "usr2" };
    private static readonly BlockingCollection<string> queue = new();
    private static readonly Dictionary<string, PosixSignalRegistration> registrations = new();
    private static readonly ConcurrentDictionary<string, int> modes = new();
    private static readonly object installLock = new();

    private readonly string name;

    public PrimitiveSignal(string name)
    {
        this.name = name;
    }

    public override string Name() => name;

    public override string Info()
    {
        if (name == "%signal-wait")
            return
                "Syntax: (%signal-wait timeout-ms)\n" +
                "Library: (scm system)\n" +
                "Description: Waits for a signal caught by %signal-handler-set! and returns its\n" +
                "  name ('int, 'term, 'hup, 'usr1, 'usr2), or #f after timeout-ms milliseconds\n" +
                "  (#f: no limit). Internal: set-signal-handler! calls it.\n" +
                "Example:\n" +
                "  (%signal-wait 1000) => hup";
        return
            "Syntax: (%signal-handler-set! signal mode)\n" +
            "Library: (scm system)\n" +
            "Description: Sets what a signal ('int, 'term, 'hup, 'usr1, 'usr2) does: 'default\n" +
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
            default: return null;
        }
    }

    public override object Apply(SourcePos? pos, object[] arguments)
    {
        if (name == "%signal-wait")
        {
            CheckArgs(pos, arguments, 1, 1);
            string? s;
            if (arguments[0].Equals(Value.F))
                s = queue.Take();
            else
            {
                long ms = Math.Max(0, Math.Min(int.MaxValue, IntegerMath.ToLong(arguments[0])));
                if (!queue.TryTake(out s, (int) ms)) s = null;
            }
            return s == null ? Value.F : Value.Intern(s);
        }
        CheckArgs(pos, arguments, 2, 2);
        string? sigName = Value.IsSymbol(arguments[0]) ? Value.AsSymbol(arguments[0]) : null;
        if (sigName == null || Array.IndexOf(Names, sigName) < 0)
            throw new SchemeError(pos, "%signal-handler-set!: expected 'int, 'term, 'hup, 'usr1 or 'usr2");
        string? modeName = Value.IsSymbol(arguments[1]) ? Value.AsSymbol(arguments[1]) : null;
        int mode = modeName == "default" ? 0 : modeName == "ignore" ? 1 : modeName == "catch" ? 2 : -1;
        if (mode < 0)
            throw new SchemeError(pos, "%signal-handler-set!: expected 'default, 'ignore or 'catch");
        PosixSignal? signal = SignalOf(sigName);
        if (signal == null) return Value.F;
        lock (installLock)
        {
            if (mode == 0)
            {
                modes.TryRemove(sigName, out _);
                if (registrations.Remove(sigName, out var r)) r.Dispose();
                return Value.T;
            }
            modes[sigName] = mode;
            if (registrations.ContainsKey(sigName)) return Value.T;
            try
            {
                string captured = sigName;
                registrations[sigName] = PosixSignalRegistration.Create(signal.Value, ctx =>
                {
                    ctx.Cancel = true;
                    if (modes.TryGetValue(captured, out int m) && m == 2) queue.Add(captured);
                });
            }
            catch (Exception)
            {
                modes.TryRemove(sigName, out _);
                return Value.F;
            }
        }
        return Value.T;
    }
}
