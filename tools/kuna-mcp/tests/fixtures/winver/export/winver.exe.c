#include "winver.exe.h"

// Function: sub_1400013c0 @ 0x1400013c0
void sub_1400013c0(void)
{
  sub_140001604();
  sub_140001140(); // tail-call
}

// Function: sub_140001010 @ 0x140001010
unsigned long long sub_140001010(void) // return-dupe
{
  int v1; // tmp
  long long v2; // rcx
  
  if ((dat_140000000 != 0x5a4d) || (v2 = (long long)dat_14000003c, *(int *)(v2 + 0x140000000) != 0x4550)) {
label_140001022:
    dat_1400040c0 = 0;
  }
  else {
    if (*(short *)(v2 + 0x140000018) != 0x10b) { // branch-flip
      if (*(short *)(v2 + 0x140000018) != 0x20b) goto label_140001022;
      dat_1400040c0 = 0;
      if (*(unsigned int *)(v2 + 0x140000084) <= 0xe) goto label_140001079;
      v1 = *(int *)(v2 + 0x1400000f8);
    }
    else {
      dat_1400040c0 = 0;
      if (*(unsigned int *)(v2 + 0x140000074) <= 0xe) goto label_140001079;
      v1 = *(int *)(v2 + 0x1400000e8);
    }
    dat_1400040c0 = (unsigned int)(v1 != 0);
  }
label_140001079:
  __set_app_type(sub_1400014b8(2));
  dat_140004650 = 0xffffffffffffffff;
  dat_140004658 = 0xffffffffffffffff;
  *dat_140003250 = dat_1400040d4;
  *dat_140003248 = dat_1400040c8;
  sub_140001510();
  if (dat_140004000)
    return 0;
  __setusermatherr(sub_140001510);
  return 0;
}

// Function: sub_1400010f0 @ 0x1400010f0
void sub_1400010f0(void)
{
  dat_1400040c4 = dat_1400040d0;
  dat_1400040ac = __wgetmainargs(0x1400040a8,0x1400040b0,0x1400040b8,dat_1400040cc,0x1400040c4);
}

// Function: sub_140001140 @ 0x140001140
unsigned long long sub_140001140(void) // early-return x2
{
  TEB *teb; // gs_offset
  long long v1; // rbx
  unsigned short v10; // ax | r9w | stack - 0x38
  bool v11; // zf
  unsigned int v12; // eax | edx | stack - 0x98
  unsigned int v13; // eax | edx | stack - 0x98
  unsigned short *v14; // rcx | stack - 0x90
  unsigned int v15; // stack - 0x74
  unsigned char v16; // stack - 0x3c
  unsigned short v17; // ax | r9w | stack - 0x38
  bool v2; // zf
  unsigned short v3; // ax
  long long v4; // ram 0x140004660 | rax
  unsigned long long v5; // r14 | rax | rsi
  unsigned long long v6; // rax
  unsigned short *v7; // rcx | stack - 0x90
  char v8 [4]; // stack - 0x78
  long long *v9; // rdi | stack - 0x88
  
  v15 = 0;
  memset(v8,0,100);
  v5 = 0;
  v2 = 0;
  v12 = 0;
  GetStartupInfoW(v8);
  v1 = teb->Self->StackBase;
  while( true ) {
    v4 = 0;
    LOCK();
    v11 = dat_140004660 == 0;
    if (v11)
      dat_140004660 = v1;
    else {
      v4 = dat_140004660;
    }
    UNLOCK();
    if (v11) goto label_1400011c2;
    if (v4 == v1) break;
    Sleep(1000);
  }
  v2 = 1;
label_1400011c2:
  if (dat_140004668 != 1) { // branch-flip
    if (dat_140004668) // branch-flip
      dat_1400040a4 = 1;
    else {
      dat_140004668 = 1;
      for (v9 = &dat_140003310; v9 <= &dat_140003327; v9 = &v9[1]) {
        if ((int)v5)
          return 0xff;
        if (*v9)
          v5 = sub_140002010();
      }
      if ((int)v5)
        return 0xff;
    }
  }
  else {
    _amsg_exit(0x1f);
  }
  if (dat_140004668 == 1) {
    _initterm(0x1400032f8,0x140003308);
    dat_140004668 = 2;
  }
  if (!v2) {
    LOCK();
    dat_140004660 = 0;
    UNLOCK();
  }
  if ((dat_140004670) && (sub_140001570(0x140004670)))
    sub_140002010(0,2);
  v7 = (unsigned short *)*dat_140003258;
  if (!v7)
    return 0xff;
  v13 = v12;
  while ((v3 = *v7, 0x20 < v3 || ((v14 = v7, v3 && (v12))))) {
    if (v3 == 0x22) {
      v12 = v12 == 0;
      v13 = v12;
    }
    v7 = &v7[1];
  }
  while ((unsigned short)(v3 - 1) <= 0x1f) {
    v7 = &v7[1];
    v3 = *v7;
    v14 = v7;
  }
  v10 = 10;
  if (v16 & 1)
    v10 = v17;
  v6 = sub_1400019fc(0x140000000,0,v7,v10,v13,v14);
  dat_1400040a0 = (int)v6;
  if (!dat_1400040c0)
    exit(dat_1400040a0); // no-return
  if (!dat_1400040a4)
    _cexit(); // no-return
  return v6;
}

