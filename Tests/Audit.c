#include <time.h>
#define main existingTests
#include "RenderTests.c"
#undef main
// Deterministic numerical stress fixture, never sent to an audio device.
void audit(const char *name,float *bands,float gain){
 SMRender *s=SMCreate(); SMPrepare(s,NULL,48000); SMConfigure(s,bands,false,gain);
 unsigned seed=1; double low=0,energy=0;
 for(int k=0;k<=600;k++){
  for(int i=0;i<512;i++){
   seed=1664525*seed+1013904223;
   double x=seed/2147483648.-1;
   low=.99*low+.01*x;
   float a=tanh(6*low+.25*x);
   s->capture[0][i]=a;s->capture[1][i]=a*.85;
  }
  store(s,512);
  if(k){play(s,512);for(int i=0;i<512;i++)energy+=left[i]*left[i];}
 }
 SMStats t=SMInspect(s);
 printf("%s: active %.2f%% >1dB %.2f%% max %.2fdB clamps %llu left RMS %.2fdBFS\n",name,100.*t.limited/t.frames,100.*t.stressed/t.frames,-20*log10(t.minimumGain),(unsigned long long)t.clamps,10*log10(energy/t.frames));
 if(getenv("SM_BENCH")){
   double total=0, worst=0;
   for(int k=0;k<2000;k++){
     store(s,512);
     if(k%4==0)SMConfigure(s,bands,k%8==0,gain);
     uint64_t start=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
     play(s,512);
     double elapsed=(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)-start)/1000.;
     total+=elapsed; worst=fmax(worst,elapsed);
   }
   printf("512 frames, 48kHz: mean %.1fus worst %.1fus budget 10667us (includes assertions)\n",total/2000,worst);
 }
 SMFree(s);
}
int main(int argc,char **argv){
 float flat[10]={0},base[10]={1,4.5,4,1,0,0,0,0,1,.5};
 if(argc==13){for(int i=0;i<10;i++)base[i]=atof(argv[i+2]);audit(argv[1],base,atof(argv[12]));return 0;}
 audit("flat",flat,1);audit("screenshot",base,1);audit("half",base,.5);
 return 0;
}
