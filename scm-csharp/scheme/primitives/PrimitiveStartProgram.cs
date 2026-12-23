using System;
using System.Diagnostics;
using System.IO;
using System.Threading.Tasks;
using System.Runtime.InteropServices;

namespace scheme;

public class PrimitiveStartProgram : Primitive
{
    public override string Name() => "start-program";

    public override string Info() =>
        "Syntax: (start-program cmd-and-args [options])\n" +
        "Library: (scm system)\n" +
        "Description: Starts an external program without waiting for it to finish " +
        "and returns a process handle (a native value). cmd-and-args is a list " +
        "(program arg1 arg2 ...). options is an alist with optional keys: " +
        "'work-dir <path>, 'log-file <path> (redirects stdout+stderr to this file), " +
        "'env <alist of (name value) string pairs added to the child environment>, " +
        "'stdin <string> (the text the program reads; else a private stdin with nothing to read), " +
        "'stdin-file <path>, 'stdout <path>, 'stderr <path>, 'stderr 'stdout (stderr goes where stdout goes), " +
               "'stdin 'pipe, 'stdout 'pipe, 'stderr 'pipe (a pipe the parent writes or reads through the ports of " +
               "process-stdin, process-stdout and process-stderr; UTF-8 text ports, binary ports with 'binary #t or 'binary with a list of the stream names, e.g. '(stdout)), " +
        "'append #t (the files are appended to), 'new-group #t (the program runs in a process group of its own, " +
        "so that Ctrl+C at the terminal does not reach it; on Windows the program ignores Ctrl+C; " +
        "the JVM cannot do this on Windows). " +
        "Use process-pid, process-kill, process-wait, process-alive? on the handle.\n" +
        "Example:\n" +
        "  (define p (start-program '(\"sleep\" \"30\")))\n" +
        "  (process-kill p)\n" +
        "  (process-wait p)";

    [DllImport("kernel32.dll")]
    private static extern IntPtr GetConsoleWindow();

