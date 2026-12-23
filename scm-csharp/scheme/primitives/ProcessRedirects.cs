using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Threading.Tasks;

namespace scheme;

// The redirection options of run-program and start-program: 'stdin <string>,
// 'stdin-file <path>, 'stdout <path>, 'stderr <path> or 'stdout, 'append #t.
// .NET cannot hand a file to the child as its stream, so a redirected stream
// is a pipe that a task copies as the data comes (the file is written while
// the program runs, as on the JVM and natively).
internal sealed class ProcessRedirects
{
    private string? stdinText;
    private string? stdinFile;
    private string? stdoutFile;
    private string? stderrFile;
    private bool stderrToStdout;
    private bool append;
    // 'stdin 'pipe, 'stdout 'pipe, 'stderr 'pipe: ports for the caller
    private bool pipeStdin, pipeStdout, pipeStderr;
    private object options = Value.NIL;
    private readonly List<Task> pumps = new();
    private readonly object writeLock = new();

    public static ProcessRedirects Parse(object options)
    {
        var r = new ProcessRedirects();
        r.options = options;
        if (options == Value.NIL) return r;
        r.append = !PrimitiveGetProperty.GetProperty(options, "append", Value.F).Equals(Value.F);
        var v = PrimitiveGetProperty.GetProperty(options, "stdin", Value.F);
        if (IsPipe(v)) r.pipeStdin = true;
        else if (!v.Equals(Value.F)) r.stdinText = new string(Value.AsString(v));
        v = PrimitiveGetProperty.GetProperty(options, "stdin-file", Value.F);
        if (!v.Equals(Value.F)) r.stdinFile = new string(Value.AsString(v));
        v = PrimitiveGetProperty.GetProperty(options, "stdout", Value.F);
        if (IsPipe(v)) r.pipeStdout = true;
        else if (!v.Equals(Value.F)) r.stdoutFile = new string(Value.AsString(v));
        v = PrimitiveGetProperty.GetProperty(options, "stderr", Value.F);
        if (IsPipe(v)) r.pipeStderr = true;
        else if (Value.IsSymbol(v) && Value.AsSymbol(v) == "stdout") r.stderrToStdout = true;
        else if (!v.Equals(Value.F)) r.stderrFile = new string(Value.AsString(v));
        return r;
    }

    // The value 'pipe of 'stdin, 'stdout or 'stderr (start-program only)
    public static bool IsPipe(object v) => Value.IsSymbol(v) && Value.AsSymbol(v) == "pipe";

    public bool WantsPipe => pipeStdin || pipeStdout || pipeStderr;

    // Is the pipe of stream binary: 'binary #t (all pipes) or 'binary with a
    // list of stream names that holds it
    private bool BinaryFor(string stream)
    {
        if (options == Value.NIL) return false;
        var v = PrimitiveGetProperty.GetProperty(options, "binary", Value.F);
        if (v.Equals(Value.F)) return false;
        if (v == Value.NIL || Value.IsPair(v))
        {
            for (object l = v; l != Value.NIL; l = Value.AsPair(l).cdr)
            {
                var x = Value.AsPair(l).car;
                if (Value.IsSymbol(x) && Value.AsSymbol(x) == stream) return true;
            }
            return false;
        }
        return true;
    }

    private static readonly UTF8Encoding Utf8 = new UTF8Encoding(false);

    private object InputPort(Stream s, string stream, string name) =>
        BinaryFor(stream)
            ? new BinaryInputStream(s, false)
            : new TextStream(new StreamReader(s, Utf8, false), name);

    // After the start: the ports onto the pipes the options ask for
    public void AttachPipes(Process proc, SchemeProcess sp)
    {
        if (pipeStdin)
        {
            var s = proc.StandardInput.BaseStream;
            sp.stdinPort = BinaryFor("stdin")
                ? new BinaryOutputStream(s)
                : new TextOutputStream(new StreamWriter(s, Utf8) { AutoFlush = false });
        }
        if (pipeStdout)
        {
            Stream s = proc.StandardOutput.BaseStream;
            if (stderrToStdout)
            {
                // stdout and stderr into one pipe of our own, as on POSIX
                var server = new System.IO.Pipes.AnonymousPipeServerStream(System.IO.Pipes.PipeDirection.Out);
                var client = new System.IO.Pipes.AnonymousPipeClientStream(
                    System.IO.Pipes.PipeDirection.In, server.ClientSafePipeHandle);
                pumps.Add(Pump(s, server, 2));
                pumps.Add(Pump(proc.StandardError.BaseStream, server, 2));
                s = client;
            }
            sp.stdoutPort = InputPort(s, "stdout", "{process stdout}");
        }
        if (pipeStderr)
            sp.stderrPort = InputPort(proc.StandardError.BaseStream, "stderr", "{process stderr}");
    }

    // stdout and stderr go to one place, in the order they are written. .NET
    // makes a pipe for each and what is read from two pipes has lost its
    // order, so on POSIX a sh sends stderr to stdout's pipe and then becomes
    // the program (exec: the pid stays). Null on Windows, where the two are
    // joined as they come, and for a program not found (the start reports it).
    public static (string, List<string>)? OnePipeCommand(string cmd, List<string> args)
    {
        if (OperatingSystem.IsWindows()) return null;
        var path = Resolve(cmd);
        if (path == null) return null;
        var all = new List<string> { "-c", "exec \"$0\" \"$@\" 2>&1", path };
        all.AddRange(args);
        return ("/bin/sh", all);
    }

