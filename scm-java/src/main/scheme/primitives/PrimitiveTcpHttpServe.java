package scheme.primitives;
import scheme.*;
import java.io.*;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Semaphore;

public class PrimitiveTcpHttpServe extends Primitive {
    private static final int DEFAULT_MAX_THREADS = 32;
    private static final String DEFAULT_HOST = "0.0.0.0";
    private static final int DEFAULT_READ_TIMEOUT_MS = 30_000;
    private static final long DEFAULT_MAX_BODY_BYTES = 4 * 1024 * 1024;
    private static final long DEFAULT_SPOOL_THRESHOLD = 1024 * 1024;
    private static final int DEFAULT_GRACEFUL_STOP_MS = 10_000;
    // Connections that may wait for a worker, per worker thread.
    private static final int DEFAULT_QUEUE_PER_THREAD = 4;

    private static final byte[] R503 =
        "HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            .getBytes(StandardCharsets.UTF_8);

    // Answers 503 and closes gracefully, on a short-lived thread. The request
    // is still unread: closing a socket with unread input sends a reset, and
    // on Windows a reset makes the client drop the 503 it has not read yet.
    // So: send, shut down the sending side (FIN), drain what the client sent
    // (bounded in time and bytes), then close.
    private static void reject503(Socket client) {
        Thread t = new Thread(() -> {
            try (Socket cc = client) {
                cc.getOutputStream().write(R503);
                cc.getOutputStream().flush();
                cc.shutdownOutput();
                cc.setSoTimeout(200);
                InputStream in = cc.getInputStream();
                byte[] buf = new byte[4096];
                long deadline = System.nanoTime() + 500_000_000L;
                int total = 0;
                while (System.nanoTime() < deadline && total < 64 * 1024) {
                    int n = in.read(buf);
                    if (n < 0) break;
                    total += n;
                }
            } catch (Exception ignored) {}
        }, "http-reject-503");
        t.setDaemon(true);
        t.start();
    }

    private Modules modules;

    public PrimitiveTcpHttpServe(Modules modules) { this.modules = modules; }

    @Override
    public String name() { return "tcp-http-serve"; }

    @Override
    public String info() {
        return "Syntax: (tcp-http-serve port handler [max-threads [host [read-timeout-ms [max-body-bytes [graceful-stop-ms [spool-threshold-bytes [max-queued]]]]]]]])\n" +
               "Library: (scm net http server)\n" +
               "Description: Starts an HTTP server on the given port, or on the Unix domain socket at port when it is a " +
               "string (a path; host is ignored then, and stopping the server removes the socket file). handler is called with each " +
               "incoming http-request and must return an http-response. Returns a server object. " +
               "Use server-stop to shut it down. Notes: request bodies come with Content-Length or " +
               "Transfer-Encoding: chunked; bodies larger than max-body-bytes are rejected with 413, and bodies " +
               "larger than spool-threshold-bytes are written to a temporary file (http-request-body-file) " +
               "that is deleted after the response; read-timeout-ms bounds each read and the whole request head, and a body must arrive within " +
               "read-timeout-ms plus its size at 16 KB/s (slow clients cannot hold a thread); " +
               " max-threads bounds concurrency; up to max-queued further connections wait for a worker, " +
               "and a connection beyond those, or one that waited longer than read-timeout-ms, is answered " +
               "503 (a negative max-queued rejects at once when all workers are busy). Responses " +
               "may be file responses (sent from the file) or streamed (make-http-stream-response). 0 or " +
               "omitted parameters use defaults: max-threads=32, host=\"0.0.0.0\", read-timeout-ms=30000, " +
               "max-body-bytes=4194304, graceful-stop-ms=10000, spool-threshold-bytes=1048576, " +
               "max-queued=4*max-threads.\n" +
               "Example:\n" +
               "  (define s (tcp-http-serve 8080 (lambda (req) (http-ok \"Hello\"))))\n" +
               "  (define s (tcp-http-serve 8080 handler 16 \"127.0.0.1\"))\n" +
               "  (define s (tcp-http-serve \"/run/myapp/http.sock\" handler))";
    }