// Function: sub_1400013f0 @ 0x1400013f0
unsigned long long sub_1400013f0(unsigned long long *a0)
{
  int *v1; // rax
  
  v1 = (int *)*a0;
  if (((*v1 == -0x1f928c9d) && (v1[6] == 4)) && ((v1[8] + 0xe66cfae0U <= 2 || (v1[8] == 0x1994000))))
    terminate(); // no-return
  return 0;
}

// Function: sub_140001430 @ 0x140001430
unsigned long long sub_140001430(void)
{
  SetUnhandledExceptionFilter(sub_1400013f0);
  return 0;
}

// Function: _XcptFilter @ 0x14000144e
void _XcptFilter(void)
{
  _XcptFilter();
}

// Function: sub_14000145c @ 0x14000145c
int * sub_14000145c(short *a0)
{
  int *v1; // rax | rdx
  int *v2; // rax | rdx
  
  v1 = NULL;
  v2 = v1;
  if (((((unsigned long long)((long long)a0 - 1U) <= 0xfffffffffffffffd) && (*a0 == 0x5a4d)) && (0 <= *(int *)&a0[0x1e])) && ((*(unsigned int *)&a0[0x1e] <= 0xfffffff && (v2 = (int *)(*(int *)&a0[0x1e] + (long long)a0), *(int *)(*(int *)&a0[0x1e] + (long long)a0) != 0x4550))))
    v2 = v1;
  return v2;
}

// Function: sub_1400014b8 @ 0x1400014b8
unsigned int sub_1400014b8(unsigned int a0) // early-return x2
{
  long long v1; // rax
  
  v1 = GetModuleHandleW(0);
  if ((v1) && (v1 = sub_14000145c(v1), v1)) {
    if (*(short *)(v1 + 0x5c) == 2)
      return 2;
    if (*(short *)(v1 + 0x5c) == 3)
      return 1;
  }
  return a0;
}

// Function: _amsg_exit @ 0x140001504
void _amsg_exit(void)
{
  _amsg_exit();
}

// Function: sub_140001510 @ 0x140001510
unsigned long long sub_140001510(void)
{
  return 0;
}

// Function: sub_140001520 @ 0x140001520
long long sub_140001520(void *a0,unsigned long long a1) // return-dupe
{
  unsigned short v1; // r11w
  int v2; // r8d
  long long v3; // rax
  unsigned int v4; // r9d
  
  v2 = ((int *)a0)[0xf];
  v4 = 0;
  v1 = *(unsigned short *)((long long)a0 + v2 + 6LL);
  v3 = (long long)a0 + *(unsigned short *)((long long)a0 + v2 + 0x14LL) + 0x18ULL + v2;
  if (!v1)
    return 0;
  while ((a1 < *(unsigned int *)(v3 + 0xc) || (*(int *)(v3 + 8) + *(unsigned int *)(v3 + 0xc) <= a1))) {
    v4 += 1;
    v3 += 0x28;
    if (v1 <= v4)
      return 0;
  }
  return v3;
}

// Function: sub_140001570 @ 0x140001570
unsigned long long sub_140001570(long long a0) // early-return
{
  unsigned int v1; // eax
  unsigned long long v2; // rax
  
  v2 = sub_1400015d0(0x140000000);
  if (v1) {
    v2 = sub_140001520(0x140000000,a0 + -0x140000000);
    if (!v2) {
      v2 = 0;
      return v2;
    }
    v1 = *(unsigned int *)(v2 + 0x24) >> 0x1f;
    v1 = ~v1;
    v1 &= 1;
    v2 = v1;
  }
  return v2;
}

// Function: sub_1400015d0 @ 0x1400015d0
bool sub_1400015d0(short *a0)
{
  if ((*a0 == 0x5a4d) && (*(int *)(*(int *)&a0[0x1e] + (long long)a0) == 0x4550))
    return *(short *)&((int *)(*(int *)&a0[0x1e] + (long long)a0))[6] == 0x20b;
  return 0;
}

