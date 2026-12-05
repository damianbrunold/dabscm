package scheme;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.SocketAddress;
import java.net.SocketImpl;

/**
 * The SocketImpl of UnixSocket and UnixServerSocket, which override every
 * method the runtime uses: java.net needs one, none of it is called.
 */
final class NoSocketImpl extends SocketImpl {
    private static IOException unsupported() {
        return new IOException("not supported on a Unix domain socket");
    }
    @Override protected void create(boolean stream) throws IOException { throw unsupported(); }
    @Override protected void connect(String host, int port) throws IOException { throw unsupported(); }
    @Override protected void connect(InetAddress address, int port) throws IOException { throw unsupported(); }
    @Override protected void connect(SocketAddress address, int timeout) throws IOException { throw unsupported(); }
    @Override protected void bind(InetAddress host, int port) throws IOException { throw unsupported(); }
    @Override protected void listen(int backlog) throws IOException { throw unsupported(); }
    @Override protected void accept(SocketImpl s) throws IOException { throw unsupported(); }
    @Override protected InputStream getInputStream() throws IOException { throw unsupported(); }
    @Override protected OutputStream getOutputStream() throws IOException { throw unsupported(); }
    @Override protected int available() throws IOException { throw unsupported(); }
    @Override protected void close() {}
    @Override protected void sendUrgentData(int data) throws IOException { throw unsupported(); }
    @Override public void setOption(int optID, Object value) {}
    @Override public Object getOption(int optID) { return null; }
}
