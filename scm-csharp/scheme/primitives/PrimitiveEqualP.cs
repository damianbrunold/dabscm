namespace scheme;

public class PrimitiveEqualP : Primitive
{
    public override string Name()
    {
        return "equal?";
    }

    public override string Info()
    {
        return
            "Syntax: (equal? obj1 obj2)\n" +
            "Library: (scheme base)\n" +
            "Description: Returns #t if obj1 and obj2 have the same structure and contents (deep equality). Recursively compares pairs, vectors, and strings.\n" +
            "Example:\n" +
            "  (equal? '(a b c) '(a b c)) => #t\n" +
            "  (equal? \"abc\" \"abc\") => #t\n" +
            "  (equal? '(a b) '(a c)) => #f";
    }
    
    public override object Apply(SourcePos? pos, object[] arguments)
    {
        CheckArgs(pos, arguments, 2, 2);
        return Equal(arguments[0], arguments[1]);
    }

    //(define (equal? x y)
    //  (cond
    //   ((eqv? x y))
    //   ((pair? x)
    //    (and (pair? y)
    //         (equal? (car x) (car y))
    //         (equal? (cdr x) (cdr y))))
    //   ((string? x) (and (string? y) (string=? x y)))
    //   ((vector? x)
    //    (and (vector? y)
    //	       (let ((n (vector-length x)))
    //           (and (= (vector-length y) n)
    //                (let loop ((i 0))
    //                  (or (= i n)
    //                      (and (equal? (vector-ref x i) (vector-ref y i))
    //                           (loop (+ i 1)))))))))
    //   (else #f)))

    // Steps of the plain walk before equal? switches to the walk that
    // terminates on circular data (R7RS: equal? must always terminate).
    private const int Budget = 100_000;
    private const int MaxDepth = 1000;

    private sealed class BudgetExceeded : Exception { }

    public static bool Equal(object a, object b)
    {
        try
        {
            int[] budget = { Budget };
            return Walk(a, b, budget, null, 0);
        }
        catch (BudgetExceeded)
        {
            return Walk(a, b, null,
                new Dictionary<object, HashSet<object>>(ReferenceEqualityComparer.Instance), 0);
        }
    }

    // budget: steps left (the plain walk), or null; assumed: the pairs of
    // objects being compared (the walk for circular data: a pair met again
    // is taken as equal, so a cycle ends), or null. The cdrs of a list are
    // followed in a loop.
    private static bool Walk(object a, object b, int[]? budget,
                             Dictionary<object, HashSet<object>>? assumed, int depth)
    {
        // the plain walk also stops at a nesting depth (a circular vector
        // nests without end before its budget is used up)
        if (budget != null && depth > MaxDepth) throw new BudgetExceeded();
        while (true)
        {
            if (PrimitiveEqvP.Eqv(a, b)) return true;
            if (Value.IsPair(a) && Value.IsPair(b))
            {
                if (Step(a, b, budget, assumed)) return true;
                Pair pa = Value.AsPair(a), pb = Value.AsPair(b);
                if (!Walk(pa.car, pb.car, budget, assumed, depth + 1)) return false;
                a = pa.cdr;
                b = pb.cdr;
                continue;
            }
            if (Value.IsString(a) && Value.IsString(b))
                return Value.AsString(a).AsSpan().SequenceEqual(Value.AsString(b));
            if (Value.IsBytevector(a) && Value.IsBytevector(b))
                return Value.AsBytevector(a).AsSpan().SequenceEqual(Value.AsBytevector(b));
            if (Value.IsVector(a) && Value.IsVector(b))
            {
                object[] aa = Value.AsVector(a), bb = Value.AsVector(b);
                if (aa.Length != bb.Length) return false;
                if (Step(a, b, budget, assumed)) return true;
                for (int i = 0; i < aa.Length; i++)
                    if (!Walk(aa[i], bb[i], budget, assumed, depth + 1)) return false;
                return true;
            }
            if (Value.IsRecord(a) && Value.IsRecord(b))
            {
                Record ra = Value.AsRecord(a), rb = Value.AsRecord(b);
                if (ra.Fields.Length != rb.Fields.Length) return false;
                if (Step(a, b, budget, assumed)) return true;
                for (int i = 0; i < ra.Fields.Length; i++)
                    if (!Walk(ra.Fields[i], rb.Fields[i], budget, assumed, depth + 1)) return false;
                return true;
            }
            return false;
        }
    }

    // One more compound object pair: counts a step, or (the walk for
    // circular data) returns true if a and b are already being compared.
    private static bool Step(object a, object b, int[]? budget,
                             Dictionary<object, HashSet<object>>? assumed)
    {
        if (budget != null)
        {
            if (--budget[0] < 0) throw new BudgetExceeded();
            return false;
        }
        if (!assumed!.TryGetValue(a, out var seen))
        {
            seen = new HashSet<object>(ReferenceEqualityComparer.Instance);
            assumed[a] = seen;
        }
        return !seen.Add(b);
    }
}
