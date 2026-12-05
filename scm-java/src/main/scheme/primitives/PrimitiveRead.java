package scheme.primitives;

import scheme.*;

import java.io.IOException;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

public class PrimitiveRead extends Primitive {

    private Modules modules;

    public PrimitiveRead(Modules modules) {
        this.modules = modules;
    }

    @Override
    public String name() {
        return "read";
    }

    @Override
    public String info() {
        return "Syntax: (read)\n" +
               "Library: (scheme read)\n" +
               "Description: Reads an external representation of a Scheme object from the given port and returns the object. If no more objects are available, an end-of-file object is returned. If port is omitted, the current input port is used.\n" +
               "Example:\n" +
               "  (define p (open-input-string \"(a b c)\"))\n" +
               "  (read p) => (a b c)";
    }

    @Override
    public Object apply(SourcePos pos, Object[] arguments) {
        checkArgs(pos, arguments, 0, 1);
        TextStream port;
        if (arguments.length == 0) {
            port = Value.asInputPort(modules.getModuleRequired(pos, "scm core").resolve(pos, "*input-port*"));
        } else {
            port = Value.asInputPort(arguments[0]);
        }
        try {
            return read(port);
        } catch (SchemeError e) {
            if (e.errorObject != null) throw e; // preserve ReadErrorObject/FileErrorObject
            throw new SchemeError(pos, new ReadErrorObject("read: " + e.getMessage(), new Object[0]));
        } catch (Exception e) {
            throw new SchemeError(pos, new ReadErrorObject("read: io failure: " + e.getMessage(), new Object[0]));
        }
    }

    public Object read(TextStream in) throws IOException {
        return readDatum(readToken(in), in, new HashMap<>());
    }

    public Object read(Token token, TextStream in) throws IOException {
        return readDatum(token, in, new HashMap<>());
    }

    // read-data: the limits for untrusted input travel in the labels map,
    // so the recursive reader needs no extra parameter.
    static final class DataLimits extends HashMap<Integer, Object> {
        final int maxDepth;
        int depth;
        DataLimits(int maxDepth) { this.maxDepth = maxDepth; }
    }

    public Object readData(TextStream in, int maxDepth) throws IOException {
        return readDatum(readToken(in), in, new DataLimits(maxDepth));
    }

    private Object readDatum(Token token, TextStream in, Map<Integer, Object> labels) throws IOException {
        if (!(labels instanceof DataLimits)) return readDatum0(token, in, labels);
        DataLimits lim = (DataLimits) labels;
        if (token != null && (token.type == TokenType.LABELDEFINITION || token.type == TokenType.LABELREFERENCE))
            throw new SchemeError(token.pos, new ReadErrorObject("read-data: datum labels are not allowed", new Object[0]));
        if (token == null || !nests(token.type)) return readDatum0(token, in, labels);
        if (++lim.depth > lim.maxDepth) {
            lim.depth = 0;
            throw new SchemeError(token != null ? token.pos : in.pos(),
                new ReadErrorObject("read-data: nesting deeper than the limit", new Object[] { (long) lim.maxDepth }));
        }
        try {
            return readDatum0(token, in, labels);
        } finally {
            lim.depth--;
        }
    }

    // Tokens that open a nesting level: lists, vectors, bytevectors and the
    // quote abbreviations.
    private static boolean nests(TokenType t) {
        return t == TokenType.OPENPAR || t == TokenType.SHARPOPENPAR || t == TokenType.BYTEVECTOROPENPAR
            || t == TokenType.QUOTE || t == TokenType.BACKQUOTE || t == TokenType.COMMA || t == TokenType.COMMAAT
            || t == TokenType.SYNTAX || t == TokenType.QUASISYNTAX || t == TokenType.UNSYNTAX
            || t == TokenType.UNSYNTAXSPLICING || t == TokenType.DATUMCOMMENT;
    }