// Function: sub_140001604 @ 0x140001604
void sub_140001604(void)
{
  unsigned long long v1; // ram 0x140004040 | rax | rcx
  unsigned long long v2; // rax | stack + 0x18
  unsigned long long v3; // rax | stack + 0x18 | stack + 0x8
  unsigned long long v4; // stack + 0x10
  
  v2 = 0;
  v4 = 0;
  v1 = dat_140004040;
  if (dat_140004040 == 0x2b992ddfa232) {
    GetSystemTimeAsFileTime(&v2);
    v3 = v2;
    v3 ^= (unsigned int)GetCurrentProcessId();
    v3 ^= (unsigned int)GetCurrentThreadId();
    v3 ^= (unsigned long long)(unsigned int)GetTickCount() << 0x18;
    v3 = (unsigned int)GetTickCount() ^ v3 ^ (unsigned long long)&v3;
    QueryPerformanceCounter(&v4);
    v1 = (v4 << 0x20 ^ v4 ^ v3) & 0xffffffffffff;
    dat_140004040 = v1;
    if (v1 == 0x2b992ddfa232) {
      v1 = 0x2b992ddfa233;
      dat_140004040 = 0x2b992ddfa233;
    }
  }
  dat_140004080 = ~v1;
}

// Function: _initterm @ 0x1400016e3
void _initterm(void)
{
  _initterm();
}

// Function: __C_specific_handler @ 0x1400016ef
void __C_specific_handler(void)
{
  __C_specific_handler();
}

// Function: memset @ 0x140001706
void * memset(void *a0,int a1,unsigned long long a2)
{
  return (void *)memset(a0,a1,a2);
}

// Function: sub_140001714 @ 0x140001714
void sub_140001714(unsigned long long a0)
{
  SetUnhandledExceptionFilter(0);
  UnhandledExceptionFilter(a0);
  TerminateProcess(GetCurrentProcess(),0xc0000409);
}

// Function: sub_140001750 @ 0x140001750
void sub_140001750(unsigned long long a0)
{
  unsigned long long v1; // r8 | ram 0x140004278 | rax | rcx | stack - 0x40
  long long v2; // r9 | rax | stack - 0x48
  unsigned long long v3; // rdx | stack - 0x38
  unsigned long long v4; // stack - 0x30
  unsigned long long v5; // stack - 0x28
  unsigned long long v6; // ram 0x140004040 | rcx | rdx | stack - 0x20
  unsigned long long v7; // ram 0x140004080 | rcx | rdx | stack - 0x18
  
  v4 = 0;
  v5 = 0;
  v3 = 0;
  RtlCaptureContext(0x140004180);
  v1 = dat_140004278;
  v2 = RtlLookupFunctionEntry(dat_140004278,&v3,0);
  if (v2) // branch-flip
    RtlVirtualUnwind(0,v3,v1,v2,0x140004180,&v5,&v4,0);
  else {
    dat_140004278 = *dat_140004218;
    dat_140004218 = &dat_140004218[1];
  }
  dat_1400040f0 = dat_140004278;
  dat_1400040e0 = 0xc0000409;
  dat_1400040e4 = 1;
  dat_1400040f8 = 3;
  dat_140004100 = 2;
  dat_140004108 = dat_140004040;
  dat_140004110 = dat_140004080;
  v6 = dat_140004040;
  v7 = dat_140004080;
  dat_140004200 = a0;
  sub_140001714(0x140003000);
}

// Function: sub_140001900 @ 0x140001900
void sub_140001900(void)
{
  return;
}

// Function: sub_140001918 @ 0x140001918
void sub_140001918(unsigned long long a0,unsigned short *a1)
{
  int v1; // eax
  char v2 [32]; // stack - 0x58
  unsigned long long v3; // stack - 0x28
  unsigned long long v4; // stack - 0x20
  unsigned long long v5; // rax | rcx | stack - 0x18
  
  v5 = dat_140004040 ^ (unsigned long long)v2;
  v3 = 0;
  v4 = 0;
  FileTimeToLocalFileTime(0,a0);
  if ((FileTimeToSystemTime(a0,&v3)) && (v1 = GetDateFormatW(0x400,1,&v3,0,a1,0x80), 1 <= v1)) {
    a1 = &a1[v1];
    a1[-1] = 0x20;
    *a1 = 0;
    GetTimeFormatW(0x400,2,&v3,0,a1,0x7f - v1);
  }
  sub_140001c40(v5 ^ (unsigned long long)v2);
}

