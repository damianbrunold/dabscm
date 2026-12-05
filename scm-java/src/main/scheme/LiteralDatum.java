package scheme;

import java.util.ArrayDeque;
import java.util.IdentityHashMap;

/**
 * A literal with shared or circular structure ('#0=(a . #0#), '(#1=(x) #1#)),
 * kept as the reader made it: the expander passes it through untouched (it
 * would copy shared parts and never finish on a cycle), and strip gives the
 * datum back. R7RS 2.4 allows circular references in literals only; one
 * elsewhere in a program is an error.
 */
public final class LiteralDatum {
    public final Object datum;

    public LiteralDatum(Object datum) {
        this.datum = datum;
    }

    @Override
    public String toString() {
        return Value.printRep(datum);
    }

    /** form with the quoted literals (and vector constants) that have shared
     *  or circular structure as LiteralDatum; an error for a cycle outside
     *  a literal. Unchanged parts are kept. */
    public static Object protect(Object form) {
        return protect(form, new IdentityHashMap<>());
    }

    private static Object protect(Object x, IdentityHashMap<Object, Boolean> path) {
        if (Value.isVector(x)) {
            return shared(x) ? new LiteralDatum(x) : x;
        }
        if (!(x instanceof Pair)) return x;
        Pair p = (Pair) x;
        if (Value.isSymbol(p.car) && Value.asSymbol(p.car).equals("quote")
            && p.cdr instanceof Pair && ((Pair) p.cdr).cdr == Value.NIL) {
            Object operand = ((Pair) p.cdr).car;
            if (!shared(operand)) return x;
            Pair q = new Pair(p.car, new Pair(new LiteralDatum(operand), Value.NIL));
            q.pos = p.pos;
            return q;
        }
        // the spine in a loop (long lists); a pair met again on the path is
        // a cycle in the code
        java.util.ArrayList<Pair> pairs = new java.util.ArrayList<>();
        java.util.ArrayList<Object> cars = new java.util.ArrayList<>();
        Object rest = x;
        boolean changed = false;
        try {
            while (rest instanceof Pair) {
                Pair r = (Pair) rest;
                if (path.put(r, Boolean.TRUE) != null)
                    throw new SchemeError("circular structure outside a literal");
                pairs.add(r);
                Object car = protect(r.car, path);
                if (car != r.car) changed = true;
                cars.add(car);
                rest = r.cdr;
            }
            Object tail = protect(rest, path);
            if (tail != rest) changed = true;
            if (!changed) return x;
            Object result = tail;
            for (int i = pairs.size() - 1; i >= 0; i--) {
                Pair copy = new Pair(cars.get(i), result);
                copy.pos = pairs.get(i).pos;
                result = copy;
            }
            return result;
        } finally {
            for (Pair r : pairs) path.remove(r);
        }
    }

    /** Whether a pair or vector is reached twice from x (shared or circular). */
    static boolean shared(Object x) {
        if (!(x instanceof Pair) && !Value.isVector(x)) return false;
        IdentityHashMap<Object, Boolean> seen = new IdentityHashMap<>();
        ArrayDeque<Object> todo = new ArrayDeque<>();
        todo.push(x);
        while (!todo.isEmpty()) {
            Object o = todo.pop();
            if (o instanceof Pair) {
                if (seen.put(o, Boolean.TRUE) != null) return true;
                todo.push(((Pair) o).cdr);
                todo.push(((Pair) o).car);
            } else if (Value.isVector(o)) {
                if (seen.put(o, Boolean.TRUE) != null) return true;
                for (Object e : Value.asVector(o)) todo.push(e);
            }
        }
        return false;
    }
}
