// Renders scripted scenarios through cdsp.c and writes every output sample and stat to stdout.
#include "cdsp.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#ifdef NEW_API
static ss_playout *P;
#define CREATE() (P = ss_playout_create(1 << 18, 192000))
#define DESTROY() ss_playout_destroy(P)
#define WRITE ss_playout_write
#define RESET ss_playout_reset
#define TL P
#else
static ss_timeline *TL; static ss_playout *P;
#define CREATE() (TL = ss_timeline_create(2, 1 << 18), P = ss_playout_create(TL, 8192, 192000))
#define DESTROY() (ss_playout_destroy(P), ss_timeline_destroy(TL))
#define WRITE ss_timeline_write
#define RESET ss_timeline_reset
#endif
static uint32_t rng = 1;
static float noise(void) { rng = rng * 1664525u + 1013904223u; return ((float)(rng >> 8) / 8388608.0f - 1.0f) * 0.7f; }
static void stats(void) {
    ss_playout_stats s = {0}; ss_playout_get_stats(P, &s);
    double d[] = {s.error_ms, s.ratio_ppm, s.buffer_ms, s.delay_ms, s.gain, s.mix_l, s.mix_r, s.peak, (double)s.underruns, (double)s.resyncs, s.locked};
    fwrite(d, sizeof(double), 11, stdout);
}
int main(void) {
    static float in[960], out[2048], chirp[2400];
    for (int i = 0; i < 2400; i++) chirp[i] = sinf(i * 0.3f) * 0.35f;
    for (int sc = 0; sc < 10; sc++) {
        rng = 77 + sc; CREATE();
        const double rate = sc == 1 ? 44100 : sc == 2 ? 96000 : 48000, drift = sc == 3 ? 80e-6 : sc == 4 ? -400e-6 : 0;
        const int block = sc == 1 ? 441 : sc == 5 ? 2048 : 512;
        const double npf = 1e9 / 48000 * (sc == 6 ? 1.00004 : 1);
        int64_t lat = 300000000, start = 1000000000000LL, frame = 0, rendered = 0;
        double cr = sc == 7 ? 1.00003 : 1; ss_playout_set_clock_map(P, start, start + (sc == 7 ? 123456789 : 0), cr);
        int64_t cstart = start + (sc == 7 ? 123456789 : 0);
        if (sc != 8) ss_playout_set_render(P, 0, 1, 1, 0);
        ss_playout_set_output_latency_ns(P, sc * 1000000);
        int blocks = (int)(12 * rate / block);
        for (int b = 0; b < blocks; b++) {
            int64_t host = start + (int64_t)(rendered * 1e9 / (rate * (1 + drift)));
            while (frame * npf + cstart < (host - start) * cr + cstart + 200000000.0) {
                if (sc == 9 && frame == 480 * 300) frame += 48000;          // capture gap
                if (sc == 9 && frame == 480 * 700) { frame += 480; }         // lost chunk
                for (int i = 0; i < 960; i++) in[i] = noise();
                WRITE(TL, frame, in, 480, cstart + (int64_t)(frame * npf) + lat, npf); frame += 480;
            }
            if (b == blocks / 6) ss_playout_set_render(P, 0.0031, 0.62f, 0, 1);
            if (b == blocks / 5) ss_playout_set_trim_ns(P, 1500000);
            if (b == blocks / 4) ss_playout_set_master(P, 0.4f);
            if (b == blocks / 3) { lat -= 10000000; }
            if (b == blocks / 2) ss_playout_set_render(P, 0, 1, 0.5f, 0.5f);
            if (b == blocks * 2 / 3) printf("%d", ss_playout_schedule_overlay(P, chirp, 2400, 44100, (int64_t)((host - start) * cr) + cstart + 30000000));
            if (b == blocks * 3 / 4 && sc == 5) { RESET(TL); frame = 0; }
            ss_playout_render(P, host, out, block, rate); rendered += block;
            fwrite(out, sizeof(float), block, stdout);
            if (b % 7 == 0) stats();
        }
        printf("%d%d", ss_playout_schedule_overlay(P, chirp, 0, 44100, 0), ss_playout_schedule_overlay(P, chirp, 192001, 44100, 0));
        DESTROY();
    }
    ss_block_fifo *f = 
#ifdef NEW_API
        ss_block_fifo_create(512, 4)
#else
        ss_block_fifo_create(2, 512, 4)
#endif
        ; int64_t h; 
    for (int i = 0; i < 9; i++) { for (int k = 0; k < 960; k++) in[k] = noise(); printf("%d", ss_block_fifo_push(f, i * 100, in, i == 2 ? 600 : 100 + i)); if (i % 3 == 0) { int n = ss_block_fifo_pop(f, &h, out, 512); printf("%d,%lld", n, h); fwrite(out, 4, n * 2, stdout); } }
    while (ss_block_fifo_pop(f, &h, out, 50) >= 0) { printf("%lld", h); fwrite(out, 4, 100, stdout); }
    printf("%lld", ss_block_fifo_dropped(f)); ss_block_fifo_destroy(f); return 0;
}
