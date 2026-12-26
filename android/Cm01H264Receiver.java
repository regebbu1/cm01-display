import android.graphics.PixelFormat;
import android.media.MediaCodec;
import android.media.MediaFormat;
import android.os.Looper;
import android.view.Surface;
import android.view.SurfaceControl;
import java.io.BufferedInputStream;
import java.io.DataInputStream;
import java.io.EOFException;
import java.lang.reflect.Constructor;
import java.lang.reflect.Method;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.ByteBuffer;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicLong;

public class Cm01H264Receiver {
    private static final int WIDTH = 2240;
    private static final int HEIGHT = 1080;
    private static final int PORT = 27189;
    private static final int MAX_AU_BYTES = 4 * 1024 * 1024;

    private static volatile SurfaceControl sSc;
    private static volatile Surface sSurface;
    private static volatile MediaCodec sCodec;
    private static final AtomicBoolean sRunning = new AtomicBoolean(true);
    private static final AtomicBoolean sCleaned = new AtomicBoolean(false);

    private static SurfaceControl createSurfaceControl(String name, int w, int h) throws Exception {
        try {
            Class<?> sessionCls = Class.forName("android.view.SurfaceSession");
            Object session = sessionCls.getDeclaredConstructor().newInstance();
            Constructor<SurfaceControl.Builder> ctor =
                SurfaceControl.Builder.class.getDeclaredConstructor(sessionCls);
            SurfaceControl.Builder b = ctor.newInstance(session);
            return b.setName(name)
                    .setBufferSize(w, h)
                    .setFormat(PixelFormat.RGBA_8888)
                    .build();
        } catch (Throwable t) {
            return new SurfaceControl.Builder()
                    .setName(name)
                    .setBufferSize(w, h)
                    .setFormat(PixelFormat.RGBA_8888)
                    .build();
        }
    }

    private static void invokeTx(SurfaceControl.Transaction tx, String method, Class<?>[] types, Object... args) {
        try {
            Method m = tx.getClass().getMethod(method, types);
            m.invoke(tx, args);
        } catch (Throwable ignore) {}
    }

    private static void cleanup() {
        sRunning.set(false);
        if (!sCleaned.compareAndSet(false, true)) {
            return;
        }
        MediaCodec codec = sCodec;
        Surface s = sSurface;
        SurfaceControl sc = sSc;
        sCodec = null;
        sSurface = null;
        sSc = null;
        try { if (codec != null) codec.stop(); } catch (Throwable ignore) {}
        try { if (codec != null) codec.release(); } catch (Throwable ignore) {}
        try {
            if (sc != null) {
                SurfaceControl.Transaction tx = new SurfaceControl.Transaction();
                invokeTx(tx, "remove", new Class<?>[]{SurfaceControl.class}, sc);
                tx.apply();
            }
        } catch (Throwable ignore) {}
        try { if (s != null) s.release(); } catch (Throwable ignore) {}
        try { if (sc != null) sc.release(); } catch (Throwable ignore) {}
        System.out.println("RECEIVER_CLEANED");
        System.out.flush();
    }

    private static MediaCodec createAndStartDecoder(Surface surface) throws Exception {
        MediaCodec codec;
        String chosen = "OMX.rk.video_decoder.avc";
        try {
            codec = MediaCodec.createByCodecName(chosen);
        } catch (Throwable t) {
            chosen = "default";
            codec = MediaCodec.createDecoderByType("video/avc");
        }
        System.out.println("CODEC:" + chosen + " (" + codec.getName() + ")");
        System.out.flush();

        MediaFormat format = MediaFormat.createVideoFormat("video/avc", WIDTH, HEIGHT);
        format.setInteger(MediaFormat.KEY_OPERATING_RATE, 120);
        format.setInteger(MediaFormat.KEY_PRIORITY, 0);
        try {
            codec.configure(format, surface, null, 0);
        } catch (Throwable t) {
            System.out.println("CONFIGURE_FALLBACK:" + t);
            System.out.flush();
            MediaFormat simple = MediaFormat.createVideoFormat("video/avc", WIDTH, HEIGHT);
            codec.configure(simple, surface, null, 0);
        }
        codec.start();
        return codec;
    }

    private static boolean hasSliceNal(byte[] data, int len) {
        for (int i = 0; i + 4 < len; i++) {
            if (data[i] == 0 && data[i + 1] == 0) {
                int start = -1;
                if (data[i + 2] == 1) {
                    start = i + 3;
                } else if (data[i + 2] == 0 && data[i + 3] == 1) {
                    start = i + 4;
                }
                if (start != -1 && start < len) {
                    int nalType = data[start] & 0x1F;
                    if (nalType == 1 || nalType == 5) {
                        return true;
                    }
                    i = start;
                }
            }
        }
        return false;
    }

