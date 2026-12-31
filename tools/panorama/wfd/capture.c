// One named Wayland output -> raw NUT on stdout. One ext-image-copy session for the entire recording,
// including fractional scales. Region capture leaks managed sessions on Hyprland 0.57.2.
#define _GNU_SOURCE
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#ifdef CAST_SCALE
#include <libavutil/cpu.h>
#include <libavutil/imgutils.h>
#include <libavutil/opt.h>
#include <libswscale/swscale.h>
#endif
#include <wayland-client.h>
#include "ext-image-capture-source.h"
#include "ext-image-copy-capture.h"

typedef struct ext_image_copy_capture_session_v1 Session;
typedef struct ext_image_copy_capture_frame_v1 Frame;
static struct wl_display *display;
static struct wl_output *output;
static struct wl_shm *shm;
static struct ext_output_image_capture_source_manager_v1 *sources;
static struct ext_image_copy_capture_manager_v1 *copies;
static const char *wanted;
static uint32_t width, height, format = UINT32_MAX;
static bool configured, ready;
static volatile sig_atomic_t stop;
static void terminate(int sig) { stop = 1; }

static void fail(const char *why) {
    fprintf(stderr, "Capture failed: %s\n", why);
    exit(1);
}

static void name(void *d, struct wl_output *o, const char *s) {
    if (!strcmp(s, wanted)) output = o;
}
static void geometry(void *d, struct wl_output *o, int x, int y, int w, int h, int sub, const char *make, const char *model, int transform) {}
static void mode(void *d, struct wl_output *o, uint32_t flags, int w, int h, int hz) {}
static void done(void *d, struct wl_output *o) {}
static void scale(void *d, struct wl_output *o, int n) {}
static void description(void *d, struct wl_output *o, const char *s) {}
static const struct wl_output_listener monitor = {geometry, mode, done, scale, name, description};

static void global(void *d, struct wl_registry *r, uint32_t id, const char *interface, uint32_t version) {
    if (!strcmp(interface, "wl_output") && version >= 4) {
        struct wl_output *o = wl_registry_bind(r, id, &wl_output_interface, 4);
        wl_output_add_listener(o, &monitor, NULL);
    } else if (!strcmp(interface, "wl_shm"))
        shm = wl_registry_bind(r, id, &wl_shm_interface, 1);
    else if (!strcmp(interface, "ext_output_image_capture_source_manager_v1"))
        sources = wl_registry_bind(r, id, &ext_output_image_capture_source_manager_v1_interface, 1);
    else if (!strcmp(interface, "ext_image_copy_capture_manager_v1"))
        copies = wl_registry_bind(r, id, &ext_image_copy_capture_manager_v1_interface, 1);
}
static void removed(void *d, struct wl_registry *r, uint32_t id) {}
static const struct wl_registry_listener registry = {global, removed};

static void size(void *d, Session *s, uint32_t w, uint32_t h) {
    if (configured && (w != width || h != height)) fail("output resized");
    width = w;
    height = h;
}
static void shm_format(void *d, Session *s, uint32_t f) {
    if (!configured && (f == WL_SHM_FORMAT_XRGB8888 || f == WL_SHM_FORMAT_ARGB8888)) format = f;
}
static void device(void *d, Session *s, struct wl_array *a) {}
static void dma(void *d, Session *s, uint32_t f, struct wl_array *mods) {}
static void configure(void *d, Session *s) { configured = true; }
static void stopped(void *d, Session *s) { fail("output stopped"); }
static const struct ext_image_copy_capture_session_v1_listener constraints = {size, shm_format, device, dma, configure, stopped};

static void transformed(void *d, Frame *f, uint32_t transform) { if (transform) fail("unsupported transform"); }
static void damaged(void *d, Frame *f, int x, int y, int w, int h) {}
static void presented(void *d, Frame *f, uint32_t hi, uint32_t lo, uint32_t ns) {}
static void received(void *d, Frame *f) { ready = true; }
static void failed(void *d, Frame *f, uint32_t reason) { fail("copy refused"); }
static const struct ext_image_copy_capture_frame_v1_listener frames = {transformed, damaged, presented, received, failed};

