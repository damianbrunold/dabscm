using System.Text;

namespace scheme;

public class Modules
{
    private Dictionary<string, Module> modules = new();
    private Dictionary<string, string> moduleLoadPaths = new();
    // Bumped whenever modules/bindings are replaced wholesale
    // (RestoreFromSnapshot / ResetModules). GVAR/GSET cache the
    // resolved Cell together with the generation at the time of
    // caching; on a mismatch the cache is dropped and resolved again.
    public int CacheGeneration;
    // Bumped with every CacheGeneration of any Modules: the compiled code's
    // cache of global cells (Instruction.jitCell) checks it with one load.
    public static int Generation;
    // currentModule and loadingModules are per-thread so that, once the
    // bindings dict is shared across threads (step 3), threads can have
    // independent (module ...)/import state without racing. See
    // notes/threading-shared-bindings.md. The Default field is what
    // newly-arriving threads (i.e. threads that haven't set their own
    // value yet) see — established at construction / DeepClone time.
    //
    // The thread-local holds the module only weakly: a thread-local value
    // that strongly reaches its own ThreadLocal (Module -> bindings ->
    // primitives -> Modules -> currentModuleTLS) keeps that ThreadLocal
    // reachable from the thread's slots, so it is never finalized and every
    // pooled thread that ever ran an interpreter kept that whole interpreter
    // (modules, globals, data) alive after it was dropped. The strong
    // references live in this object instead (currentModules), so a current
    // module stays alive exactly as long as its Modules does.
    private readonly ThreadLocal<WeakReference<Module>?> currentModuleTLS = new();
    private readonly HashSet<Module> currentModules = new(ReferenceEqualityComparer.Instance);
    private Module currentModuleDefault = null!;
    private readonly ThreadLocal<HashSet<string>> loadingModules =
        new(() => new HashSet<string>());
    private Modules? snapshot;

    // Serializes library loading. Library load mutates `modules`,
    // `moduleLoadPaths`, and the per-module bindings dicts (via Bind/
    // ImportBinding). Now that Modules is shared across threads, two
    // threads importing the same library concurrently would race on
    // these mutations. The lock is reentrant (System.Threading.Monitor /
    // synchronized) so nested %load-module calls during transitive
    // imports are fine. See notes/threading-shared-bindings.md.
    public readonly object LoadLock = new();

    public Primitives primitives = null!;
    public IEvaluator? Evaluator { get; set; }

    private readonly BindingTable bindingTable;
    private readonly Dictionary<string, int> moduleScopes;

    public BindingTable BindingTable => bindingTable;

    public int GetModuleScope(string moduleName)
    {
        if (!moduleScopes.TryGetValue(moduleName, out int scope))
        {
            scope = ScopeSet.FreshScope();
            moduleScopes[moduleName] = scope;
        }
        return scope;
    }

    public int GetCurrentModuleScope()
        => GetModuleScope(GetCurrentModule().Name);

    public bool IsLoading(string name) => loadingModules.Value!.Contains(name);
    public void MarkLoading(string name) => loadingModules.Value!.Add(name);
    public void UnmarkLoading(string name) => loadingModules.Value!.Remove(name);
    
    public Modules()
    {
        this.bindingTable = new BindingTable();
        this.moduleScopes = new Dictionary<string, int>();
        var scm_core = new Module("scm core");
        this.modules["scm core"] = scm_core;
        this.currentModuleDefault = scm_core;
        SetCurrent(scm_core);

        this.primitives = new Primitives();
        this.primitives.Init(this);

        // Bootstrap: only bind primitives needed for library.scm to load
        scm_core.Bind("%module-export-bindings", primitives.GetPrimitive("%module-export-bindings"));
        scm_core.Bind("%load-module", primitives.GetPrimitive("%load-module"));
        scm_core.Bind("read", primitives.GetPrimitive("read"));

        // Register core form markers so they can be exported from (scm core)
        string[] coreFormKeywords = {
            "quote", "quasiquote", "if", "set!", "begin",
            "lambda", "define", "define-syntax",
            "let", "let*", "letrec", "letrec*",
            "let-syntax", "letrec-syntax", "cond-expand",
            "%primitive", "import", "define-library"
        };
        foreach (var name in coreFormKeywords)
            scm_core.Bind(name, new CoreFormMarker(name));

        // Register bootstrap primitives in the binding table
        int coreScope = GetModuleScope("scm core");
        var coreScopeSet = ScopeSet.Of(coreScope);
        foreach (string name in new[] { "%module-export-bindings", "%load-module", "read" })
        {
            bindingTable.Add(name, coreScopeSet,
                new ResolvedBinding(ResolvedBinding.Kind.Global,
                    "scm core:" + name, "scm core", name, name, null));
        }
    }

    public Modules(Modules src, Module currentModule)
    {
        this.bindingTable = src.bindingTable;
        this.moduleScopes = src.moduleScopes;
        foreach (var kv in src.modules)
        {
            this.modules[kv.Key] = kv.Value;
        }
        foreach (var kv in src.moduleLoadPaths)
        {
            this.moduleLoadPaths[kv.Key] = kv.Value;
        }
        this.currentModuleDefault = currentModule;
        SetCurrent(currentModule);
        this.primitives = src.primitives;
    }

    private Modules(bool _skipInit)
    {
        this.bindingTable = new BindingTable();
        this.moduleScopes = new Dictionary<string, int>();
    }