    public static void main(String[] args) throws Exception {
        Looper.prepareMainLooper();
        Runtime.getRuntime().addShutdownHook(new Thread(Cm01H264Receiver::cleanup));

        int port = PORT;
        if (args.length > 0) {
            port = Integer.parseInt(args[0]);
        }

        ServerSocket server = new ServerSocket(port, 1, InetAddress.getByName("127.0.0.1"));
        System.out.println("LISTENING:" + port);
        System.out.flush();

        try (Socket socket = server.accept();
             DataInputStream in = new DataInputStream(new BufferedInputStream(socket.getInputStream(), 64 * 1024))) {
            socket.setTcpNoDelay(true);
            socket.setReceiveBufferSize(128 * 1024);
            final long connectNs = System.nanoTime();
            System.out.println("CLIENT_CONNECTED");
            System.out.flush();

            sSc = createSurfaceControl("cm01_h264", WIDTH, HEIGHT);
            SurfaceControl.Transaction tx = new SurfaceControl.Transaction();
            invokeTx(tx, "setLayer", new Class<?>[]{SurfaceControl.class, int.class}, sSc, 0x40000000);
            invokeTx(tx, "setPosition", new Class<?>[]{SurfaceControl.class, float.class, float.class}, sSc, 0f, 0f);
            invokeTx(tx, "setVisibility", new Class<?>[]{SurfaceControl.class, boolean.class}, sSc, true);
            invokeTx(tx, "show", new Class<?>[]{SurfaceControl.class}, sSc);
            tx.apply();

            sSurface = new Surface(sSc);
            sCodec = createAndStartDecoder(sSurface);

            final AtomicLong rendered = new AtomicLong(0);
            final MediaCodec codec = sCodec;

            Thread drainThread = new Thread(() -> {
                MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
                while (sRunning.get()) {
                    int outIdx;
                    try {
                        outIdx = codec.dequeueOutputBuffer(info, 10000);
                    } catch (Throwable t) {
                        if (sRunning.get()) {
                            System.out.println("OUT_ERR:" + t);
                            System.out.flush();
                        }
                        break;
                    }
                    if (outIdx >= 0) {
                        try {
                            codec.releaseOutputBuffer(outIdx, true);
                            long count = rendered.incrementAndGet();
                            if (count == 1) {
                                long firstMs = (System.nanoTime() - connectNs) / 1_000_000L;
                                System.out.println("RENDERED:1 first_frame_ms=" + firstMs);
                                System.out.flush();
                            } else if (count % 120 == 0) {
                                System.out.println("RENDERED:" + count);
                                System.out.flush();
                            }
                        } catch (Throwable t) {
                            break;
                        }
                    } else if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        try {
                            System.out.println("OUT_FMT:" + codec.getOutputFormat());
                            System.out.flush();
                        } catch (Throwable ignore) {}
                    }
                }
            }, "cm01-drain");
            drainThread.start();

            byte[] buf = new byte[128 * 1024];
            long queued = 0;
            long startNs = System.nanoTime();
            while (sRunning.get()) {
                int len;
                try {
                    len = in.readInt();
                } catch (EOFException eof) {
                    break;
                }
                if (len <= 0 || len > MAX_AU_BYTES) {
                    System.out.println("BAD_AU_LEN:" + len);
                    System.out.flush();
                    break;
                }
                if (len > buf.length) {
                    buf = new byte[len];
                }
                in.readFully(buf, 0, len);

                int inIdx = -1;
                while (sRunning.get() && inIdx < 0) {
                    inIdx = codec.dequeueInputBuffer(10000);
                }
                if (inIdx < 0) {
                    break;
                }
                ByteBuffer inBuf = codec.getInputBuffer(inIdx);
                if (inBuf == null) {
                    codec.queueInputBuffer(inIdx, 0, 0, 0, 0);
                    continue;
                }
                inBuf.clear();
                inBuf.put(buf, 0, len);
                long ptsUs = (System.nanoTime() - startNs) / 1000L;
                codec.queueInputBuffer(inIdx, 0, len, ptsUs, 0);
                queued++;
            }

            sRunning.set(false);
            try { drainThread.join(1000); } catch (InterruptedException ignore) {}
            System.out.println("STREAM_ENDED queued=" + queued + " rendered=" + rendered.get());
            System.out.flush();
        } finally {
            try { server.close(); } catch (Throwable ignore) {}
            cleanup();
        }
    }
}