static Session *open_output(void) {
    display = wl_display_connect(NULL);
    if (!display) fail("no Wayland connection");
    struct wl_registry *r = wl_display_get_registry(display);
    wl_registry_add_listener(r, &registry, NULL);
    if (wl_display_roundtrip(display) < 0 || wl_display_roundtrip(display) < 0 || !output)
        fail("requested output not found");
    if (!shm || !sources || !copies) fail("ext-image-copy-capture unavailable");
    struct ext_image_capture_source_v1 *source = ext_output_image_capture_source_manager_v1_create_source(sources, output);
    Session *session = ext_image_copy_capture_manager_v1_create_session(copies, source, EXT_IMAGE_COPY_CAPTURE_MANAGER_V1_OPTIONS_PAINT_CURSORS);
    ext_image_capture_source_v1_destroy(source);
    ext_image_copy_capture_session_v1_add_listener(session, &constraints, NULL);
    while (!configured)
        if (wl_display_dispatch(display) < 0) fail("no buffer constraints");
    if (!width || !height || (uint64_t)width * height > INT32_MAX / 8 || format == UINT32_MAX)
        fail("no supported shared memory format");
    return session;
}

static AVFormatContext *open_video(int fps, int w, int h, enum AVPixelFormat format) {
    AVFormatContext *v = NULL;
    if (avformat_alloc_output_context2(&v, NULL, "nut", NULL) < 0 || avio_open(&v->pb, "pipe:1", AVIO_FLAG_WRITE) < 0)
        fail("could not open NUT stream");
    AVStream *stream = avformat_new_stream(v, NULL);
    if (!stream) fail("no video stream");
    stream->time_base = (AVRational){1, fps};
    stream->avg_frame_rate = (AVRational){fps, 1};
    AVCodecParameters *p = stream->codecpar;
    p->codec_type = AVMEDIA_TYPE_VIDEO;
    p->codec_id = AV_CODEC_ID_RAWVIDEO;
    p->width = w;
    p->height = h;
    p->format = format;
    p->codec_tag = avcodec_pix_fmt_to_codec_tag(p->format);
    if (avformat_write_header(v, NULL) < 0) fail("writing NUT header");
    return v;
}

static Frame *request(Session *s, struct wl_buffer *buffer) {
    Frame *frame = ext_image_copy_capture_session_v1_create_frame(s);
    ext_image_copy_capture_frame_v1_add_listener(frame, &frames, NULL);
    ext_image_copy_capture_frame_v1_attach_buffer(frame, buffer);
    ext_image_copy_capture_frame_v1_damage_buffer(frame, 0, 0, width, height);
    ext_image_copy_capture_frame_v1_capture(frame);
    if (wl_display_flush(display) < 0) fail("could not request frame");
    return frame;
}

static int64_t now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1000000000LL + t.tv_nsec;
}

static void sleep_until(int64_t deadline) {
    if (deadline <= now()) return;
    struct timespec t = {deadline / 1000000000, deadline % 1000000000};
    clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &t, NULL);
}