    public Modules DeepClone()
    {
        var clone = new Modules(false);
        clone.primitives = this.primitives;
        // One cell-identity map shared across all modules so that two
        // modules referencing the same cell (share-cell imports) keep
        // that aliasing in the clone.
        var cellMap = new Dictionary<Cell, Cell>(ReferenceEqualityComparer.Instance);
        foreach (var kv in modules)
            clone.modules[kv.Key] = kv.Value.Clone(cellMap);
        foreach (var kv in moduleLoadPaths)
            clone.moduleLoadPaths[kv.Key] = kv.Value;
        var parentCurrent = GetCurrentModule();
        var clonedCurrent = clone.modules[parentCurrent.Name];
        clone.currentModuleDefault = clonedCurrent;
        clone.SetCurrent(clonedCurrent);
        return clone;
    }

    public Module GetCurrentModule()
    {
        var weak = currentModuleTLS.Value;
        return weak != null && weak.TryGetTarget(out var m) ? m : currentModuleDefault;
    }

    private void SetCurrent(Module module)
    {
        lock (currentModules) currentModules.Add(module);
        var weak = currentModuleTLS.Value;
        if (weak == null || !weak.TryGetTarget(out var m) || !ReferenceEquals(m, module))
            currentModuleTLS.Value = new WeakReference<Module>(module);
    }

    public Module CreateModule(string name)
    {
        var module = new Module(name);
        modules[name] = module;
        UpdateModuleVar();
        return module;
    }
    
    public Module SetCurrentModule(string moduleName)
    {
        if (!modules.TryGetValue(moduleName, out var module))
        {
            module = CreateModule(moduleName);
        }
        SetCurrent(module);
        return module;
    }

    public bool HasModule(string name) => modules.ContainsKey(name);

    // (interaction-environment) is (user main); in a program, which has no
    // REPL module, it is the program's own top level (as natively)
    public Module? GetModule(string name) =>
        modules.GetValueOrDefault(name)
        ?? (name == "user main" ? modules.GetValueOrDefault("user program") : null);

    public Module GetModuleRequired(SourcePos? pos, string name)
    {
        var result = GetModule(name);
        if (result == null)
        {
            throw new SchemeError(pos, "Modules: " + name + " not available");
        }
        return result;
    }

    public void AddModule(Module module)
    {
        modules[module.Name] = module;
    }

    public void SetModuleLoadPath(string moduleName, string dirPath)
    {
        moduleLoadPaths[moduleName] = dirPath;
    }

    public string? GetModuleLoadPath(string moduleName)
    {
        return moduleLoadPaths.GetValueOrDefault(moduleName);
    }

    public void ResetModules()
    {
        var toRemove = modules.Keys.Where(k => !k.StartsWith("scheme") && !k.StartsWith("scm") && !k.StartsWith("srfi")).ToList();
        foreach (var k in toRemove) modules.Remove(k);
        // the dropped modules no longer stay alive for other threads
        var kept = new HashSet<Module>(modules.Values, ReferenceEqualityComparer.Instance);
        lock (currentModules) currentModules.RemoveWhere(m => !kept.Contains(m));
        CacheGeneration++;
        Generation++;
    }

    public void TakeSnapshot()
    {
        snapshot = DeepClone();
    }

    public bool HasSnapshot() => snapshot != null;

    public void RestoreFromSnapshot()
    {
        if (snapshot == null) return;
        CacheGeneration++;
        Generation++;
        modules.Clear();
        var cellMap = new Dictionary<Cell, Cell>(ReferenceEqualityComparer.Instance);
        foreach (var kv in snapshot.modules)
            modules[kv.Key] = kv.Value.Clone(cellMap);
        moduleLoadPaths.Clear();
        foreach (var kv in snapshot.moduleLoadPaths)
            moduleLoadPaths[kv.Key] = kv.Value;
        var restored = modules[snapshot.currentModuleDefault.Name];
        currentModuleDefault = restored;
        lock (currentModules) currentModules.Clear();
        SetCurrent(restored);
        loadingModules.Value!.Clear();
    }

    public void UpdateModuleVar()
    {
        var scm_core = GetModuleRequired(null, "scm core");
        List<object> entries = new();
        foreach (var module in modules.Values.OrderBy(m => m.Name).ToArray())
        {
            entries.Add(module.Decl);
        }
        var list = Pair.List(entries.ToArray());
        scm_core.Bind("*modules*", list);
    }

    public static string AsModuleName(object value)
    {
        if (Value.IsSymbol(value)) return Value.AsSymbol(value);
        if (Value.IsPair(value))
        {
            // SRFI 97: (srfi :N ...) → "srfi N"
            var p = Value.AsPair(value);
            if (Value.IsSymbol(p.car) && Value.AsSymbol(p.car) == "srfi" && Value.IsPair(p.cdr))
            {
                var second = Value.AsPair(p.cdr).car;
                if (Value.IsSymbol(second))
                {
                    var sym = Value.AsSymbol(second);
                    if (sym.StartsWith(":") && sym.Length > 1 && sym[1..].All(char.IsDigit))
                        return "srfi " + sym[1..];
                    if (sym.StartsWith("srfi-") && sym.Length > 5 && sym[5..].All(char.IsDigit))
                        return "srfi " + sym[5..];
                }
            }

            var sb = new StringBuilder();
            object cur = Value.AsPair(value);
            while (cur != Value.NIL)
            {
                var curPair = Value.AsPair(cur);
                if (Value.IsSymbol(curPair.car)) sb.Append(Value.AsSymbol(curPair.car));
                else if (Value.IsInteger(curPair.car)) sb.Append(curPair.car);
                else sb.Append(Value.DisplayRep(curPair.car));
                sb.Append(' ');
                cur = curPair.cdr;
            }
            return sb.ToString().TrimEnd();
        }
        return new string(Value.AsString(value));
    }
}