    @Override
    public Object apply(SourcePos pos, Object[] arguments) {
        checkArgs(pos, arguments, 2, 9);
        // a string: the path of a Unix domain socket
        String unixPath = Value.isString(arguments[0]) ? new String(Value.asString(arguments[0])) : null;
        int port = unixPath != null ? 0 : IntegerMath.toInt(arguments[0]);
        Lambda handler = Value.asLambda(arguments[1]);
        int maxThreads = arguments.length > 2 ? IntegerMath.toInt(arguments[2]) : 0;
        if (maxThreads <= 0) maxThreads = DEFAULT_MAX_THREADS;
        String host = arguments.length > 3 ? new String(Value.asString(arguments[3])) : "";
        if (host.isEmpty()) host = DEFAULT_HOST;
        int readTimeoutMs = arguments.length > 4 ? IntegerMath.toInt(arguments[4]) : 0;
        if (readTimeoutMs <= 0) readTimeoutMs = DEFAULT_READ_TIMEOUT_MS;
        long maxBodyBytes = arguments.length > 5 ? IntegerMath.toLong(arguments[5]) : 0;
        if (maxBodyBytes <= 0) maxBodyBytes = DEFAULT_MAX_BODY_BYTES;
        int gracefulStopMs = arguments.length > 6 ? IntegerMath.toInt(arguments[6]) : 0;
        if (gracefulStopMs <= 0) gracefulStopMs = DEFAULT_GRACEFUL_STOP_MS;
        long spoolThreshold = arguments.length > 7 ? IntegerMath.toLong(arguments[7]) : 0;
        if (spoolThreshold <= 0) spoolThreshold = DEFAULT_SPOOL_THRESHOLD;
        int maxQueued = arguments.length > 8 ? IntegerMath.toInt(arguments[8]) : 0;
        if (maxQueued == 0) maxQueued = DEFAULT_QUEUE_PER_THREAD * maxThreads;
        if (maxQueued < 0) maxQueued = 0;

        final int maxThreadsF = maxThreads;
        final int readTimeoutF = readTimeoutMs;
        final long maxBodyF = maxBodyBytes;
        final long spoolF = spoolThreshold;

        SchemeServer server;
        try {
            ServerSocket serverSocket;
            if (unixPath != null) {
                serverSocket = UnixServerSocket.listen(unixPath);
            } else {
                serverSocket = new ServerSocket();
                serverSocket.bind(new InetSocketAddress(InetAddress.getByName(host), port));
            }
            server = new SchemeServer(null);
            server.serverSocket = serverSocket;
            server.maxThreads = maxThreadsF;
            server.gracefulStopMs = gracefulStopMs;
            // The fixed pool bounds the threads; its queue holds connections
            // waiting for one. The semaphore admits max-threads + max-queued
            // connections in all, so the queue is bounded too: beyond it a
            // connection gets a fast 503 instead of waiting without end. A short
            // burst therefore waits a little rather than failing.
            ExecutorService executor = Executors.newFixedThreadPool(maxThreadsF);
            server.executor = executor;
            Semaphore sem = new Semaphore(maxThreadsF + maxQueued);
            final long maxWaitNs = readTimeoutMs * 1_000_000L;
            server.sem = sem;

            Thread t = new Thread(() -> {
                while (server.running.get()) {
                    try {
                        if (serverSocket.isClosed()) break;
                        Socket client;
                        try { client = serverSocket.accept(); }
                        catch (java.net.SocketException e) { break; }

                        if (!sem.tryAcquire()) {
                            reject503(client);
                            continue;
                        }

                        final long acceptedAt = System.nanoTime();
                        executor.submit(() -> {
                            HttpBody spooled = null;
                            // Queued for longer than a client is expected to wait:
                            // a 503 now, rather than work for one that has left.
                            if (System.nanoTime() - acceptedAt > maxWaitNs) {
                                sem.release();
                                reject503(client);
                                return;
                            }
                            try (Socket c = client) {
                                c.setSoTimeout(readTimeoutF);
                                InputStream sock = c.getInputStream();
                                // The head in read-timeout-ms overall, the body at
                                // a minimum rate (DeadlineInputStream).
                                DeadlineInputStream raw = new DeadlineInputStream(sock, readTimeoutF);
                                // Read headers byte-by-byte so binary body bytes that
                                // follow are not consumed/decoded by a text Reader.
                                ByteArrayOutputStream headerBuf = new ByteArrayOutputStream(1024);
                                int matched = 0; // matches in "\r\n\r\n"
                                while (matched < 4) {
                                    int b = raw.read();
                                    if (b < 0) return; // client closed
                                    headerBuf.write(b);
                                    if ((matched == 0 || matched == 2) && b == '\r') matched++;
                                    else if ((matched == 1 || matched == 3) && b == '\n') matched++;
                                    else matched = 0;
                                    if (headerBuf.size() > 64 * 1024) return; // header bomb
                                }
                                // HTTP/1.1 headers are 7-bit ASCII; ISO-8859-1 decodes
                                // any byte 0..255 unambiguously to chars 0..255 so
                                // we never lose data.
                                String header = headerBuf.toString(StandardCharsets.ISO_8859_1);
                                // Strip the trailing CRLFCRLF.
                                if (header.endsWith("\r\n\r\n"))
                                    header = header.substring(0, header.length() - 4);
                                String[] lines = header.split("\r\n", -1);
                                if (lines.length == 0) return;
                                String[] parts = lines[0].split(" ");
                                if (parts.length < 2) return;
                                String method = parts[0];
                                String url = parts[1];
                                List<String[]> headers = new ArrayList<>();
                                long contentLength = 0;
                                boolean badLength = false;
                                boolean chunked = false;
                                for (int i = 1; i < lines.length; i++) {
                                    String line = lines[i];
                                    if (line.isEmpty()) continue;
                                    int colon = line.indexOf(':');
                                    if (colon > 0) {
                                        String hname = line.substring(0, colon).trim();
                                        String hval = line.substring(colon + 1).trim();
                                        headers.add(new String[]{hname, hval});
                                        if (hname.equalsIgnoreCase("Content-Length")) {
                                            try { contentLength = Long.parseLong(hval); }
                                            catch (Exception e) { badLength = true; }
                                        }
                                        if (hname.equalsIgnoreCase("Transfer-Encoding") && hval.equalsIgnoreCase("chunked"))
                                            chunked = true;
                                    }
                                }
                                OutputStream out = c.getOutputStream();
                                if (badLength || contentLength < 0) {
                                    writeStatusOnly(out, 400);
                                    return;
                                }
                                if (!chunked && contentLength > maxBodyF) {
                                    writeStatusOnly(out, 413);
                                    lingerClose(c, raw);
                                    return;
                                }
                                byte[] bodyBytes = null;
                                java.nio.file.Path bodyFile = null;
                                if (chunked || contentLength > 0) {
                                    raw.startBody(readTimeoutF, chunked ? -1 : contentLength, maxBodyF);
                                    spooled = HttpBody.read(raw, chunked ? -1 : contentLength, maxBodyF, spoolF);
                                    if (spooled.tooLarge) { writeStatusOnly(out, 413); lingerClose(c, raw); return; }
                                    if (spooled.malformed) { writeStatusOnly(out, 400); lingerClose(c, raw); return; }
                                    bodyBytes = spooled.bytes;
                                    bodyFile = spooled.file;
                                }
                                // The UTF-8 string view (http-request-body) is
                                // decoded on demand.
                                SchemeHttpRequest req = new SchemeHttpRequest(method, url, headers, null, bodyBytes);
                                req.bodyFile = bodyFile;
                                NativeValue reqNV = new NativeValue(req);

                                SchemeHttpResponse resp;
                                try {
                                    VM vm = new VM(modules);
                                    Lambda wrapper = new Lambda(Value.NIL, Instruction.seq(
                                        new Instruction(Opcode.ARGS, 0),
                                        new Instruction(Opcode.CONST, reqNV),
                                        new Instruction(Opcode.CONST, handler),
                                        new Instruction(Opcode.CALLJ, 1)));
                                    Object result = vm.execute(wrapper);
                                    if (Value.isNativeValue(result) && Value.asNativeValue(result).value instanceof SchemeHttpResponse) {
                                        resp = (SchemeHttpResponse) Value.asNativeValue(result).value;
                                    } else {
                                        logHandlerError(method, url, "handler did not return an http-response");
                                        resp = new SchemeHttpResponse(500, new ArrayList<>(), "Internal Server Error");
                                    }
                                } catch (Exception ex) {
                                    // The error text can carry request data or
                                    // internals: log it, never send it.
                                    logHandlerError(method, url, "raised: " + ex.getMessage());
                                    resp = new SchemeHttpResponse(500, new ArrayList<>(), "Internal Server Error");
                                } catch (StackOverflowError ex) {
                                    logHandlerError(method, url, "raised: stack overflow");
                                    resp = new SchemeHttpResponse(500, new ArrayList<>(), "Internal Server Error");
                                }

                                if (resp.websocket != null) {
                                    upgrade(c, sock, out, method, url, headers, resp);
                                    return;
                                }

                                StringBuilder sb = new StringBuilder();
                                sb.append("HTTP/1.1 ").append(resp.status).append(" ").append(statusText(resp.status)).append("\r\n");
                                boolean hasContentLength = false;
                                boolean hasContentType = false;
                                for (String[] h : resp.headers) {
                                    // Strip any CR/LF/NUL the handler may have
                                    // placed into a header value: those would
                                    // split the response and let a caller
                                    // inject arbitrary headers.
                                    String hn = sanitizeHeader(h[0]);
                                    String hv = sanitizeHeader(h[1]);
                                    sb.append(hn).append(": ").append(hv).append("\r\n");
                                    if (hn.equalsIgnoreCase("Content-Length")) hasContentLength = true;
                                    if (hn.equalsIgnoreCase("Content-Type")) hasContentType = true;
                                }
                                byte[] respBytes = resp.filePath == null && resp.writer == null
                                    ? resp.getBodyBytes() : null;
                                long length = respBytes != null ? respBytes.length : resp.bodyLength();
                                // A streamed body has no length: it ends when
                                // the connection closes.
                                if (!hasContentLength && length >= 0) sb.append("Content-Length: ").append(length).append("\r\n");
                                if (!hasContentType) sb.append("Content-Type: text/plain; charset=utf-8\r\n");
                                sb.append("Connection: close\r\n\r\n");
                                out.write(sb.toString().getBytes(StandardCharsets.UTF_8));
                                // HEAD: the headers of the GET response
                                // (Content-Length included), no body.
                                if (!method.equalsIgnoreCase("HEAD")) {
                                    if (respBytes != null) out.write(respBytes);
                                    else if (resp.filePath != null) sendFilePart(out, resp);
                                    else writeStream(out, resp.writer, method, url);
                                }
                                out.flush();
                            } catch (java.net.SocketTimeoutException ex) {
                                // slow client — silent
                            } catch (java.io.IOException ex) {
                                // dropped client — silent
                            } catch (Exception ex) {
                                System.err.println("tcp-http-serve handler error: " + ex.getMessage());
                            } finally {
                                if (spooled != null) spooled.discard();
                                sem.release();
                            }
                        });
                    } catch (Exception ex) {
                        if (server.running.get())
                            System.err.println("tcp-http-serve accept error: " + ex.getMessage());
                    }
                }
                try { serverSocket.close(); } catch (Exception ignored) {}
            });
            t.setDaemon(true);
            server.thread = t;
            t.start();
        } catch (Exception e) {
            throw new SchemeError(pos, "tcp-http-serve: " + e.getMessage());
        }

        return new NativeValue(server);
    }

