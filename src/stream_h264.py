import argparse
import os
import socket
import struct
import subprocess
import sys
import time


def parse_args():
    p = argparse.ArgumentParser(description="Ultra-low-latency H.264 NVENC streamer for TRYX Panorama 360 (cm01)")
    p.add_argument("--host", default="127.0.0.1")
    p.add_argument("--port", type=int, default=27189)
    p.add_argument("--fps", type=int, default=60)
    p.add_argument("--bitrate", default="8M")
    p.add_argument("--bufsize", default="500k")
    p.add_argument("--monitor-idx", type=int, default=0)
    p.add_argument("--offset-x", type=int, default=0)
    p.add_argument("--offset-y", type=int, default=0)
    p.add_argument("--capture-w", type=int, default=2240)
    p.add_argument("--capture-h", type=int, default=1080)
    p.add_argument("--capture", choices=["auto", "ddagrab", "gdigrab"], default="auto")
    p.add_argument("--duration", type=float, default=0.0, help="Seconds to stream (0 = until Ctrl+C)")
    return p.parse_args()


def connect_with_retry(host: str, port: int, timeout: float = 8.0) -> socket.socket:
    deadline = time.time() + timeout
    last_err = None
    while time.time() < deadline:
        try:
            sock = socket.create_connection((host, port), timeout=2.0)
            sock.settimeout(None)
            sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 128 * 1024)
            return sock
        except OSError as e:
            last_err = e
            time.sleep(0.15)
    raise RuntimeError(f"Failed to connect to {host}:{port}: {last_err}")


def build_ffmpeg_cmd(args, mode: str) -> list:
    enc = [
        "-c:v", "h264_nvenc",
        "-profile:v", "baseline",
        "-preset", "p1",
        "-tune", "ull",
        "-zerolatency", "1",
        "-bf", "0",
        "-refs", "1",
        "-dpb_size", "1",
        "-g", str(args.fps),
        "-forced-idr", "1",
        "-rc", "cbr",
        "-b:v", args.bitrate,
        "-maxrate", args.bitrate,
        "-bufsize", args.bufsize,
        "-aud", "1",
        "-f", "h264",
        "-flush_packets", "1",
        "-",
    ]
    if mode == "ddagrab":
        return [
            "ffmpeg",
            "-loglevel", "error",
            "-fflags", "nobuffer",
            "-flags", "low_delay",
            "-filter_complex",
            f"ddagrab=output_idx={args.monitor_idx}:framerate={args.fps}:draw_mouse=1",
        ] + enc
    vf = "format=nv12" if (args.capture_w == 2240 and args.capture_h == 1080) else "scale=2240:1080,format=nv12"
    return [
        "ffmpeg",
        "-loglevel", "error",
        "-fflags", "nobuffer",
        "-flags", "low_delay",
        "-f", "gdigrab",
        "-framerate", str(args.fps),
        "-offset_x", str(args.offset_x),
        "-offset_y", str(args.offset_y),
        "-video_size", f"{args.capture_w}x{args.capture_h}",
        "-i", "desktop",
        "-vf", vf,
    ] + enc


AUD = b"\x00\x00\x00\x01\x09"


def stream_with_mode(sock: socket.socket, args, mode: str) -> int:
    cmd = build_ffmpeg_cmd(args, mode)
    proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, bufsize=0)
    fd = proc.stdout.fileno()
    buf = bytearray()
    frames = 0
    total_bytes = 0
    start = time.time()

    try:
        while True:
            if args.duration > 0 and (time.time() - start) >= args.duration:
                break
            chunk = os.read(fd, 131072)
            if not chunk:
                break
            buf.extend(chunk)
            while True:
                first = buf.find(AUD)
                if first == -1:
                    break
                if first > 0:
                    del buf[:first]
                second = buf.find(AUD, 5)
                if second == -1:
                    break
                au = bytes(buf[:second])
                del buf[:second]
                sock.sendall(struct.pack(">I", len(au)) + au)
                frames += 1
                total_bytes += len(au)
                if frames == 1 or frames % 120 == 0:
                    elapsed = max(0.001, time.time() - start)
                    mbps = (total_bytes * 8.0) / elapsed / 1_000_000.0
                    print(
                        f"[{mode}] SENT frames={frames} fps={frames/elapsed:.1f} last_bytes={len(au)} bitrate={mbps:.1f}Mbps",
                        flush=True,
                    )
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=3)
        except subprocess.TimeoutExpired:
            proc.kill()
        stderr_out = proc.stderr.read().decode("utf-8", errors="replace").strip()
        elapsed = max(0.001, time.time() - start)
        if frames == 0 and stderr_out:
            print(f"[{mode}] FFMPEG_ERR: {stderr_out}", flush=True)
        print(f"[{mode}] DONE frames={frames} elapsed={elapsed:.1f}s avg_fps={frames/elapsed:.1f}", flush=True)
    return frames


def main():
    args = parse_args()
    sock = connect_with_retry(args.host, args.port)
    print(f"CONNECTED {args.host}:{args.port} (nodelay, no timeout, baseline zerocopy)", flush=True)

    modes = ["ddagrab", "gdigrab"] if args.capture == "auto" else [args.capture]
    try:
        for mode in modes:
            print(f"TRY_CAPTURE:{mode}", flush=True)
            sent = stream_with_mode(sock, args, mode)
            if sent > 0 or args.capture != "auto":
                break
            print(f"FALLBACK from {mode}", flush=True)
    except (KeyboardInterrupt, BrokenPipeError, ConnectionResetError):
        pass
    finally:
        sock.close()


if __name__ == "__main__":
    sys.exit(main())
