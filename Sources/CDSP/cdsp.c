#include "cdsp.h"

#include <math.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

// MARK: - Block FIFO

struct ss_block_fifo {
    int32_t channels, max_frames, count;
    int64_t *host_ns;
    int32_t *frames;
    float *data;
    _Atomic(int32_t) head; // producer writes here
    _Atomic(int32_t) tail; // consumer reads here
    _Atomic(int64_t) dropped;
};

ss_block_fifo *ss_block_fifo_create(int32_t channels, int32_t max_frames_per_block, int32_t block_count) {
    ss_block_fifo *f = calloc(1, sizeof *f);
    f->channels = channels;
    f->max_frames = max_frames_per_block;
    f->count = block_count + 1; // one slot stays empty to distinguish full from empty
    f->host_ns = calloc((size_t)f->count, sizeof *f->host_ns);
    f->frames = calloc((size_t)f->count, sizeof *f->frames);
    f->data = calloc((size_t)f->count * (size_t)max_frames_per_block, (size_t)channels * sizeof(float));
    return f;
}

void ss_block_fifo_destroy(ss_block_fifo *f) {
    free(f->host_ns);
    free(f->frames);
    free(f->data);
    free(f);
}

static float *fifo_block(const ss_block_fifo *f, int32_t slot) {
    return f->data + (int64_t)slot * f->max_frames * f->channels;
}
static size_t fifo_bytes(const ss_block_fifo *f, int32_t frames) {
    return (size_t)frames * (size_t)f->channels * sizeof(float);
}

int32_t ss_block_fifo_push(ss_block_fifo *f, int64_t host_ns, const float *samples, int32_t frames) {
    const int32_t head = f->head, next = (head + 1) % f->count;
    if (next == f->tail || frames > f->max_frames || frames <= 0) {
        f->dropped++;
        return 0;
    }
    f->host_ns[head] = host_ns;
    f->frames[head] = frames;
    memcpy(fifo_block(f, head), samples, fifo_bytes(f, frames));
    f->head = next;
    return 1;
}

int32_t ss_block_fifo_pop(ss_block_fifo *f, int64_t *host_ns, float *out, int32_t max_frames) {
    const int32_t tail = f->tail;
    if (tail == f->head) return -1;
    const int32_t n = f->frames[tail] < max_frames ? f->frames[tail] : max_frames;
    *host_ns = f->host_ns[tail];
    memcpy(out, fifo_block(f, tail), fifo_bytes(f, n));
    f->tail = (tail + 1) % f->count;
    return n;
}

int64_t ss_block_fifo_dropped(const ss_block_fifo *f) { return f->dropped; }

// MARK: - Seqlock

/// Hands a small struct from one writer to other threads without locks. `seq` is odd while a write is under way.
enum { SEQ_WORDS = 12 };
typedef struct {
    _Atomic(uint64_t) seq;
    _Atomic(uint64_t) words[SEQ_WORDS];
} seqlock;

static void seq_write(seqlock *s, const void *value, size_t size) {
    uint64_t words[SEQ_WORDS] = {0};
    memcpy(words, value, size);
    s->seq++;
    for (size_t i = 0; i * 8 < size; i++) s->words[i] = words[i];
    s->seq++;
}

/// Leaves `value` alone and returns false if writes keep getting in the way.
static bool seq_read(const seqlock *s, void *value, size_t size) {
    for (int tries = 0; tries < 16; tries++) {
        uint64_t words[SEQ_WORDS];
        const uint64_t before = s->seq;
        if (before & 1) continue;
        for (size_t i = 0; i * 8 < size; i++) words[i] = s->words[i];
        if (before == s->seq) {
            memcpy(value, words, size);
            return true;
        }
    }
    return false;
}

// MARK: - Playout