    public override object Apply(SourcePos? pos, object[] arguments)
    {
        CheckArgs(pos, arguments, 1, 2);
        Pair cmdline = Value.AsPair(arguments[0]);
        object options = arguments.Length > 1 ? arguments[1] : Value.NIL;

        string cmd = new String(Value.AsString(cmdline.car));
        var args = new System.Collections.Generic.List<string>();
        object p = cmdline.cdr;
        while (p != Value.NIL)
        {
            var pp = Value.AsPair(p);
            args.Add(new String(Value.AsString(pp.car)));
            p = pp.cdr;
        }

        try
        {
            bool newGroup = options != Value.NIL
                && !PrimitiveGetProperty.GetProperty(options, "new-group", Value.F).Equals(Value.F);
            if (newGroup && !OperatingSystem.IsWindows())
                (cmd, args) = ProcessRedirects.NewGroupCommand(cmd, args);
            var redirects = ProcessRedirects.Parse(options);
            bool toLog = options != Value.NIL
                && !PrimitiveGetProperty.GetProperty(options, "log-file", Value.F).Equals(Value.F);
            bool onePipe = false;
            if ((toLog || redirects.JoinsStderr)
                && ProcessRedirects.OnePipeCommand(cmd, args) is var (sh, shArgs))
            {
                (cmd, args) = (sh, shArgs);
                onePipe = true;
                redirects.StderrIsJoined();
            }
            var psi = ProcUtil.CreateStartInfo(cmd, args);
            psi.UseShellExecute = false;
            if (newGroup && OperatingSystem.IsWindows())
                psi.CreateNewProcessGroup = true;
            // Mirror the JDK: suppress a console window only when we have no
            // console ourselves. With one, the child shares it and so receives
            // Ctrl+C / Ctrl+Break like the rest of the console group — as child
            // processes of the Java implementation (and on POSIX, the foreground
            // process group) do. CreateNoWindow gave it a hidden console of its
            // own, so it never saw Ctrl+C at all.
            psi.CreateNoWindow = !RuntimeInformation.IsOSPlatform(OSPlatform.Windows)
                                 || GetConsoleWindow() == IntPtr.Zero;
            // Give the child a private stdin pipe, as the JDK's ProcessBuilder
            // does by default. Inheriting our console input let children (and
            // their descendants) steal keystrokes and, on Windows, where the
            // input mode belongs to the shared console, switch line/echo mode
            // back on under a terminal-raw! UI. The pipe is left open (not
            // closed) so programs that exit on stdin EOF keep running.
            psi.RedirectStandardInput = true;

            string? logfile = null;
            if (options != Value.NIL)
            {
                var workdirVal = PrimitiveGetProperty.GetProperty(options, "work-dir", Value.F);
                if (!workdirVal.Equals(Value.F))
                    psi.WorkingDirectory = new String(Value.AsString(workdirVal));

                var logfileVal = PrimitiveGetProperty.GetProperty(options, "log-file", Value.F);
                if (!logfileVal.Equals(Value.F))
                {
                    logfile = new String(Value.AsString(logfileVal));
                    psi.RedirectStandardOutput = true;
                    psi.RedirectStandardError = !onePipe;
                }

                ProcessEnvUtil.Apply(psi, options);
            }
            bool append = options != Value.NIL
                && !PrimitiveGetProperty.GetProperty(options, "append", Value.F).Equals(Value.F);
            if (logfile != null) redirects.DropOutput();
            redirects.Apply(psi);

            var proc = new Process();
            proc.StartInfo = psi;

            var sp = new SchemeProcess(proc);
            var readingStarted = new System.Threading.ManualResetEventSlim(false);

            if (logfile != null)
            {
                var writer = new StreamWriter(
                    new FileStream(logfile, append ? FileMode.Append : FileMode.Create, FileAccess.Write, FileShare.Read))
                    { AutoFlush = true };
                sp.AttachLog(writer);
                proc.OutputDataReceived += (s, e) => { if (e.Data != null) sp.WriteLogLine(e.Data); };
                proc.ErrorDataReceived  += (s, e) => { if (e.Data != null) sp.WriteLogLine(e.Data); };
                // Release the log handle if the child exits on its own (crash or
                // self-stop), so the supervisor never keeps the file open behind
                // an instance it no longer tracks. process-kill / process-wait
                // close it on the explicit-stop path; this covers the rest.
                proc.EnableRaisingEvents = true;
                // After the output still in the pipes (the async handlers
                // see it after the exit; closing at once lost the last lines).
                // A child that exits at once can fire Exited before the reads
                // below have begun; WaitForExit then does not wait for the
                // pipes, so wait for the reads to start first.
                proc.Exited += (s, e) => Task.Run(() =>
                {
                    readingStarted.Wait(2000);
                    Task.Run(() => proc.WaitForExit()).Wait(2000);
                    sp.CloseLog();
                });
            }

            proc.Start();

            if (logfile != null)
            {
                proc.BeginOutputReadLine();
                if (!onePipe) proc.BeginErrorReadLine();
                readingStarted.Set();
            }
            redirects.Start(proc);
            redirects.AttachPipes(proc, sp);
            sp.redirects = redirects;

            // On Windows, contain the whole descendant tree in a kill-on-close
            // Job Object so process-kill can take it down atomically (the
            // entireProcessTree walk otherwise misses reloader grandchildren).
            // On failure jobHandle stays Zero and process-kill falls back.
            if (RuntimeInformation.IsOSPlatform(OSPlatform.Windows))
            {
                try { sp.jobHandle = WindowsJobObject.CreateAndAssign(proc.Handle); }
                catch { /* fall back to Kill(entireProcessTree) on stop */ }
            }

            return new NativeValue(sp);
        }
        catch (Exception e)
        {
            throw new SchemeError(pos, "start-program: " + e.Message);
        }
    }
}
