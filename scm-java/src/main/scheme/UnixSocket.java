package scheme;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.Socket;
import java.net.SocketException;
import java.net.SocketTimeoutException;
import java.net.StandardProtocolFamily;
import java.net.UnixDomainSocketAddress;
import java.nio.ByteBuffer;
import java.nio.channels.SelectionKey;
import java.nio.channels.Selector;
import java.nio.channels.SocketChannel;

/**
 * A Unix domain socket connection (unix-connect, unix-listen) as a
 * java.net.Socket, so that everything written for TCP sockets (the socket
 * ports, the HTTP server, WebSockets) works on it unchanged. It overrides
 * the methods those use; setSoTimeout works as on a TCP socket (a read
 * waits at most that long, then SocketTimeoutException).
 */
public final class UnixSocket extends Socket {
    private final SocketChannel channel;
    private final Selector readSelector;
    private final Selector writeSelector;
    private volatile int timeoutMs = 0;
    private volatile boolean closed = false;
    private final InputStream in;
    private final OutputStream out;

    public UnixSocket(SocketChannel channel) throws IOException {
        super(new NoSocketImpl());
        this.channel = channel;
        channel.configureBlocking(false);
        this.readSelector = Selector.open();
        this.writeSelector = Selector.open();
        channel.register(readSelector, SelectionKey.OP_READ);
        channel.register(writeSelector, SelectionKey.OP_WRITE);
        this.in = new In();
        this.out = new Out();
    }

    /** A connection to the server listening at path */
    public static UnixSocket connect(String path) throws IOException {
        SocketChannel ch = SocketChannel.open(StandardProtocolFamily.UNIX);
        try {
            ch.connect(UnixDomainSocketAddress.of(path));
        } catch (IOException e) {
            ch.close();
            throw e;
        }
        return new UnixSocket(ch);
    }

    private final class In extends InputStream {
        @Override
        public int read() throws IOException {
            byte[] b = new byte[1];
            int n = read(b, 0, 1);
            return n < 0 ? -1 : (b[0] & 0xff);
        }

        @Override
        public int read(byte[] b, int off, int len) throws IOException {
            if (len == 0) return 0;
            ByteBuffer buf = ByteBuffer.wrap(b, off, len);
            synchronized (readSelector) {
                int t = timeoutMs;
                long deadline = t > 0 ? System.nanoTime() + t * 1_000_000L : 0;
                while (true) {
                    if (closed) throw new SocketException("Socket closed");
                    int n = channel.read(buf);
                    if (n != 0) return n;
                    if (t > 0) {
                        long left = (deadline - System.nanoTime()) / 1_000_000L;
                        if (left <= 0) throw new SocketTimeoutException("Read timed out");
                        readSelector.select(left);
                    } else {
                        readSelector.select();
                    }
                    readSelector.selectedKeys().clear();
                }
            }
        }

        @Override
        public void close() throws IOException { UnixSocket.this.close(); }
    }

    private final class Out extends OutputStream {
        @Override
        public void write(int b) throws IOException { write(new byte[] { (byte) b }, 0, 1); }

        @Override
        public void write(byte[] b, int off, int len) throws IOException {
            ByteBuffer buf = ByteBuffer.wrap(b, off, len);
            synchronized (writeSelector) {
                while (buf.hasRemaining()) {
                    if (closed) throw new SocketException("Socket closed");
                    if (channel.write(buf) == 0) {
                        writeSelector.select();
                        writeSelector.selectedKeys().clear();
                    }
                }
            }
        }

        @Override
        public void close() throws IOException { UnixSocket.this.close(); }
    }

    @Override public InputStream getInputStream() throws IOException {
        if (closed) throw new SocketException("Socket is closed");
        return in;
    }
    @Override public OutputStream getOutputStream() throws IOException {
        if (closed) throw new SocketException("Socket is closed");
        return out;
    }
    @Override public void setSoTimeout(int timeout) { timeoutMs = Math.max(0, timeout); }
    @Override public int getSoTimeout() { return timeoutMs; }
    @Override public void shutdownOutput() throws IOException { channel.shutdownOutput(); }
    @Override public void shutdownInput() throws IOException { channel.shutdownInput(); }
    @Override public void setTcpNoDelay(boolean on) {}
    @Override public void setKeepAlive(boolean on) {}
    @Override public void setSoLinger(boolean on, int linger) {}
    @Override public int getPort() { return 0; }
    @Override public int getLocalPort() { return -1; }
    @Override public boolean isConnected() { return true; }
    @Override public boolean isClosed() { return closed; }
    @Override public boolean isInputShutdown() { return !channel.isOpen(); }
    @Override public boolean isOutputShutdown() { return !channel.isOpen(); }

    @Override
    public synchronized void close() throws IOException {
        if (closed) return;
        closed = true;
        // wakes up a thread blocked in a read or a write
        readSelector.wakeup();
        writeSelector.wakeup();
        try { channel.close(); } finally {
            try { readSelector.close(); } catch (IOException ignored) {}
            try { writeSelector.close(); } catch (IOException ignored) {}
        }
    }

    @Override public String toString() { return "#<socket>"; }
}