    private static void writeStatusOnly(OutputStream out, int status) throws IOException {
        String r = "HTTP/1.1 " + status + " " + statusText(status)
            + "\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
        out.write(r.getBytes(StandardCharsets.UTF_8));
    }

    // After an early error response: stop sending, and read what the
    // client still sends (up to 16 MB or 2 s) before closing, so that a
    // client busy uploading gets to read the response instead of a reset.
    private static void lingerClose(Socket c, InputStream in) {
        try {
            c.getOutputStream().flush();
            c.shutdownOutput();
            c.setSoTimeout(2000);
            byte[] buf = new byte[65536];
            long left = 16L * 1024 * 1024;
            long deadline = System.currentTimeMillis() + 2000;
            while (left > 0 && System.currentTimeMillis() < deadline) {
                int r = in.read(buf);
                if (r < 0) break;
                left -= r;
            }
        } catch (IOException ignored) {
        }
    }

    private static void sendFilePart(OutputStream out, SchemeHttpResponse resp) throws IOException {
        try (RandomAccessFile f = new RandomAccessFile(resp.filePath, "r")) {
            f.seek(resp.fileOffset);
            byte[] buf = new byte[65536];
            long left = resp.fileLength;
            while (left > 0) {
                int r = f.read(buf, 0, (int) Math.min(buf.length, left));
                if (r <= 0) break; // the file shrank: the client sees a short body
                out.write(buf, 0, r);
                left -= r;
            }
        }
    }