// Drift controller: error time constant ~1/KP seconds, critically damped integral.
static const double KP = 0.1;
static const double KI = KP * KP / 4.0;
static const double MAX_CORRECTION = 200e-6;
// Network jitter never reaches the controller (the buffer absorbs it), so errors this large come from real
// timing steps (latency change, clock-map jump) and are fixed by jumping with a short fade instead of slewing.
static const double RESYNC_SECONDS = 0.005;
static const double DELAY_SLEW = 0.001; // seconds of delay change per second (<2 cents pitch)
static const double GAIN_TAU = 0.03;
static const double MIX_TAU = 0.15;
// Fourth-order Butterworth, as two biquads per band edge.
static const double BUTTERWORTH_Q[2] = {0.54119610, 1.30656296};

typedef struct {
    int64_t index, pts, write_end;
    double npf; // cluster ns per frame
    uint32_t generation; // bumped by each reset
    int32_t channels;
    int32_t valid;
} anchor;

typedef struct {
    int64_t local, cluster;
    double rate;
    int32_t valid;
} clock_map;

typedef struct {
    double b0, b1, b2, a1, a2;
    double z1[2], z2[2]; // per output channel
} biquad;

_Static_assert(sizeof(ss_playout_stats) <= SEQ_WORDS * 8 && sizeof(anchor) <= SEQ_WORDS * 8 &&
                   sizeof(ss_render) <= SEQ_WORDS * 8, "raise SEQ_WORDS");

struct ss_playout {
    int64_t capacity, mask;
    float *data;
    anchor written; // writer thread only
    seqlock anchor_lock, clock_lock, target_lock, stats_lock;

    float *overlay;
    int32_t overlay_capacity;
    _Atomic(int32_t) overlay_armed, overlay_len;
    _Atomic(int64_t) overlay_start;
    _Atomic(double) overlay_npf;

    _Atomic(int64_t) out_latency_ns, trim_ns;
    _Atomic(float) master_target, peak;

    // Render thread only.
    clock_map clock;
    ss_render target;
    ss_playout_stats stats;
    uint32_t generation;
    double pos, integral, delay_s;
    float gain, mix[2][SS_MAX_CHANNELS], master;
    biquad filters[4]; // two for the low edge, two for the high edge
    float filter_low, filter_high;
    double filter_rate;
    float env_fast, env_slow, gate;
};

ss_playout *ss_playout_create(int64_t capacity_frames, int32_t overlay_capacity) {
    ss_playout *p = calloc(1, sizeof *p);
    for (p->capacity = 1; p->capacity < capacity_frames;) p->capacity <<= 1;
    p->mask = p->capacity - 1;
    p->data = calloc((size_t)p->capacity, SS_MAX_CHANNELS * sizeof(float));
    p->overlay_capacity = overlay_capacity;
    p->overlay = calloc((size_t)overlay_capacity, sizeof(float));
    ss_playout_set_render(p, &(ss_render){.gain = 1.0f, .mix = {{0.5f, 0.5f}, {0.5f, 0.5f}}});
    seq_read(&p->target_lock, &p->target, sizeof p->target);
    memcpy(p->mix, p->target.mix, sizeof p->mix);
    p->master = p->master_target = 1.0f;
    p->generation = UINT32_MAX;
    p->written.channels = 2;
    return p;
}

void ss_playout_destroy(ss_playout *p) {
    free(p->data);
    free(p->overlay);
    free(p);
}

static inline float *frame_at(const ss_playout *p, int32_t channels, int64_t index) {
    return p->data + (index & p->mask) * channels;
}

void ss_playout_reset(ss_playout *p, int32_t channels) {
    channels = channels < 1 ? 1 : channels > SS_MAX_CHANNELS ? SS_MAX_CHANNELS : channels;
    p->written = (anchor){.generation = p->written.generation + 1, .channels = channels};
    seq_write(&p->anchor_lock, &p->written, sizeof p->written);
    memset(p->data, 0, (size_t)p->capacity * (size_t)channels * sizeof(float));
}

