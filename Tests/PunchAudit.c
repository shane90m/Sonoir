// Offline diagnostic. A periodic kick over a sustained bass note, never sent to hardware.
#define main existingTests
#include "RenderTests.c"
#undef main

enum { rate=48000, period=rate/2, block=240 };
static float input[period];
static void fixture(int kick, int phase) {
    double peak=0;
    for(int i=0;i<period;i++){
        double t=(double)i/rate;
        input[i]=.34*sin(2*M_PI*64*t+phase*M_PI/2)
            +sin(2*M_PI*kick*t)*exp(-t/.048)*(1-exp(-t/.001));
        peak=fmax(peak,fabs(input[i]));
    }
    for(int i=0;i<period;i++) input[i]*=.99/peak;
}

static SMStats lastStats;
static double measure(float depth,float body,float gain) {
    SMRender *s=SMCreate();
    assert(s);
    SMPrepare(s,NULL,rate);
    float bands[10]={0,depth,body};
    SMConfigure(s,bands,false,gain);
    double attack=0,bed=0,total=0;
    uint64_t hitStress=0,stress=0;
    // Two warm-up periods. Align output windows with the limiter's lookahead.
    const int delay=s->limiter.length-1;
    for(int k=0;k<=6*period/block;k++){
        for(int j=0;j<block;j++)
            s->capture[0][j]=s->capture[1][j]=input[(k*block+j)%period];
        store(s,block);
        if(!k)continue;
        uint64_t before=SMInspect(s).stressed;
        play(s,block);
        int pos=(k-1)*block;
        if(pos<2*period)continue;
        uint64_t heavy=SMInspect(s).stressed-before;
        stress+=heavy;
        if(pos%period<rate/20)hitStress+=heavy;
        for(int j=0;j<block;j++){
            int i=(pos+j-delay)%period;
            double power=left[j]*left[j];
            total+=power;
            if(i<rate/20)attack+=power;
            if(i>=rate/4 && i<rate*9/20)bed+=power;
        }
    }
    SMStats t=SMInspect(s);
    lastStats=t;
    assert(!t.errors && !t.underruns && !t.overruns && t.frames==6*period);
    assert(attack>0 && bed>0 && total>0);
    if(gain<.7)assert(!t.limited && !t.clamps);
    double contrast=10*log10(4*attack/bed);
#ifndef ANALYZER_FIXTURE
    printf(" 125=%.2f 64=%4.2f gain=%.3f RMS=%6.2f contrast=%5.2f maxGR=%.2f heavy=%.2f%% onsetHeavy=%.2f%% clamps=%llu\n",
        body,depth,gain,10*log10(total/(4*period)),contrast,-20*log10(t.minimumGain),
        100.*stress/(4*period),100.*hitStress/(4*rate/20),(unsigned long long)t.clamps);
#endif
    if(gain==1 && depth>3)assert(stress>0);
    SMFree(s);
    return contrast;
}
#ifdef ANALYZER_FIXTURE
void SMFeedKick(SMRender *s,int kick,int phase) {
    fixture(kick,phase);
    uint64_t m=s->analysisIn;
    assert(m-s->analysisOut+period<=ANALYSIS);
    for(int i=0;i<period;i++) {
        s->channels[0][(m+i)&(ANALYSIS-1)]=input[i];
        s->channels[1][(m+i)&(ANALYSIS-1)]=-input[i];
    }
    s->analysisIn=m+period;
}
double SMContrast(float depth,float gain) {return measure(depth,1.02,gain);}
void SMCheckStress(float old,float updated) {
    SMContrast(old,1);
    SMStats baseline=lastStats;
    SMContrast(updated,1);
    assert(lastStats.minimumGain>=baseline.minimumGain && lastStats.stressed<=baseline.stressed);
}
#else
int main(void){
    for(int kick=64;kick<=112;kick+=48){
        double delta=0;
        for(int phase=0;phase<4;phase++){
            fixture(kick,phase);
            printf("kick=%d Hz phase=%d degrees\n",kick,90*phase);
            measure(0,0,.631);
            double neutral=measure(0,1.02,.631);
            measure(1.865,1.02,.631);
            double current=measure(3.73,1.02,.631);
            delta+=current-neutral;
            double stressed=measure(3.73,1.02,1);
            assert(stressed<current);
        }
        assert(delta<0);
        printf("kick=%d mean contrast delta (+3.73 vs 0 at 64 Hz) %+.2f dB\n",kick,delta/4);
    }
}
#endif