    private Object readDatum0(Token token, TextStream in, Map<Integer, Object> labels) throws IOException {
        if (token == null) {
            return Value.EOF;
        }
        if (token.type == TokenType.DATUMCOMMENT) {
            readRequired(in, labels); // discard next datum
            return readDatum(readToken(in), in, labels);
        }
        if (token.type == TokenType.CLOSEPAR) {
            throw new SchemeError(token.pos, new ReadErrorObject("read: unexpected )", new Object[0]));
        }
        Object number = numberFromToken(token);
        if (number != null) {
            return number;
        } else if (token.type == TokenType.STRING) {
            return token.value.toCharArray();
        } else if (token.type == TokenType.CHARACTER) {
            return token.value.charAt(0);
        } else if (token.type == TokenType.TRUE) {
            return Value.T;
        } else if (token.type == TokenType.FALSE) {
            return Value.F;
        } else if (token.type == TokenType.SYMBOL) {
            return Value.intern(token.value);
        } else if (token.type == TokenType.QUOTE) {
            return Pair.list(Value.intern("quote"), readRequired(in, labels));
        } else if (token.type == TokenType.BACKQUOTE) {
            return Pair.list(Value.intern("quasiquote"), readRequired(in, labels));
        } else if (token.type == TokenType.COMMA) {
            return Pair.list(Value.intern("unquote"), readRequired(in, labels));
        } else if (token.type == TokenType.COMMAAT) {
            return Pair.list(Value.intern("unquote-splicing"), readRequired(in, labels));
        } else if (token.type == TokenType.SYNTAX) {
            return Pair.list(Value.intern("syntax"), readRequired(in, labels));
        } else if (token.type == TokenType.QUASISYNTAX) {
            return Pair.list(Value.intern("quasisyntax"), readRequired(in, labels));
        } else if (token.type == TokenType.UNSYNTAX) {
            return Pair.list(Value.intern("unsyntax"), readRequired(in, labels));
        } else if (token.type == TokenType.UNSYNTAXSPLICING) {
            return Pair.list(Value.intern("unsyntax-splicing"), readRequired(in, labels));
        } else if (token.type == TokenType.OPENPAR) {
            token = elementToken(in, labels);
            if (token == null) throw new SchemeError(in.pos(), new ReadErrorObject("read: unexpected end of file", new Object[0]));
            if (token.type == TokenType.CLOSEPAR) {
                return Value.NIL;
            } else {
                Pair result = new Pair(readDatum(token, in, labels), Value.NIL, token.pos);
                Pair current = result;
                token = elementToken(in, labels);
                while (token != null && token.type != TokenType.CLOSEPAR && token.type != TokenType.DOT) {
                    Object value = readDatum(token, in, labels);
                    Pair next = new Pair(value, Value.NIL);
                    current.cdr = next;
                    current = next;
                    token = elementToken(in, labels);
                }
                if (token == null) throw new SchemeError(in.pos(), new ReadErrorObject("read: unexpected end of file", new Object[0]));
                if (token.type == TokenType.DOT) {
                    current.cdr = readDatum(readToken(in), in, labels);
                    token = elementToken(in, labels);
                    while (token != null && token.type == TokenType.DATUMCOMMENT) {
                        readRequired(in, labels); // discard commented datum
                        token = elementToken(in, labels);
                    }
                }
                if (token == null || token.type != TokenType.CLOSEPAR) {
                    throw new SchemeError(in.pos(), new ReadErrorObject("read: expected )", new Object[0]));
                }
                return result;
            }
        } else if (token.type == TokenType.SHARPOPENPAR) {
            List<Object> elements = new ArrayList<>();
            token = elementToken(in, labels);
            while (token != null && token.type != TokenType.CLOSEPAR) {
                elements.add(readDatum(token, in, labels));
                token = elementToken(in, labels);
            }
            if (token == null) throw new SchemeError(in.pos(), new ReadErrorObject("read: unexpected end of file", new Object[0]));
            return elements.toArray();
        } else if (token.type == TokenType.BYTEVECTOROPENPAR) {
            java.io.ByteArrayOutputStream bv = new java.io.ByteArrayOutputStream();
            token = elementToken(in, labels);
            while (token != null && token.type != TokenType.CLOSEPAR) {
                Object elem = readDatum(token, in, labels);
                if (!Value.isInteger(elem))
                    throw new SchemeError(token.pos, new ReadErrorObject("read: bytevector elements must be exact integers", new Object[] { elem }));
                long val = IntegerMath.toLong(elem);
                if (val < 0 || val > 255)
                    throw new SchemeError(token.pos, new ReadErrorObject("read: bytevector element out of range", new Object[] { val }));
                bv.write((int) val);
                token = elementToken(in, labels);
            }
            if (token == null) throw new SchemeError(in.pos(), new ReadErrorObject("read: unexpected end of file", new Object[0]));
            return bv.toByteArray();
        } else if (token.type == TokenType.LABELDEFINITION) {
            int labelN = Integer.parseInt(token.value);
            Token next = elementToken(in, labels);
            if (next.type == TokenType.OPENPAR) {
                Token firstTok = elementToken(in, labels);
                if (firstTok.type == TokenType.CLOSEPAR) {
                    labels.put(labelN, Value.NIL);
                    return Value.NIL;
                }
                Pair result = new Pair(null, Value.NIL, next.pos);
                labels.put(labelN, result);
                result.car = readDatum(firstTok, in, labels);
                Pair current = result;
                Token t = elementToken(in, labels);
                while (t != null && t.type != TokenType.CLOSEPAR && t.type != TokenType.DOT) {
                    Pair nxt = new Pair(readDatum(t, in, labels), Value.NIL);
                    current.cdr = nxt;
                    current = nxt;
                    t = elementToken(in, labels);
                }
                if (t == null) throw new SchemeError(in.pos(), new ReadErrorObject("read: unexpected end of file", new Object[0]));
                if (t.type == TokenType.DOT) {
                    current.cdr = readDatum(readToken(in), in, labels);
                    readToken(in); // consume closing )
                }
                return result;
            } else if (next.type == TokenType.SHARPOPENPAR) {
                // references to the vector inside it (#0=#(a #0#)) get a
                // placeholder, replaced by the vector when it is complete
                Object placeholder = new Object();
                labels.put(labelN, placeholder);
                List<Object> elements = new ArrayList<>();
                Token t = elementToken(in, labels);
                while (t != null && t.type != TokenType.CLOSEPAR) {
                    elements.add(readDatum(t, in, labels));
                    t = elementToken(in, labels);
                }
                if (t == null) throw new SchemeError(in.pos(), new ReadErrorObject("read: unexpected end of file", new Object[0]));
                Object[] vec = elements.toArray();
                labels.put(labelN, vec);
                replacePlaceholder(vec, placeholder, vec, new java.util.IdentityHashMap<>());
                return vec;
            } else {
                Object val = readDatum(next, in, labels);
                labels.put(labelN, val);
                return val;
            }
        } else if (token.type == TokenType.LABELREFERENCE) {
            int labelN = Integer.parseInt(token.value);
            if (!labels.containsKey(labelN))
                throw new SchemeError(token.pos, new ReadErrorObject("read: undefined datum label", new Object[] { (long) labelN }));
            return labels.get(labelN);
        } else {
            throw new SchemeError(in.pos(), new ReadErrorObject("read: unexpected token", new Object[] { token.toString().toCharArray() }));
        }
    }