void ss_playout_write(ss_playout *p, int64_t index, const float *src, int32_t frames, int64_t pts_ns,
                      double ns_per_frame) {
    anchor *w = &p->written;
    const int32_t ch = w->channels;
    const size_t frame_bytes = (size_t)ch * sizeof(float);
    if (w->valid && index > w->write_end) {
        // Silence the gap so stale audio from a previous lap is never played.
        int64_t gap = index - w->write_end;
        if (gap > p->capacity) gap = p->capacity;
        for (int64_t i = index - gap; i < index; i++) memset(frame_at(p, ch, i), 0, frame_bytes);
    }
    for (int32_t k = 0; k < frames; k++) memcpy(frame_at(p, ch, index + k), src + (int64_t)k * ch, frame_bytes);

    if (!w->valid || index + frames > w->write_end) w->write_end = index + frames;
    w->index = index;
    w->pts = pts_ns;
    w->npf = ns_per_frame;
    w->valid = 1;
    seq_write(&p->anchor_lock, w, sizeof *w);
}

void ss_playout_set_clock_map(ss_playout *p, int64_t local_ref_ns, int64_t cluster_ref_ns, double rate) {
    seq_write(&p->clock_lock, &(clock_map){local_ref_ns, cluster_ref_ns, rate, 1}, sizeof(clock_map));
}

void ss_playout_clear_clock_map(ss_playout *p) { seq_write(&p->clock_lock, &(clock_map){0}, sizeof(clock_map)); }

void ss_playout_set_render(ss_playout *p, const ss_render *render) {
    seq_write(&p->target_lock, render, sizeof *render);
}

void ss_playout_set_output_latency_ns(ss_playout *p, int64_t ns) { p->out_latency_ns = ns; }
void ss_playout_set_trim_ns(ss_playout *p, int64_t ns) { p->trim_ns = ns; }
void ss_playout_set_master(ss_playout *p, float master) { p->master_target = master; }

int32_t ss_playout_schedule_overlay(ss_playout *p, const float *mono, int32_t frames, double sample_rate,
                                    int64_t start_cluster_ns) {
    if (frames > p->overlay_capacity || frames <= 0 || sample_rate <= 0) return 0;
    p->overlay_armed = 0;
    memcpy(p->overlay, mono, (size_t)frames * sizeof(float));
    p->overlay_len = frames;
    p->overlay_start = start_cluster_ns;
    p->overlay_npf = 1e9 / sample_rate;
    p->overlay_armed = 1;
    return 1;
}

void ss_playout_get_stats(ss_playout *p, ss_playout_stats *out) {
    // The render thread publishes in well under a microsecond, so this never waits long.
    while (!seq_read(&p->stats_lock, out, sizeof *out)) {}
    out->peak = atomic_exchange(&p->peak, 0.0f);
}

static inline double clamp(double v, double limit) { return v > limit ? limit : v < -limit ? -limit : v; }

/// One-pole smoothing that lands exactly on the target (avoids denormals when fading to zero).
static inline float smooth(float current, float target, float coeff) {
    float next = current + (target - current) * coeff;
    return fabsf(target - next) < 1e-6f ? target : next;
}

/// Cubic interpolation between x0 and x1.
static inline float cubic(float xm1, float x0, float x1, float x2, float t) {
    float c1 = 0.5f * (x1 - xm1);
    float c2 = xm1 - 2.5f * x0 + 2.0f * x1 - 0.5f * x2;
    float c3 = 0.5f * (x2 - xm1) + 1.5f * (x0 - x1);
    return ((c3 * t + c2) * t + c1) * t + x0;
}

/// Second-order low- or high-pass (RBJ cookbook). Keeps the running state so moving an edge doesn't click.
static void set_edge(biquad *f, bool high_pass, double hz, double q, double rate) {
    const double w = 2.0 * M_PI * fmin(hz, 0.45 * rate) / rate, c = cos(w), alpha = sin(w) / (2.0 * q);
    const double a0 = 1.0 + alpha, b = high_pass ? 1.0 + c : 1.0 - c;
    f->b0 = f->b2 = b / 2.0 / a0;
    f->b1 = (high_pass ? -b : b) / a0;
    f->a1 = -2.0 * c / a0;
    f->a2 = (1.0 - alpha) / a0;
}

static inline double run_biquad(biquad *f, int side, double x) {
    const double y = f->b0 * x + f->z1[side];
    f->z1[side] = f->b1 * x - f->a1 * y + f->z2[side];
    f->z2[side] = f->b2 * x - f->a2 * y;
    return y;
}