int main(int argc, char **argv) {
    if (argc != 5) fail("expected OUTPUT FPS WIDTH HEIGHT");
    wanted = argv[1];
    const int fps = atoi(argv[2]);
    if (fps < 1 || fps > 60) fail("bad frame rate");
    Session *s = open_output();
    const int bytes = width * height * 4;
    // Keep a readable tail after the last row for SIMD readers, including the second buffer.
    const size_t mapping = (size_t)2 * bytes + AV_INPUT_BUFFER_PADDING_SIZE;
    int fd = memfd_create("cast", MFD_CLOEXEC);
    if (fd < 0 || ftruncate(fd, mapping)) fail("could not size buffers");
    uint8_t *pixels = mmap(NULL, mapping, PROT_READ, MAP_SHARED, fd, 0);
    if (pixels == MAP_FAILED) fail("could not map buffers");
    struct wl_shm_pool *pool = wl_shm_create_pool(shm, fd, 2 * bytes);
    close(fd);
    struct wl_buffer *buffers[2];
    for (int i = 0; i < 2; i++)
        buffers[i] = wl_shm_pool_create_buffer(pool, i * bytes, width, height, width * 4, format);
    wl_shm_pool_destroy(pool);

    signal(SIGINT, terminate);
    signal(SIGTERM, terminate);
    signal(SIGPIPE, SIG_IGN);
    int w = width, h = height;
    enum AVPixelFormat video_format = AV_PIX_FMT_BGR0;
#ifdef CAST_SCALE
    // At 2880x1620 -> 720p60 this keeps a gigabyte per second out of the pipe. Leave padding,
    // odd strides and aspect changes to FFmpeg. A tightly packed YUV picture needs no row copies.
    const int tw = atoi(argv[3]), th = atoi(argv[4]);
    struct SwsContext *scale = NULL;
    AVFrame *src = NULL, *dst = NULL;
    int scaled_bytes = 0;
    if (tw > 0 && th > 0 && tw < w && tw % 32 == 0 && th % 2 == 0 && (int64_t)tw * h == (int64_t)th * w) {
        scale = sws_alloc_context();
        src = av_frame_alloc();
        dst = av_frame_alloc();
        if (!scale || !src || !dst) fail("allocating scaler");
        int cpus = av_cpu_count();
        if (av_opt_set_int(scale, "threads", FFMIN(cpus, 12), 0) < 0) fail("setting scaler threads");
        src->width = w;
        src->height = h;
        src->format = video_format;
        src->linesize[0] = w * 4;
        dst->width = w = tw;
        dst->height = h = th;
        dst->format = video_format = AV_PIX_FMT_YUV420P;
        scaled_bytes = av_image_alloc(dst->data, dst->linesize, w, h, video_format, 1);
        if (scaled_bytes < 0) fail("allocating scaled picture");
    }
#endif
    AVFormatContext *v = open_video(fps, w, h, video_format);
    struct pollfd input = { .fd = wl_display_get_fd(display), .events = POLLIN };
    const int64_t period = 1000000000LL / fps;
    int64_t start = now(), tick = 0;
    int back = 0, status = 0;
    Frame *frame = request(s, buffers[back]);
    while (!stop) {
        const int64_t due = start + tick * period;
        // At 30 Hz, asking for the next picture a whole frame early adds avoidable delay.
        if (!frame) {
            sleep_until(due - 1000000000 / 60);
            if (stop) break;
            frame = request(s, buffers[back]);
        }
        // A static screen need not produce another event. Keep sending the last completed buffer.
        while (!ready && !stop) {
            const int64_t wait = due + period - now();
            int ms = !tick ? -1 : wait > 0 ? (int)((wait + 999999) / 1000000) : 0;
            int n = poll(&input, 1, ms);
            if (n == 0 || stop) break;
            if (n < 0 || wl_display_dispatch(display) < 0) fail("display disconnected");
        }
        if (stop) break;
        if (ready) {
            ext_image_copy_capture_frame_v1_destroy(frame);
            frame = NULL;
            ready = false;
            back ^= 1;
        }
        sleep_until(due);
        if (stop) break;
        // At 60 Hz overlap the next capture with writing the front buffer to FFmpeg.
        if (!frame && fps == 60) frame = request(s, buffers[back]);
        if (!tick) start = now();
        AVPacket packet = { .data = pixels + (back ^ 1) * bytes, .size = bytes, .flags = AV_PKT_FLAG_KEY };
#ifdef CAST_SCALE
        if (scale) {
            // Alternating buffers identify fresh copies. A still screen can reuse the converted frame.
            if (src->data[0] != packet.data) {
                src->data[0] = packet.data;
                if (sws_scale_frame(scale, dst, src) < 0) fail("scaling picture");
            }
            packet.data = dst->data[0];
            packet.size = scaled_bytes;
        }
#endif
        packet.pts = packet.dts = av_rescale_q(tick, (AVRational){1, fps}, v->streams[0]->time_base);
        int written = av_write_frame(v, &packet);
        avio_flush(v->pb);
        if (written < 0 || v->pb->error) {
            if (!stop) {
                fprintf(stderr, "Capture failed: writing frame\n");
                status = 1;
            }
            break;
        }
        // A slow encoder must not leave the recorder chasing old deadlines.
        tick++;
        int64_t elapsed = (now() - start) / period;
        if (elapsed > tick) tick = elapsed;
    }
    if (frame) ext_image_copy_capture_frame_v1_destroy(frame);
    ext_image_copy_capture_session_v1_destroy(s);
    wl_display_flush(display);
    wl_display_disconnect(display);
    av_write_trailer(v);
    avio_closep(&v->pb);
    avformat_free_context(v);
#ifdef CAST_SCALE
    if (dst) av_freep(&dst->data[0]);
    av_frame_free(&dst);
    av_frame_free(&src);
    sws_free_context(&scale);
#endif
    munmap(pixels, mapping);
    return status;
}