    // Replaces placeholder by target in the pairs and vectors reachable from
    // x (each visited once: the structure may be circular already).
    private static void replacePlaceholder(Object x, Object placeholder, Object target,
                                           java.util.IdentityHashMap<Object, Boolean> visited) {
        while (true) {
            if (Value.isVector(x)) {
                if (visited.put(x, Boolean.TRUE) != null) return;
                Object[] v = Value.asVector(x);
                for (int i = 0; i < v.length; i++) {
                    if (v[i] == placeholder) v[i] = target;
                    else replacePlaceholder(v[i], placeholder, target, visited);
                }
                return;
            }
            if (!Value.isPair(x) || visited.put(x, Boolean.TRUE) != null) return;
            Pair p = Value.asPair(x);
            if (p.car == placeholder) p.car = target;
            else replacePlaceholder(p.car, placeholder, target, visited);
            if (p.cdr == placeholder) {
                p.cdr = target;
                return;
            }
            x = p.cdr;
        }
    }

    // The next token in a list or vector, after any datum comments
    // (so that "(a #;b)" is (a)).
    private Token elementToken(TextStream in, Map<Integer, Object> labels) throws IOException {
        Token t = readToken(in);
        while (t != null && t.type == TokenType.DATUMCOMMENT) {
            readRequired(in, labels);
            t = readToken(in);
        }
        return t;
    }

    // The datum after a quote abbreviation or #;: the end of input there is an error.
    private Object readRequired(TextStream in, Map<Integer, Object> labels) throws IOException {
        Token t = readToken(in);
        if (t == null) throw new SchemeError(in.pos(), new ReadErrorObject("read: unexpected end of file", new Object[0]));
        Object d = readDatum(t, in, labels);
        // the end of input after a datum comment ('#;a)
        if (d == Value.EOF) throw new SchemeError(in.pos(), new ReadErrorObject("read: unexpected end of file", new Object[0]));
        return d;
    }

    public static Token readToken(TextStream reader) throws IOException {
        return Tokenizer.readToken(reader);
    }

    /** The number of a number token (INTEGER, RATIONAL, REAL, COMPLEX), else null. */
    public static Object numberFromToken(Token token) {
        try {
            return numberFromToken0(token);
        } catch (NumberFormatException | ArithmeticException e) {
            // the tokenizer let through a text that is no number
            throw new SchemeError(token.pos, new ReadErrorObject("tokenizer: invalid number", new Object[] { token.value.toCharArray() }));
        }
    }

