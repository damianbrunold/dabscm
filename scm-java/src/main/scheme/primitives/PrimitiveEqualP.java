package scheme.primitives;

import scheme.*;

public class PrimitiveEqualP extends Primitive {
    @Override
    public String name() {
        return "equal?";
    }

    @Override
    public String info() {
        return "Syntax: (equal? obj1 obj2)\n" +
               "Library: (scheme base)\n" +
               "Description: Returns #t if obj1 and obj2 have the same structure and contents (deep equality). Recursively compares pairs, vectors, and strings.\n" +
               "Example:\n" +
               "  (equal? '(a b c) '(a b c)) => #t\n" +
               "  (equal? \"abc\" \"abc\") => #t\n" +
               "  (equal? '(a b) '(a c)) => #f";
    }
    
    @Override
    public Object apply(SourcePos pos, Object[] arguments) {
        checkArgs(pos, arguments, 2, 2);
        return equal(arguments[0], arguments[1]);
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

    /** Steps of the plain walk before equal? switches to the walk that
     *  terminates on circular data (R7RS: equal? must always terminate). */
    private static final int BUDGET = 100_000;
    private static final int MAX_DEPTH = 1000;

    private static final class BudgetExceeded extends RuntimeException {
        BudgetExceeded() { super(null, null, false, false); }
    }

    public static boolean equal(Object a, Object b) {
        try {
            return walk(a, b, new int[] { BUDGET }, null, 0);
        } catch (BudgetExceeded e) {
            return walk(a, b, null, new java.util.IdentityHashMap<>(), 0);
        }
    }

    /**
     * budget: steps left (the plain walk, which throws BudgetExceeded when
     * they run out), or null; assumed: the pairs of objects being compared
     * (the walk for circular data: a pair met again is taken as equal, so a
     * cycle ends; equal? is the greatest such relation), or null.
     */
    private static boolean walk(Object a, Object b, int[] budget,
                                java.util.IdentityHashMap<Object, java.util.Set<Object>> assumed,
                                int depth) {
        // the plain walk also stops at a nesting depth (a circular vector
        // nests without end before its budget is used up)
        if (budget != null && depth > MAX_DEPTH) throw new BudgetExceeded();
        while (true) {
            if (PrimitiveEqvP.eqv(a, b)) return true;
            if (Value.isPair(a) && Value.isPair(b)) {
                if (step(a, b, budget, assumed)) return true;
                Pair pa = Value.asPair(a), pb = Value.asPair(b);
                if (!walk(pa.car, pb.car, budget, assumed, depth + 1)) return false;
                a = pa.cdr;
                b = pb.cdr;
                continue;
            }
            if (Value.isString(a) && Value.isString(b))
                return java.util.Arrays.equals(Value.asString(a), Value.asString(b));
            if (Value.isBytevector(a) && Value.isBytevector(b))
                return java.util.Arrays.equals(Value.asBytevector(a), Value.asBytevector(b));
            if (Value.isVector(a) && Value.isVector(b)) {
                Object[] aa = Value.asVector(a), bb = Value.asVector(b);
                if (aa.length != bb.length) return false;
                if (step(a, b, budget, assumed)) return true;
                for (int i = 0; i < aa.length; i++)
                    if (!walk(aa[i], bb[i], budget, assumed, depth + 1)) return false;
                return true;
            }
            if (Value.isRecord(a) && Value.isRecord(b)) {
                scheme.Record ra = Value.asRecord(a), rb = Value.asRecord(b);
                if (ra.fields.length != rb.fields.length) return false;
                if (step(a, b, budget, assumed)) return true;
                for (int i = 0; i < ra.fields.length; i++)
                    if (!walk(ra.fields[i], rb.fields[i], budget, assumed, depth + 1)) return false;
                return true;
            }
            return false;
        }
    }

    /** One more compound object pair: counts a step, or (the walk for
     *  circular data) returns true if a and b are already being compared. */
    private static boolean step(Object a, Object b, int[] budget,
                                java.util.IdentityHashMap<Object, java.util.Set<Object>> assumed) {
        if (budget != null) {
            if (--budget[0] < 0) throw new BudgetExceeded();
            return false;
        }
        java.util.Set<Object> seen = assumed.computeIfAbsent(
            a, k -> java.util.Collections.newSetFromMap(new java.util.IdentityHashMap<>()));
        return !seen.add(b);
    }
}
