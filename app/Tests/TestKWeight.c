// No devices. Run with clang -O2 TestKWeight.c -lm -o /tmp/testk && /tmp/testk
#include <assert.h>
#include <stdio.h>
#include "../Sources/AudioLevels.m"
int kbvu_capture_start(uint32_t id, void *ctx, kbvu_capture **capture, char *err, size_t len) {
    assert(id == 42);
    return -42;
}
void kbvu_capture_stop(kbvu_capture *unused) { assert(0); }
static double response(int sr, double freq) {
    kbvu_audio_configure(NULL, sr);
    float lr[512];
    for (int offset=0; offset < sr; offset+=256) {
        for (int i=0; i<256; ++i) {
            lr[2*i] = (float)(0.4*sin(2*M_PI*freq*(offset+i)/sr));
            lr[2*i+1] = lr[2*i]*0.5f;
        }
        kbvu_audio_samples(NULL, lr, lr+1, 256, 2);
        if(offset<=sr/2) meter_take();
    }
    uint64_t result=meter_take();
    double a=(uint32_t)result, b=result>>32;
    assert(fabs(a - 2*b) <= 1);
    assert(meter_take()==0);
    return a/400000;
}
int main(void) {
    assert(meter_begin(42, NULL, 0)==-42);
    kbvu_audio_configure(NULL,48000);
    assert(fabs(shelf.b0-1.53512485958697)<1e-12);
    assert(fabs(shelf.b1+2.69169618940638)<1e-12);
    assert(fabs(shelf.b2-1.19839281085285)<1e-12);
    assert(fabs(shelf.a1+1.69065929318241)<1e-12);
    assert(fabs(shelf.a2-0.73248077421585)<1e-12);
    assert(fabs(highpass.a1+1.99004745483398)<1e-12);
    assert(fabs(highpass.a2-0.99007225036621)<1e-12);
    assert(fabs(pow(1-smoothing,1200)-exp(-1))<1e-10);
    int rates[]={8000,16000,32000,44100,48000,88200,96000,192000};
    for (size_t i=0;i<sizeof(rates)/sizeof(*rates);++i) {
        int sr = rates[i];
        double low=response(sr,20), mid=response(sr,1000), upper=response(sr,fmin(6000, sr*0.38));
        printf("%d Hz. 20 Hz %.4f, 1 kHz %.4f, treble %.4f\n",sr,low,mid,upper);
        assert(low<0.19 && mid>0.70 && mid<0.8 && upper>1.0 && upper<1.18);
        assert(meter_ticks()>0);
        meter_end();
        assert(meter_take()==0 && meter_ticks()==0);
    }
    meter_simulate();
    uint64_t simulated=meter_take();
    assert((uint32_t)simulated==0 && (simulated>>32)>710000);
    printf("Simulated 1 kHz right channel %llu, left %u\n",(unsigned long long)(simulated>>32),(uint32_t)simulated);
    float silent[512]={0};
    kbvu_audio_configure(NULL,44100);
    kbvu_audio_samples(NULL,silent,silent,512,1);
    assert(meter_take()==0);
    float impulse[512]={NAN,1,0,INFINITY};
    kbvu_audio_samples(NULL, impulse, silent,512,1);
    uint64_t l = meter_take();
    assert(l>0 && (l>>32)==0);
    kbvu_audio_samples(NULL, silent, impulse,512,1);
    kbvu_audio_samples(NULL, impulse, silent,512,1);
    uint64_t both=meter_take();
    assert((uint32_t)both>=l && (both>>32)==l);
    meter_end();
    puts("PASS coefficients, RMS time constant, stereo separation, channel maxima, reconfigure and stop");
}