    // An output stream that remembers whether writing to the client failed.
    private static final class TrackingOutputStream extends FilterOutputStream {
        boolean failed;
        TrackingOutputStream(OutputStream out) { super(out); }
        @Override public void write(int b) throws IOException {
            try { out.write(b); } catch (IOException e) { failed = true; throw e; }
        }
        @Override public void write(byte[] b, int off, int len) throws IOException {
            try { out.write(b, off, len); } catch (IOException e) { failed = true; throw e; }
        }
        @Override public void flush() throws IOException {
            try { out.flush(); } catch (IOException e) { failed = true; throw e; }
        }
    }

    // Calls (writer port) with a binary port to the client.
    private void writeStream(OutputStream out, Lambda writer, String method, String url) throws IOException {
        TrackingOutputStream tracked = new TrackingOutputStream(out);
        BinaryOutputStream port = new BinaryOutputStream(tracked, false);
        try {
            VM vm = new VM(modules);
            Lambda wrapper = new Lambda(Value.NIL, Instruction.seq(
                new Instruction(Opcode.ARGS, 0),
                new Instruction(Opcode.CONST, port),
                new Instruction(Opcode.CONST, writer),
                new Instruction(Opcode.CALLJ, 1)));
            vm.execute(wrapper);
        } catch (Exception ex) {
            // A client that went away ends the body normally; anything
            // else is the writer's error.
            if (!tracked.failed) logHandlerError(method, url, "stream writer raised: " + ex.getMessage());
        }
        if (!tracked.failed) port.flush();
    }

