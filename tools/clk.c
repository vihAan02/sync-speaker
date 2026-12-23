#include <stdio.h>
#include <time.h>
int main(void){ long long best=1LL<<62, off=0; for(int i=0;i<100;i++){ unsigned long long a=clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW), u=clock_gettime_nsec_np(CLOCK_UPTIME_RAW), z=clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW); if((long long)(z-a)<best){best=z-a; off=(long long)u-(long long)((a+z)/2);} } printf("%.6f\n", off/1e6); }
