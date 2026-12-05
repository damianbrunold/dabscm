package scheme;

import java.io.IOException;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.SocketException;
import java.net.StandardProtocolFamily;
import java.net.UnixDomainSocketAddress;
import java.nio.channels.ClosedChannelException;
import java.nio.channels.ServerSocketChannel;
import java.nio.channels.SocketChannel;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.attribute.BasicFileAttributes;

/**
 * A listener on a Unix domain socket as a java.net.ServerSocket (see
 * UnixSocket). Closing it removes the socket file.
 */
public final class UnixServerSocket extends ServerSocket {
    private final ServerSocketChannel channel;
    private final Path path;
    private volatile boolean closed = false;

    private UnixServerSocket(ServerSocketChannel channel, Path path) throws IOException {
        super(new NoSocketImpl());
        this.channel = channel;
        this.path = path;
    }

    /**
     * A listener at path. A socket file left there by a server that is gone
     * (one that crashed) is removed first; a live server or another kind of
     * file is an error.
     */
    public static UnixServerSocket listen(String pathName) throws IOException {
        Path path = Path.of(pathName);
        removeStale(path);
        ServerSocketChannel ch = ServerSocketChannel.open(StandardProtocolFamily.UNIX);
        try {
            ch.bind(UnixDomainSocketAddress.of(path));
        } catch (IOException e) {
            ch.close();
            throw e;
        }
        return new UnixServerSocket(ch, path);
    }

    static void removeStale(Path path) throws IOException {
        BasicFileAttributes a;
        try {
            a = Files.readAttributes(path, BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        } catch (IOException e) {
            return; // nothing there
        }
        if (a.isRegularFile() || a.isDirectory() || a.isSymbolicLink())
            throw new SocketException("Address already in use (not a socket): " + path);
        try {
            UnixSocket.connect(path.toString()).close();
        } catch (IOException e) {
            Files.deleteIfExists(path); // a server is not listening there
            return;
        }
        throw new SocketException("Address already in use: " + path);
    }

    @Override
    public Socket accept() throws IOException {
        SocketChannel c;
        try {
            c = channel.accept();
        } catch (ClosedChannelException e) {
            throw new SocketException("Socket closed");
        }
        if (c == null) throw new SocketException("Socket closed");
        return new UnixSocket(c);
    }

    @Override public boolean isClosed() { return closed; }
    @Override public boolean isBound() { return true; }
    @Override public int getLocalPort() { return -1; }

    @Override
    public synchronized void close() throws IOException {
        if (closed) return;
        closed = true;
        try { channel.close(); } finally {
            try { Files.deleteIfExists(path); } catch (IOException ignored) {}
        }
    }

    public String path() { return path.toString(); }
}