    // The file Process.Start would run for cmd: relative to the current
    // directory (not the child's), else from PATH
    private static string? Resolve(string cmd)
    {
        if (cmd.Length == 0) return null;
        var here = Path.GetFullPath(cmd);
        if (IsExecutable(here)) return here;
        if (cmd.Contains('/')) return null;
        foreach (var dir in (Environment.GetEnvironmentVariable("PATH") ?? "").Split(Path.PathSeparator))
        {
            if (dir.Length == 0) continue;
            var f = Path.GetFullPath(Path.Combine(dir, cmd));
            if (IsExecutable(f)) return f;
        }
        return null;
    }

    private static bool IsExecutable(string path)
    {
        const UnixFileMode x = UnixFileMode.UserExecute | UnixFileMode.GroupExecute | UnixFileMode.OtherExecute;
        return !OperatingSystem.IsWindows() && File.Exists(path) && (File.GetUnixFileMode(path) & x) != 0;
    }

    // 'stderr 'stdout
    public bool JoinsStderr => stderrToStdout;

    // The program was started by OnePipeCommand: its stderr is in stdout's pipe
    public void StderrIsJoined() => stderrToStdout = false;

    // start-program's 'log-file takes stdout and stderr
    public void DropOutput()
    {
        stdoutFile = null;
        stderrFile = null;
        stderrToStdout = false;
    }

    public bool RedirectsStdin => stdinText != null || stdinFile != null;

    // Sets the streams the options name to pipes
    public void Apply(ProcessStartInfo psi)
    {
        if (RedirectsStdin || pipeStdin) psi.RedirectStandardInput = true;
        if (stdoutFile != null || pipeStdout) psi.RedirectStandardOutput = true;
        if (stderrFile != null || stderrToStdout || pipeStderr) psi.RedirectStandardError = true;
    }

    private FileStream Output(string path) =>
        new FileStream(path, append ? FileMode.Append : FileMode.Create, FileAccess.Write, FileShare.ReadWrite);

    // After the start: the tasks feeding stdin and copying the output
    public void Start(Process proc)
    {
        if (stdinText != null || stdinFile != null)
        {
            var input = proc.StandardInput.BaseStream;
            string? text = stdinText;
            string? file = stdinFile;
            pumps.Add(Task.Run(() =>
            {
                try
                {
                    if (text != null)
                    {
                        var bytes = new UTF8Encoding(false).GetBytes(text);
                        input.Write(bytes, 0, bytes.Length);
                    }
                    else
                    {
                        using var f = new FileStream(file!, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
                        f.CopyTo(input);
                    }
                }
                catch (IOException) { /* the child did not read all of it */ }
                finally
                {
                    try { input.Close(); } catch (IOException) { }
                }
            }));
        }
        Stream? outTarget = null;
        if (stdoutFile != null)
        {
            outTarget = Output(stdoutFile);
            pumps.Add(Pump(proc.StandardOutput.BaseStream, outTarget, stderrToStdout ? 2 : 1));
        }
        if (stderrFile != null)
        {
            pumps.Add(Pump(proc.StandardError.BaseStream, Output(stderrFile), 1));
        }
        else if (stderrToStdout && !pipeStdout)
        {
            var target = outTarget ?? Console.OpenStandardOutput();
            pumps.Add(Pump(proc.StandardError.BaseStream, target, outTarget != null ? 2 : 0));
        }
    }

    // users: how many pumps write to target (closed by the last), 0: never closed
    private int sharedUsers = 0;

    private Task Pump(Stream from, Stream to, int users)
    {
        if (users == 2) sharedUsers = 2;
        return Task.Run(() =>
        {
            var buf = new byte[8192];
            try
            {
                int n;
                while ((n = from.Read(buf, 0, buf.Length)) > 0)
                {
                    lock (writeLock)
                    {
                        to.Write(buf, 0, n);
                        to.Flush();
                    }
                }
            }
            catch (IOException) { }
            finally
            {
                lock (writeLock)
                {
                    if (users == 1) to.Dispose();
                    else if (users == 2 && --sharedUsers == 0) to.Dispose();
                }
            }
        });
    }

    // run-program: the output is complete when the program has ended
    public void Wait(int timeoutMs = -1)
    {
        try { Task.WaitAll(pumps.ToArray(), timeoutMs); } catch (AggregateException) { }
    }

    // start-program's 'new-group #t on POSIX: the program runs in a process
    // group of its own (perl's setpgrp, else setsid, then exec: the pid stays
    // the program's), so that Ctrl+C at the terminal does not reach it. On
    // Windows ProcessStartInfo.CreateNewProcessGroup does it.
    public static (string, List<string>) NewGroupCommand(string cmd, List<string> args)
    {
        bool hasSep = cmd.Contains('/');
        if (hasSep ? !File.Exists(cmd) : FindExecutable(cmd) == null)
            throw new InvalidOperationException("Cannot run program \"" + cmd + "\": not found");
        var all = new List<string>();
        string prog;
        if (FindExecutable("perl") != null)
        {
            prog = "perl";
            all.Add("-e");
            all.Add("setpgrp(0, 0); exec { $ARGV[0] } @ARGV; print STDERR \"$ARGV[0]: $!\\n\"; exit 127");
            all.Add("--");
        }
        else if (FindExecutable("setsid") != null)
        {
            prog = "setsid";
        }
        else
        {
            throw new InvalidOperationException("'new-group needs perl or setsid");
        }
        all.Add(cmd);
        all.AddRange(args);
        return (prog, all);
    }

    private static string? FindExecutable(string prog)
    {
        var path = Environment.GetEnvironmentVariable("PATH");
        if (path == null) return null;
        foreach (var dir in path.Split(Path.PathSeparator))
        {
            if (dir.Length == 0) continue;
            var f = Path.Combine(dir, prog);
            if (File.Exists(f)) return f;
        }
        return null;
    }
}