    private static String headerValue(List<String[]> headers, String name) {
        for (String[] h : headers) if (h[0].equalsIgnoreCase(name)) return h[1];
        return null;
    }

    // True if a comma-separated header value has token (case-insensitive).
    private static boolean hasToken(String value, String token) {
        if (value == null) return false;
        for (String t : value.split(",")) if (t.trim().equalsIgnoreCase(token)) return true;
        return false;
    }

    // The handler returned http-websocket-upgrade: check the handshake
    // (RFC 6455, 4.2.1), switch protocols, and run (handler ws) on this
    // connection; it holds one of the server's threads until it returns.
    private void upgrade(Socket c, InputStream raw, OutputStream out, String method, String url,
                         List<String[]> headers, SchemeHttpResponse resp) throws IOException {
        String key = headerValue(headers, "Sec-WebSocket-Key");
        if (!method.equals("GET") || !hasToken(headerValue(headers, "Upgrade"), "websocket")
                || !hasToken(headerValue(headers, "Connection"), "upgrade") || key == null || key.isEmpty()) {
            writeStatusOnly(out, 400);
            return;
        }
        if (!"13".equals(headerValue(headers, "Sec-WebSocket-Version"))) {
            out.write(("HTTP/1.1 426 Upgrade Required\r\nSec-WebSocket-Version: 13\r\n"
                + "Content-Length: 0\r\nConnection: close\r\n\r\n").getBytes(StandardCharsets.UTF_8));
            return;
        }
        StringBuilder sb = new StringBuilder();
        sb.append("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n");
        sb.append("Sec-WebSocket-Accept: ").append(SchemeWebSocket.acceptKey(key)).append("\r\n");
        for (String[] h : resp.headers)
            sb.append(sanitizeHeader(h[0])).append(": ").append(sanitizeHeader(h[1])).append("\r\n");
        sb.append("\r\n");
        out.write(sb.toString().getBytes(StandardCharsets.UTF_8));
        out.flush();
        c.setSoTimeout(0);           // a WebSocket may be quiet for long; see ws-receive's timeout
        c.setKeepAlive(true);
        SchemeWebSocket ws = new SchemeWebSocket(raw, out, true, c);
        try {
            VM vm = new VM(modules);
            Lambda wrapper = new Lambda(Value.NIL, Instruction.seq(
                new Instruction(Opcode.ARGS, 0),
                new Instruction(Opcode.CONST, new NativeValue(ws)),
                new Instruction(Opcode.CONST, resp.websocket),
                new Instruction(Opcode.CALLJ, 1)));
            vm.execute(wrapper);
        } catch (Exception ex) {
            if (!ws.isClosed()) logHandlerError(method, url, "websocket handler raised: " + ex.getMessage());
        } finally {
            ws.close(1000);
            ws.shutdown();
        }
    }