/// Limits stereo `out` to the target's frequency range.
static void apply_band(ss_playout *p, float *out, int32_t frames, double rate) {
    const float edges[2] = {p->target.low_hz, p->target.high_hz};
    if (edges[0] != p->filter_low || edges[1] != p->filter_high || rate != p->filter_rate) {
        for (int k = 0; k < 4; k++) {
            const float hz = edges[k / 2];
            if (hz > 0.0f) set_edge(&p->filters[k], k < 2, hz, BUTTERWORTH_Q[k % 2], rate);
            else p->filters[k] = (biquad){0};
        }
        p->filter_low = edges[0];
        p->filter_high = edges[1];
        p->filter_rate = rate;
    }
    for (int k = 0; k < 4; k++) {
        if (edges[k / 2] <= 0.0f) continue;
        for (int32_t i = 0; i < frames * 2; i++) out[i] = (float)run_biquad(&p->filters[k], i & 1, out[i]);
    }
}

/// Lets sudden sounds through and holds back steady ones: opens while the level is well above its recent average.
static void apply_punch(ss_playout *p, float *out, int32_t frames, double rate) {
    const float punch = p->target.punch;
    if (punch <= 0.0f) return;
    const float attack = (float)(1.0 - exp(-1.0 / (0.001 * rate))), release = (float)(1.0 - exp(-1.0 / (0.08 * rate)));
    const float average = (float)(1.0 - exp(-1.0 / (0.25 * rate)));
    for (int32_t k = 0; k < frames; k++) {
        float *s = out + (int64_t)k * 2;
        const float level = fmaxf(fabsf(s[0]), fabsf(s[1]));
        p->env_fast = smooth(p->env_fast, level, level > p->env_fast ? attack : release);
        p->env_slow = smooth(p->env_slow, p->env_fast, average);
        const float open = fminf(1.0f, fmaxf(0.0f, p->env_fast / (p->env_slow + 1e-4f) - 1.4f));
        p->gate = smooth(p->gate, open, open > p->gate ? attack : release);
        const float g = 1.0f - punch * (1.0f - p->gate);
        s[0] *= g;
        s[1] *= g;
    }
}

