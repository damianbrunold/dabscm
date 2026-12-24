using scheme;
using System.Reflection;

namespace schemerepl;

static class InteractiveRepl
{
    public static void Run(Scheme scheme)
    {
        var term = new Terminal();
        if (!term.CanRaw()) { RunCooked(scheme); return; }
        term.EnsureVt();
        string? histFile = HistoryPath();
        var history = new History(histFile);
        var provider = new SchemeCompletionProvider(scheme);
        var editor = new LineEditor(term, history, provider);
        while (true)
        {
            string? input;
            try { input = editor.ReadSexp("> "); }
            catch (Exception) { break; }
            if (input == null) break; // EOF
            if (string.IsNullOrWhiteSpace(input)) continue;
            try
            {
                var v = scheme.EvalString(input, "{stdin}");
                Console.WriteLine(Value.PrintRep(v));
            }
            catch (SchemeError e) { e.PrintStackTrace(); }
        }
    }

    public static void RunCooked(Scheme scheme)
    {
        var stdin = new TextStream(Console.In, "{stdin}");
        var interactive = !Console.IsInputRedirected;
        if (interactive) { Console.Write("> "); Console.Out.Flush(); }
        while (true)
        {
            try
            {
                var expr = scheme.Read(stdin);
                if (expr.Equals(Value.EOF)) break;
                var v = scheme.Eval(expr);
                Console.WriteLine(Value.PrintRep(v));
            }
            catch (SchemeError e) { e.PrintStackTrace(); }
            if (interactive) { Console.Write("> "); Console.Out.Flush(); }
        }
    }

    // REPL loop for Emacs/Geiser. Unlike RunCooked, the prompt is always
    // emitted (even when stdin is a pipe) because Geiser detects readiness by
    // matching the "> " prompt, and results are written with their machine
    // representation so Geiser can read the retort alist back.
    public static void RunGeiser(Scheme scheme)
    {
        var stdin = new TextStream(Console.In, "{stdin}");
        // Ctrl+C (SIGINT) interrupts an evaluation (an error "interrupted"),
        // and is ignored while the REPL waits for input
        var interrupt = new PrimitiveInterrupt("set-interrupt-handler!");
        interrupt.Apply(null, new object[] { Value.Intern("ignore") });
        Console.Write("> "); Console.Out.Flush();
        while (true)
        {
            try
            {
                var expr = scheme.Read(stdin);
                if (expr.Equals(Value.EOF)) break;
                object v;
                interrupt.Apply(null, new object[] { Value.Intern("raise") });
                try
                {
                    v = scheme.Eval(expr);
                }
                finally
                {
                    interrupt.Apply(null, new object[] { Value.Intern("ignore") });
                }
                // the procedures a typed form defines, for geiser:autodoc
                try
                {
                    scheme.Eval(new Pair(Value.Intern("geiser:note-form"),
                        new Pair(new Pair(Value.Intern("quote"), new Pair(expr, Value.NIL)), Value.NIL)));
                }
                catch (SchemeError) { }
                Console.WriteLine(Value.PrintRep(v));
            }
            catch (SchemeError e) { e.PrintStackTrace(); }
            Console.Out.Flush();
            Console.Write("> "); Console.Out.Flush();
        }
    }

    private static string? HistoryPath()
    {
        var custom = Environment.GetEnvironmentVariable("DABSCM_HISTORY");
        if (!string.IsNullOrEmpty(custom)) return custom;
        var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        if (string.IsNullOrEmpty(home)) return null;
        return Path.Combine(home, ".dabscm-history");
    }
}

class SchemeRepl
{
    /// <summary>
    /// The Scheme code that runs a built-in tool on script-arguments and
    /// returns its exit code, or null if name is not a built-in tool.
    /// </summary>
    static string BuiltinTool(string name)
    {
        switch (name)
        {
            case "new-app": return "(import (scm scaffold)) (new-app-command script-arguments)";
            case "fmt": return "(import (scm source format)) (fmt-command script-arguments)";
            case "lint": return "(import (scm source lint)) (lint-command script-arguments)";
            case "install": return "(import (scm package)) (install-command script-arguments)";
            case "update": return "(import (scm package)) (update-command script-arguments)";
            case "remove": return "(import (scm package)) (remove-command script-arguments)";
            case "pkg": return "(import (scm package)) (pkg-command script-arguments)";
            case "help":
            case "--help":
            case "-h": return "(import (scm help)) (help-command script-arguments)";
            default: return null;
        }
    }