    private static String sanitizeHeader(String s) {
        if (s == null) return "";
        StringBuilder b = new StringBuilder(s.length());
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (c == '\r' || c == '\n' || c == '\0') continue;
            b.append(c);
        }
        return b.toString();
    }

    // One stderr line in the (scm log) format:
    //   YYYY-MM-DD HH:MM:SS ERROR [http] <method> <url> <detail>
    private static void logHandlerError(String method, String url, String detail) {
        String ts = java.time.LocalDateTime.now()
            .format(java.time.format.DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm:ss"));
        System.err.println(ts + " ERROR [http] " + method + " " + url + " " + detail);
    }

    private static String statusText(int status) {
        switch (status) {
            case 100: return "Continue";
            case 101: return "Switching Protocols";
            case 200: return "OK";
            case 201: return "Created";
            case 202: return "Accepted";
            case 204: return "No Content";
            case 206: return "Partial Content";
            case 301: return "Moved Permanently";
            case 302: return "Found";
            case 303: return "See Other";
            case 304: return "Not Modified";
            case 307: return "Temporary Redirect";
            case 308: return "Permanent Redirect";
            case 400: return "Bad Request";
            case 401: return "Unauthorized";
            case 403: return "Forbidden";
            case 404: return "Not Found";
            case 405: return "Method Not Allowed";
            case 406: return "Not Acceptable";
            case 408: return "Request Timeout";
            case 409: return "Conflict";
            case 410: return "Gone";
            case 411: return "Length Required";
            case 412: return "Precondition Failed";
            case 413: return "Payload Too Large";
            case 414: return "URI Too Long";
            case 415: return "Unsupported Media Type";
            case 416: return "Range Not Satisfiable";
            case 422: return "Unprocessable Content";
            case 428: return "Precondition Required";
            case 429: return "Too Many Requests";
            case 431: return "Request Header Fields Too Large";
            case 500: return "Internal Server Error";
            case 501: return "Not Implemented";
            case 502: return "Bad Gateway";
            case 503: return "Service Unavailable";
            case 504: return "Gateway Timeout";
            default:  return "Unknown";
        }
    }
}