void ss_playout_render(ss_playout *p, int64_t host_ns, float *out, int32_t frames, double out_rate) {
    // These keep their last good values if a writer is mid-update.
    seq_read(&p->clock_lock, &p->clock, sizeof p->clock);
    seq_read(&p->target_lock, &p->target, sizeof p->target);
    const float master_target = p->master_target;
    const double rate = p->clock.rate;
    // Local ns from the clock reference to when the first sample leaves the speaker.
    const int64_t d_local = host_ns + p->out_latency_ns + p->trim_ns - p->clock.local;
    const double out_ns = 1e9 / out_rate * rate; // cluster ns per output frame

    // Without a clock map there is no telling when any sample is due.
    anchor a;
    if (!p->clock.valid || !seq_read(&p->anchor_lock, &a, sizeof a) || !a.valid || a.npf <= 0.0) {
        p->stats.locked = 0;
        memset(out, 0, (size_t)frames * 2 * sizeof(float));
    } else {
        if (a.generation != p->generation) {
            p->stats.locked = 0;
            p->generation = a.generation;
        }
        const double src_rate = 1e9 / a.npf;
        const double since_anchor = (double)(p->clock.cluster - a.pts) + (double)d_local * rate;
        const double target = (double)a.index + since_anchor / a.npf;
        double err = target - p->pos;

        if (!p->stats.locked || fabs(err) > RESYNC_SECONDS * src_rate) {
            if (p->stats.locked) p->stats.resyncs++;
            p->pos = target;
            p->integral = 0.0;
            p->gain = 0.0f; // fade in after a jump
            p->delay_s = p->target.delay_s;
            p->stats.locked = 1;
            err = 0.0;
        }

        const double err_s = err / src_rate;
        p->integral += KI * err_s * ((double)frames / out_rate);
        p->integral = clamp(p->integral, MAX_CORRECTION);
        const double correction = clamp(KP * err_s + p->integral, MAX_CORRECTION);
        const double step = out_ns / a.npf * (1.0 + correction);

        const float a_gain = (float)(1.0 - exp(-1.0 / (GAIN_TAU * out_rate)));
        const float a_mix = (float)(1.0 - exp(-1.0 / (MIX_TAU * out_rate)));
        const double max_slew = DELAY_SLEW / out_rate;
        const int64_t lo = a.write_end - p->capacity + 1;
        const int64_t hi = a.write_end - 3;
        const int32_t ch = a.channels;
        bool underrun = false;
        // Only the channels this speaker plays, or is fading out, need reading.
        int32_t used[SS_MAX_CHANNELS], used_count = 0;
        for (int32_t c = 0; c < ch; c++) {
            if (p->mix[0][c] != 0.0f || p->mix[1][c] != 0.0f || p->target.mix[0][c] != 0.0f || p->target.mix[1][c] != 0.0f)
                used[used_count++] = c;
        }

        for (int32_t k = 0; k < frames; k++) {
            p->delay_s += clamp(p->target.delay_s - p->delay_s, max_slew);
            p->gain = smooth(p->gain, p->target.gain, a_gain);
            p->master = smooth(p->master, master_target, a_gain);

            const double rp = p->pos - p->delay_s * src_rate;
            const double fl = floor(rp);
            const int64_t i = (int64_t)fl;
            const float t = (float)(rp - fl);
            const bool ready = i >= lo && i <= hi;
            float left = 0.0f, right = 0.0f;
            for (int32_t u = 0; u < used_count; u++) {
                const int32_t c = used[u];
                p->mix[0][c] = smooth(p->mix[0][c], p->target.mix[0][c], a_mix);
                p->mix[1][c] = smooth(p->mix[1][c], p->target.mix[1][c], a_mix);
                if (!ready) continue;
                const float x = cubic(frame_at(p, ch, i - 1)[c], frame_at(p, ch, i)[c], frame_at(p, ch, i + 1)[c],
                                      frame_at(p, ch, i + 2)[c], t);
                left += p->mix[0][c] * x;
                right += p->mix[1][c] * x;
            }
            underrun |= !ready;
            const float level = p->gain * p->master;
            out[k * 2] = left * level;
            out[k * 2 + 1] = right * level;
            p->pos += step;
        }
        apply_band(p, out, frames, out_rate);
        apply_punch(p, out, frames, out_rate);
        p->stats.underruns += underrun;
        p->stats.error_ms = err_s * 1000.0;
        p->stats.ratio_ppm = correction * 1e6;
        p->stats.buffer_ms = ((double)a.write_end - p->pos) / src_rate * 1000.0;
    }
    p->stats.delay_ms = p->delay_s * 1000.0;
    p->stats.gain = p->gain;
    seq_write(&p->stats_lock, &p->stats, sizeof p->stats);

    // One-shot overlay, positioned in cluster time independently of the music stream.
    if (p->clock.valid && p->overlay_armed) {
        const int32_t len = p->overlay_len;
        const double onpf = p->overlay_npf;
        const double t0 = (double)(p->clock.cluster - p->overlay_start) + (double)d_local * rate;
        for (int32_t k = 0; k < frames; k++) {
            double x = (t0 + (double)k * out_ns) / onpf;
            if (x > -1e-6 && x < 0.0) x = 0.0; // absorb rounding at the exact start frame
            if (x >= 0.0 && x < (double)(len - 1)) {
                const int32_t i = (int32_t)x;
                const float t = (float)(x - (double)i);
                const float s = p->overlay[i] + (p->overlay[i + 1] - p->overlay[i]) * t;
                out[k * 2] += s;
                out[k * 2 + 1] += s;
            }
        }
        if ((t0 + (double)frames * out_ns) / onpf >= (double)len) p->overlay_armed = 0;
    }

    float peak = 0.0f;
    for (int32_t k = 0; k < frames * 2; k++) peak = fmaxf(peak, fabsf(out[k]));
    if (peak > p->peak) p->peak = peak;
}