// Function: sub_1400019fc @ 0x1400019fc
void sub_1400019fc(void)
{
  short v1; // r8w
  short v10 [128]; // stack - 0x118
  long long v11 [2]; // ram 0x7ffe02c8 | rax | stack - 0x268
  short v12 [128]; // stack - 0x218
  unsigned long long v13; // r8
  unsigned long long v14; // rax | rcx | stack - 0x18
  unsigned long long v2; // rax | rcx
  short *v3; // r8 | rax | rcx
  long long v4; // rax
  short *v5; // rax | rcx
  long long v6; // rax | rbx | rdx
  long long v7; // rdx
  char v8 [32]; // stack - 0x288
  char v9 [64]; // stack - 0x258
  
  v14 = dat_140004040 ^ (unsigned long long)v8;
  HeapSetInformation(0,1,0);
  v11[0] = dat_7ffe02c8;
  v2 = GetModuleHandleW(0);
  if (!LoadStringW(v2,0x65,v9)) {
    sub_140001c40(v14 ^ (unsigned long long)v8); // return-dupe
    return;
  }
  if (v11[0]) { // branch-flip
    if (!sub_140001918(v11,v10)) {
      sub_140001c40(v14 ^ (unsigned long long)v8);
      return;
    }
    v2 = GetModuleHandleW(0);
    if (!LoadStringW(v2,0x66,v12,0x80)) {
      sub_140001c40(v14 ^ (unsigned long long)v8);
      return;
    }
    v6 = 0x80;
    v3 = v12;
    do {
      if (!*v3) break;
      v3 = &v3[1];
      v6 -= 1;
    } while (v6);
    v13 = -(unsigned long long)(v6 != 0) & 0x80U - v6;
    if (v6) {
      v3 = &v12[v13];
      v6 = 0x80 - v13;
      if (v6) {
        v4 = 0x7ffffffe;
        v7 = (long long)v10 - (long long)v3;
        do {
          if ((!v4) || (v1 = *(short *)(v7 + (long long)v3), !v1)) break;
          *v3 = v1;
          v4 -= 1;
          v3 = &v3[1];
          v6 -= 1;
        } while (v6);
      }
      v5 = &v3[-1];
      if (v6)
        v5 = v3;
      *v5 = 0;
    }
    v3 = v12;
  }
  else {
    v3 = NULL;
  }
  ShellAboutW(0,v9,v3,0);
  sub_140001c40(v14 ^ (unsigned long long)v8);
  return;
}

// Function: sub_140001b9c @ 0x140001b9c
unsigned long long sub_140001b9c(unsigned long long a0,unsigned long long a1,unsigned long long a2,void *a3)
{
  sub_140001bc0(a1,a3,((unsigned long long *)a3)[7]);
  return 1;
}

// Function: sub_140001bc0 @ 0x140001bc0
void sub_140001bc0(unsigned long long a0,void *a1,unsigned int *a2)
{
  unsigned long long v1; // rcx
  unsigned long long v2; // r10 | r9 | rcx
  
  v2 = a0;
  if (*(unsigned char *)a2 & 4)
    v2 = (int)a2[1] + a0 & (int)-a2[2];
  v1 = *(unsigned int *)(((long long *)a1)[2] + 8);
  if (*(unsigned char *)(v1 + 3 + ((long long *)a1)[1]) & 0xf)
    a0 += *(unsigned char *)(v1 + 3 + ((long long *)a1)[1]) & 0xfffffff0;
  sub_140001c40(a0 ^ *(unsigned long long *)((int)(*a2 & 0xfffffff8) + v2)); // tail-call
}

// Function: sub_140001c40 @ 0x140001c40
void sub_140001c40(long long a0)
{
  if ((a0 == dat_140004040) && (!(short)((unsigned long long)a0 >> 0x30)))
    return;
  sub_140001750(a0); // tail-call
}

// Function: sub_140001c80 @ 0x140001c80
void sub_140001c80(void)
{
  void *v1; // rax
  
  switch(dat_1400032d0) {
    case 0x140001cb0:
      (*(void (*)(void))v1)(); // jump-as-call
      return;
    
  }
}

// Function: sub_140001cb0 @ 0x140001cb0
void sub_140001cb0(void)
{
  void *v1; // rax
  
  (*(void (*)(void))v1)(); // jump-as-call
}

// Function: sub_140001ce0 @ 0x140001ce0
void sub_140001ce0(void)
{
  void *v1; // rax
  
  switch(dat_1400032d0) {
    case 0x140001cb0:
      (*(void (*)(void))v1)(); // jump-as-call
      return;
    
  }
}

// Function: sub_140001cf0 @ 0x140001cf0
void sub_140001cf0(unsigned long long *a0)
{
  _XcptFilter(*(unsigned int *)*a0,a0);
}

// Function: sub_140001d20 @ 0x140001d20
bool sub_140001d20(unsigned long long *a0)
{
  return *(int *)*a0 == -0x3ffffffb;
}

// Function: sub_140002010 @ 0x140002010
void sub_140002010(void)
{
  sub_140001c80(); // tail-call
}

