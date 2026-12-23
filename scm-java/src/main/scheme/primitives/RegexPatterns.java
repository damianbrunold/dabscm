package scheme.primitives;

import java.util.regex.Pattern;
import java.util.regex.PatternSyntaxException;
import java.util.function.Supplier;
import scheme.SchemeError;

/** What the regex primitives share: pattern compilation with the error
 *  message all of them give, and matching long texts. */
final class RegexPatterns {
    private RegexPatterns() {}

    // A syntax error as "<who>: invalid pattern: <description>" (the native
    // implementation gives the same text)
    static Pattern compile(String who, String pattern) {
        try {
            return Pattern.compile(pattern);
        } catch (PatternSyntaxException e) {
            throw new SchemeError(who + ": invalid pattern: ~a", e.getDescription());
        }
    }

    // The stack of a match that needs more than the thread has. It is
    // address space only; memory is taken as far as the match gets.
    private static final long LARGE_STACK = 2L << 30;

    /** The result of match, which makes its own Matcher and has no effects.
     *  java.util.regex recurses for each repetition of a group with a choice,
     *  as in (a|b)*, so a text of some thousand characters overflows the
     *  stack: then match runs again on a thread with a large one. */
    static <T> T run(Supplier<T> match) {
        try {
            return match.get();
        } catch (StackOverflowError e) {
            return runOnLargeStack(match);
        }
    }

    private static <T> T runOnLargeStack(Supplier<T> match) {
        Object[] result = new Object[1];
        Throwable[] error = new Throwable[1];
        Thread t = new Thread(null, () -> {
            try {
                result[0] = match.get();
            } catch (Throwable e) {
                error[0] = e;
            }
        }, "regex", LARGE_STACK);
        t.setDaemon(true);
        t.start();
        boolean interrupted = false;
        while (true) {
            try {
                t.join();
                break;
            } catch (InterruptedException e) {
                interrupted = true;
            }
        }
        if (interrupted) Thread.currentThread().interrupt();
        if (error[0] instanceof Error) throw (Error) error[0];
        if (error[0] instanceof RuntimeException) throw (RuntimeException) error[0];
        @SuppressWarnings("unchecked")
        T r = (T) result[0];
        return r;
    }
}
