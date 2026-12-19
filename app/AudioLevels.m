// The audio callback reduces each stereo block to two K-weighted levels.
// Only the IO thread mutates the filters. Start/stop reset them outside IO.
#import "AudioLevels.h"
#include <math.h>
#include <stdatomic.h>
#include <stddef.h>

typedef struct kbvu_capture kbvu_capture;
extern int kbvu_capture_start(uint32_t, void *, kbvu_capture **, char *, size_t);
extern void kbvu_capture_stop(kbvu_capture *);
static kbvu_capture *tap;
_Static_assert(__atomic_always_lock_free(sizeof(uint64_t), 0), "Expected lock-free level transfer");
static _Atomic uint64_t levels, ticks;

typedef struct { double b0, b1, b2, a1, a2; } Filter;
typedef struct { double z1, z2; } Delay;
typedef struct { Delay shelf, highpass; double power; } Channel;

static Filter shelf, highpass;
static Channel left, right;
static double smoothing;

// ITU-R BS.1770 K weighting. The two biquads use the 48 kHz reference
// response, prewarped per stage for the actual rate. Parameter reference:
// https://github.com/jiixyj/libebur128/blob/master/ebur128/ebur128.c
static Filter design(double rate, double cutoff, double inverseQ, int isShelf) {
    const double w = tan(M_PI * cutoff / rate);
    const double square = w * w, linear = w * inverseQ;
    const double scale = 1 / (1 + linear + square);
    Filter f = {1, -2, 1, 2 * (square - 1) * scale, (1 - linear + square) * scale};
    if (isShelf) {
        const double high = 1.5848647011308556;
        const double mid = 1.2587209302325617 * linear;
        f.b0 = (square + high + mid) * scale;
        f.b1 = 2 * (square - high) * scale;
        f.b2 = (square + high - mid) * scale;
    }
    // The RLB high-pass numerator is exactly [1, -2, 1].
    return f;
}

static void reset(void) {
    left = right = (Channel){0};
    atomic_store_explicit(&levels, 0, memory_order_relaxed);
    atomic_store_explicit(&ticks, 0, memory_order_relaxed);
}

void kbvu_audio_configure(void *ctx, double rate) {
    (void)ctx;
    if (!isfinite(rate) || rate < 4000 || rate > 1536000) rate = 48000;
    shelf = design(rate, 1681.974450955533, 1.414076664088621, 1);
    highpass = design(rate, 38.13547087602444, 1.9986927057725021, 0);
    smoothing = -expm1(-1 / (0.025 * rate));
    reset();
}

static inline double filter(const Filter *f, Delay *d, double x) {
    const double y = f->b0 * x + d->z1;
    d->z1 = f->b1 * x - f->a1 * y + d->z2;
    d->z2 = f->b2 * x - f->a2 * y;
    return y;
}

static inline double advance(Channel *ch, float sample) {
    double x = isfinite(sample) ? sample : 0;
    x = filter(&shelf, &ch->shelf, x);
    x = filter(&highpass, &ch->highpass, x);
    ch->power += smoothing * (x*x - ch->power);
    // Retire tiny tails well below the meter's resolution.
    if (ch->power < 1e-36 && sample == 0) *ch = (Channel){0};
    return ch->power;
}

static inline uint32_t quantize(double power) {
    if (!(power > 0)) return 0;
    double amplitude = sqrt(power) * 1000000.0;
    return amplitude >= UINT32_MAX ? UINT32_MAX : (uint32_t)(amplitude + 0.5);
}

void kbvu_audio_samples(void *ctx, const float *l, const float *r,
                        uint32_t frames, uint32_t stride) {
    (void)ctx;
    if (!frames || !stride || !l || !r) return;
    double a = 0, b = 0;
    for (size_t i = 0; i < frames; ++i) {
        const double p = advance(&left, l[i*stride]);
        const double q = advance(&right, r[i*stride]);
        if (p > a) a = p;
        if (q > b) b = q;
    }
    const uint32_t lo = quantize(a), hi = quantize(b);
    uint64_t old = atomic_load_explicit(&levels, memory_order_relaxed), value;
    do {
        uint32_t x = (uint32_t)old, y = (uint32_t)(old >> 32);
        value = ((uint64_t)(hi > y ? hi : y) << 32) | (lo > x ? lo : x);
    } while (!atomic_compare_exchange_weak_explicit(&levels, &old, value,
                                                     memory_order_release, memory_order_relaxed));
    atomic_fetch_add_explicit(&ticks, 1, memory_order_relaxed);
}

uint64_t meter_ticks(void) { return atomic_load_explicit(&ticks, memory_order_relaxed); }
uint64_t meter_take(void) { return atomic_exchange_explicit(&levels, 0, memory_order_acquire); }

void meter_end(void) {
    if (tap) { kbvu_capture_stop(tap); tap = NULL; }
    reset();
}

int meter_begin(uint32_t device, char *err, int size) {
    if (tap) return 0;
    reset();
    return kbvu_capture_start(device, NULL, &tap, err, (size_t)size);
}

// Offline self-test only. Feed a 100 ms, right-only 1 kHz tone.
void meter_simulate(void) {
    if (tap) return;
    kbvu_audio_configure(NULL, 48000);
    float l[48] = {0}, r[48];
    for (int i = 0; i < 48; ++i) r[i] = (float)sin(2*M_PI*i/48);
    for (int i = 0; i < 100; ++i) kbvu_audio_samples(NULL, l, r, 48, 1);
}
