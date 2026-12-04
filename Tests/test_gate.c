#include "ApprovalGate.h"
#include <stdio.h>
#include <string.h>
#include <assert.h>
static unsigned checks;
#define CHECK(x) do { assert(x); checks++; } while (0)
int main(void) {
    uint8_t r[16]={1}, w[16]={2}, b[32]={3}, bad[32]={4};
    la_approval_gate g;
    for (int answer=-4; answer<=4; answer++) {
        la_gate_init(&g,r,w,b,9,500);
        CHECK(la_gate_consume(&g,r,w,b,9,100)==LA_BAD_STATE);
        CHECK(la_gate_decide(&g,answer,100)==LA_OK);
        CHECK(la_gate_consume(&g,r,w,b,9,100)==(answer==1?LA_OK:LA_BAD_STATE));
        CHECK(la_gate_consume(&g,r,w,b,9,100)==LA_BAD_STATE);
    }
    la_gate_init(&g,r,w,b,9,500);
    CHECK(la_gate_decide(&g,1,500)==LA_EXPIRED);
    CHECK(la_gate_consume(&g,r,w,b,9,400)==LA_BAD_STATE);
    for (unsigned mode=0;mode<5;mode++) {
        la_gate_init(&g,r,w,b,9,500); CHECK(la_gate_decide(&g,1,100)==LA_OK);
        int result=la_gate_consume(&g,mode==0?w:r,mode==1?r:w,mode==2?bad:b,mode==3?8:9,mode==4?500:100);
        CHECK(result==(mode==4?LA_EXPIRED:LA_MISMATCH));
        CHECK(la_gate_consume(&g,r,w,b,9,100)==LA_BAD_STATE);
    }
    la_gate_init(&g,r,w,b,9,500);la_gate_invalidate(&g);
    CHECK(la_gate_decide(&g,1,100)==LA_BAD_STATE);
    CHECK(la_gate_consume(&g,r,w,b,9,100)==LA_BAD_STATE);
    const char *valid[]={"a.txt","src/main.py","space file.txt","中文/项目.md","emoji/😀.txt"};
    for(size_t i=0;i<sizeof(valid)/sizeof(valid[0]);i++) CHECK(la_path_valid((const uint8_t*)valid[i],strlen(valid[i]))==1);
    const char *invalid[]={"","/a","a/","a//b",".","..","a/../b","a/./b","x\\y","line\nname",".la-transaction-test","a/\xE2\x80\xAE"};
    for(size_t i=0;i<sizeof(invalid)/sizeof(invalid[0]);i++) CHECK(la_path_valid((const uint8_t*)invalid[i],strlen(invalid[i]))==0);
    uint8_t overlong[]={0xc0,0xaf};CHECK(!la_path_valid(overlong,sizeof(overlong)));
    uint8_t surrogate[]={0xed,0xa0,0x80};CHECK(!la_path_valid(surrogate,sizeof(surrogate)));
    uint8_t truncated[]={0xf0,0x9f};CHECK(!la_path_valid(truncated,sizeof(truncated)));
    uint8_t nul[]={'a',0,'b'};CHECK(!la_path_valid(nul,sizeof(nul)));
    printf("approval_gate: %u assertions PASS\n",checks);
    return 0;
}