    private static Object numberFromToken0(Token token) {
        if (token.type == TokenType.INTEGER) {
            try { return Long.parseLong(token.value); }
            catch (NumberFormatException e) { return IntegerMath.normalize(new java.math.BigInteger(token.value)); }
        } else if (token.type == TokenType.RATIONAL) {
            int slash = token.value.indexOf('/');
            String ns = token.value.substring(0, slash), ds = token.value.substring(slash + 1);
            Object n, d;
            try { n = Long.parseLong(ns); } catch (NumberFormatException e) { n = new java.math.BigInteger(ns); }
            try { d = Long.parseLong(ds); } catch (NumberFormatException e) { d = new java.math.BigInteger(ds); }
            return Rational.create(n, d);
        } else if (token.type == TokenType.REAL) {
            if (token.value.equals("+inf.0")) return Double.POSITIVE_INFINITY;
            if (token.value.equals("-inf.0")) return Double.NEGATIVE_INFINITY;
            if (token.value.equals("+nan.0") || token.value.equals("-nan.0")) return Double.NaN;
            // Normalize R7RS exponent markers (s, f, d, l) to 'e'
            return Double.parseDouble(token.value.replaceAll("[sfdlSFDL]", "e"));
        } else if (token.type == TokenType.COMPLEX) {
            return parseComplexToken(token.value, token.pos);
        }
        return null;
    }

    private static Object parseComplexToken(String value, SourcePos pos) {
        // #e or #i before the parts: the number's exactness prefix, for both parts
        if (value.startsWith("#e") || value.startsWith("#i")) {
            boolean exact = value.charAt(1) == 'e';
            String rest = value.substring(2);
            int at = rest.indexOf('@');
            int pipe = rest.indexOf('|');
            if (at < 0 && pipe >= 0) {
                String re = rest.substring(0, pipe), im = rest.substring(pipe + 1);
                if (exact) return Complex.create(exactPart(re, pos), exactPart(im, pos));
                return Complex.create(Complex.toInexact(parseNumberStr(re)), Complex.toInexact(parseNumberStr(im)));
            }
            Object z = parseComplexToken(rest, pos);
            if (!(z instanceof Complex)) return exact ? Complex.toExact(z) : Complex.toInexact(z);
            Complex c = (Complex) z;
            return exact ? Complex.create(Complex.toExact(c.real), Complex.toExact(c.imag))
                         : Complex.create(Complex.toInexact(c.real), Complex.toInexact(c.imag));
        }
        // Polar form: "magnitude@angle"
        int atIdx = value.indexOf('@');
        if (atIdx >= 0) {
            String magStr = value.substring(0, atIdx);
            String angStr = value.substring(atIdx + 1);
            // the parts may be exact (#e1.5@0 has 3/2@0)
            double mag = (Double) Complex.toInexact(parseNumberStr(magStr));
            double ang = (Double) Complex.toInexact(parseNumberStr(angStr));
            return Complex.create(mag * Math.cos(ang), mag * Math.sin(ang));
        }

        // Rectangular form: "realPart|imagPart"
        int pipe = value.indexOf('|');
        if (pipe < 0)
            throw new SchemeError(pos, "read: invalid complex token: ~s", value);
        String realStr = value.substring(0, pipe);
        String imagStr = value.substring(pipe + 1);
        Object realPart = parseNumberStr(realStr);
        Object imagPart = parseNumberStr(imagStr);
        return Complex.create(realPart, imagPart);
    }

    // a part of an exact (#e) complex number: a decimal exactly
    private static Object exactPart(String s, SourcePos pos) {
        if (s.contains("inf.0") || s.contains("nan.0"))
            throw new SchemeError(pos, new ReadErrorObject("tokenizer: #e applied to non-finite number", new Object[0]));
        if (s.contains("/")) return parseNumberStr(s);
        if (s.contains(".") || s.matches(".*[eEsSfFdDlL].*")) return Tokenizer.exactDecimal(s);
        return parseNumberStr(s);
    }

    private static Object parseNumberStr(String s) {
        if (s.equals("+inf.0")) return Double.POSITIVE_INFINITY;
        if (s.equals("-inf.0")) return Double.NEGATIVE_INFINITY;
        if (s.equals("+nan.0") || s.equals("-nan.0")) return Double.NaN;
        if (s.contains("/")) {
            int slash = s.indexOf('/');
            String ns = s.substring(0, slash), ds = s.substring(slash + 1);
            Object n, d;
            try { n = Long.parseLong(ns); } catch (NumberFormatException e) { n = new java.math.BigInteger(ns); }
            try { d = Long.parseLong(ds); } catch (NumberFormatException e) { d = new java.math.BigInteger(ds); }
            return Rational.create(n, d);
        }
        if (s.contains(".") || s.matches(".*[eEsSfFdDlL].*")) {
            return Double.parseDouble(s.replaceAll("[sfdlSFDL]", "e"));
        }
        try { return Long.parseLong(s); }
        catch (NumberFormatException e) { return new java.math.BigInteger(s); }
    }

}