    static int Main(string[] args)
    {
        try
        {
            if (args.Contains("--strict"))
            {
                Scheme.StrictImports = true;
                args = args.Where(a => a != "--strict").ToArray();
            }
            bool sysadmin = args.Contains("--sysadmin");
            if (sysadmin)
            {
                args = args.Where(a => a != "--sysadmin").ToArray();
            }
            bool geiser = args.Contains("--geiser");
            if (geiser)
            {
                args = args.Where(a => a != "--geiser").ToArray();
            }
            Scheme.CommandLineArgs = args;
            if (geiser)
            {
                try
                {
                    var scheme = Scheme.ForRepl();
                    scheme.EvalString("(import (scm geiser))", "{geiser}");
                    InteractiveRepl.RunGeiser(scheme);
                }
                catch (SchemeError e)
                {
                    e.PrintStackTrace();
                }
                return 0;
            }
            if (args.Length > 0 && (args[0] == "--version" || args[0] == "-v"))
            {
                var version = Assembly.GetExecutingAssembly().GetName().Version?.ToString(3) ?? "unknown";
                Console.WriteLine(version);
                return 0;
            }
            if (args.Length >= 2 && args[0] == "-e")
            {
                try
                {
                    var scheme = Scheme.ForMinimal();
                    var result = scheme.EvalString(args[1], "{-e}");
                    Console.WriteLine(Value.PrintRep(result));
                }
                catch (SchemeError e)
                {
                    e.PrintStackTrace();
                    return 1;
                }
                return 0;
            }
            else if (args.Length >= 2 && args[0] == "-b")
            {
                try
                {
                    var scheme = Scheme.ForProgram();
                    var result = scheme.EvalString(args[1], "{-b}");
                    Console.WriteLine(Value.PrintRep(result));
                }
                catch (SchemeError e)
                {
                    e.PrintStackTrace();
                    return 1;
                }
                return 0;
            }
            else if (args.Length >= 2 && args[0] == "-f")
            {
                try
                {
                    var scheme = Scheme.ForRepl();
                    var result = scheme.EvalString(args[1], "{-f}");
                    Console.WriteLine(Value.PrintRep(result));
                }
                catch (SchemeError e)
                {
                    e.PrintStackTrace();
                    return 1;
                }
                return 0;
            }
            else if (args.Length == 1 &&
                     (args[0] == "-e" || args[0] == "-b" || args[0] == "-f"))
            {
                try
                {
                    Scheme scheme;
                    if (args[0] == "-f") scheme = Scheme.ForRepl();
                    else if (args[0] == "-b") scheme = Scheme.ForProgram();
                    else scheme = Scheme.ForMinimal();
                    InteractiveRepl.Run(scheme);
                }
                catch (SchemeError e)
                {
                    e.PrintStackTrace();
                }
            }
            else if (args.Length > 0)
            {
                try
                {
                    var script = args[0];
                    var scheme = sysadmin ? Scheme.ForSysadmin() : Scheme.ForProgram();
                    object arguments = Value.NIL;
                    for (int i = args.Length - 1; i >= 1; i--)
                    {
                        arguments = new Pair(args[i].ToCharArray(), arguments);
                    }
                    scheme.Bind("script-name", script.ToCharArray());
                    scheme.Bind("script-arguments", arguments);
                    // Built-in tools (`scm new-app ...`, `scm fmt ...`,
                    // `scm lint ...`, `scm install ...`), unless there is a script
                    // (a file, not a directory) of that name.
                    var tool = BuiltinTool(script);
                    var result = tool != null && !System.IO.File.Exists(script)
                        ? scheme.EvalString(tool, "{" + script + "}")
                        : scheme.EvalFile(script);
                    //scheme.DumpCallCounts();
                    // A deferred exit code (set via set-exit-code!) takes
                    // precedence so a script can signal failure without
                    // terminating; otherwise an integer result is the code.
                    if (Scheme.PendingExitCode != 0)
                    {
                        return Scheme.PendingExitCode;
                    }
                    if (Value.IsInteger(result))
                    {
                        return (int) Value.AsInteger(result);
                    }
                }
                catch (SchemeError e)
                {
                    e.PrintStackTrace();
                    return 1;
                }
            }
            else
            {
                try
                {
                    var scheme = sysadmin ? Scheme.ForSysadmin() : Scheme.ForRepl();
                    InteractiveRepl.Run(scheme);
                }
                catch (SchemeError e)
                {
                    e.PrintStackTrace();
                }
            }

            return 0;
        }
        finally
        {
            Console.Out.Flush();
        }
    }
}
