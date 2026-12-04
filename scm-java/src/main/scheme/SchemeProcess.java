package scheme;

public class SchemeProcess {
    public Process process;
    /**
     * The ports onto the child's standard streams that start-program's
     * 'stdin 'pipe, 'stdout 'pipe and 'stderr 'pipe asked for, else null:
     * an output port for stdin, input ports for stdout and stderr.
     */
    public Object stdinPort;
    public Object stdoutPort;
    public Object stderrPort;

    public SchemeProcess(Process process) { this.process = process; }

    @Override
    public String toString() { return "#<process " + process.pid() + ">"; }
}
