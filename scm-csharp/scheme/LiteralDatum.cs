namespace scheme;

// A literal with shared or circular structure ('#0=(a . #0#), '(#1=(x) #1#)),
// kept as the reader made it: the expander passes it through untouched (it
// would copy shared parts and never finish on a cycle), and Strip gives the
// datum back. R7RS 2.4 allows circular references in literals only; one
// elsewhere in a program is an error.
public sealed class LiteralDatum
{
    public readonly object Datum;

    public LiteralDatum(object datum)
    {
        Datum = datum;
    }

    public override string ToString() => Value.PrintRep(Datum);

    // form with the quoted literals (and vector constants) that have shared
    // or circular structure as LiteralDatum; an error for a cycle outside a
    // literal. Unchanged parts are kept.
    public static object Protect(object form) =>
        Protect(form, new HashSet<object>(ReferenceEqualityComparer.Instance));

    private static object Protect(object x, HashSet<object> path)
    {
        if (Value.IsVector(x)) return Shared(x) ? new LiteralDatum(x) : x;
        if (x is not Pair p) return x;
        if (Value.IsSymbol(p.car!) && Value.AsSymbol(p.car!) == "quote"
            && p.cdr is Pair c && c.cdr == Value.NIL)
        {
            object operand = c.car!;
            if (!Shared(operand)) return x;
            return new Pair(p.car!, new Pair(new LiteralDatum(operand), Value.NIL)) { pos = p.pos };
        }
        // the spine in a loop (long lists); a pair met again on the path is
        // a cycle in the code
        var pairs = new List<Pair>();
        var cars = new List<object>();
        object rest = x;
        bool changed = false;
        try
        {
            while (rest is Pair r)
            {
                if (!path.Add(r))
                    throw new SchemeError("circular structure outside a literal");
                pairs.Add(r);
                object car = Protect(r.car!, path);
                if (!ReferenceEquals(car, r.car)) changed = true;
                cars.Add(car);
                rest = r.cdr!;
            }
            object tail = Protect(rest, path);
            if (!ReferenceEquals(tail, rest)) changed = true;
            if (!changed) return x;
            object result = tail;
            for (int i = pairs.Count - 1; i >= 0; i--)
                result = new Pair(cars[i], result) { pos = pairs[i].pos };
            return result;
        }
        finally
        {
            foreach (var r in pairs) path.Remove(r);
        }
    }

    // Whether a pair or vector is reached twice from x (shared or circular)
    internal static bool Shared(object x)
    {
        if (x is not Pair && !Value.IsVector(x)) return false;
        var seen = new HashSet<object>(ReferenceEqualityComparer.Instance);
        var todo = new Stack<object>();
        todo.Push(x);
        while (todo.Count > 0)
        {
            object o = todo.Pop();
            if (o is Pair p)
            {
                if (!seen.Add(o)) return true;
                todo.Push(p.cdr!);
                todo.Push(p.car!);
            }
            else if (Value.IsVector(o))
            {
                if (!seen.Add(o)) return true;
                foreach (var e in Value.AsVector(o)) todo.Push(e);
            }
        }
        return false;
    }
}
