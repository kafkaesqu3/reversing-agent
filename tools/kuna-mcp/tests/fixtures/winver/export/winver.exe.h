#ifndef WINVER_EXE_H
#define WINVER_EXE_H

/* kuna recompile prelude (generated): core scalar typedefs */
#include <stdbool.h>
/* target pointers are 8 bytes: compile for that data model, or a
   `T *` member of a different width moves every field after it */

typedef double float8;
typedef float float4;
typedef int int4;
typedef int wchar4;
typedef long double float10; /* sizeof may differ */
typedef long double float16; /* sizeof may differ */
typedef long long int8;
typedef short int2;
typedef short wchar2;
typedef signed char int1;
typedef unsigned char code; /* pseudo (function body) type */
typedef unsigned char uint1;
typedef unsigned char xunknown1;
typedef unsigned int uint4;
typedef unsigned int xunknown4;
typedef unsigned long long uint8;
typedef unsigned long long xunknown8;
typedef unsigned short uint2;
typedef unsigned short xunknown2;

/* the Ghidra/kuna `undefined` family */
typedef unsigned char undefined;
typedef unsigned char undefined1;
typedef unsigned short undefined2;
typedef unsigned int undefined3; /* 3 bytes in the decompiler; sizeof differs */
typedef unsigned int undefined4;
typedef unsigned long long undefined5; /* 5 bytes in the decompiler; sizeof differs */
typedef unsigned long long undefined6; /* 6 bytes in the decompiler; sizeof differs */
typedef unsigned long long undefined7; /* 7 bytes in the decompiler; sizeof differs */
typedef unsigned long long undefined8;
typedef struct { unsigned char b[16]; } undefined16;
typedef struct { unsigned char b[32]; } undefined32;

/* user-defined types */
typedef struct PEB PEB;
typedef struct _TEB _TEB;
typedef struct TEB TEB;

struct PEB {
    unsigned char InheritedAddressSpace;
    unsigned char ReadImageFileExecOptions;
    unsigned char BeingDebugged;
    unsigned char BitField;
    undefined1 _pad4[4];
    unsigned long long Mutant;
    unsigned long long ImageBaseAddress;
    unsigned long long Ldr;
    unsigned long long ProcessParameters;
    unsigned long long SubSystemData;
    unsigned long long ProcessHeap;
    unsigned long long FastPebLock;
    undefined1 _pad40[24];
    unsigned long long KernelCallbackTable;
    undefined1 _pad60[16];
    unsigned int TlsExpansionCounter;
    undefined1 _pad74[4];
    unsigned long long TlsBitmap;
    undefined1 _pad80[56];
    unsigned int NumberOfProcessors;
    unsigned int NtGlobalFlag;
    undefined1 _padc0[40];
    unsigned int NumberOfHeaps;
    undefined1 _padec[4];
    unsigned long long ProcessHeaps;
    undefined1 _padf8[32];
    unsigned int OSMajorVersion;
    unsigned int OSMinorVersion;
    unsigned short OSBuildNumber;
    undefined1 _pad122[2];
    unsigned int OSPlatformId;
    undefined1 _pad128[408];
    unsigned int SessionId;
    undefined1 _pad2c4[1292];
};

struct _TEB {
    unsigned long long ExceptionList;
    unsigned long long StackBase;
    unsigned long long StackLimit;
    unsigned long long SubSystemTib;
    unsigned long long FiberData;
    unsigned long long ArbitraryUserPointer;
    unsigned long long Self;
    unsigned long long EnvironmentPointer;
    unsigned long long UniqueProcess;
    unsigned long long UniqueThread;
    unsigned long long ActiveRpcHandle;
    unsigned long long ThreadLocalStoragePointer;
    PEB *ProcessEnvironmentBlock;
    unsigned int LastErrorValue;
    unsigned int CountOfOwnedCriticalSections;
    unsigned long long CsrClientThread;
    unsigned long long Win32ThreadInfo;
    undefined1 _pad80[136];
    unsigned int CurrentLocale;
    undefined1 _pad10c[4420];
    unsigned int LastStatusValue;
    undefined1 _pad1254[556];
    unsigned long long TlsSlots[64];
    undefined1 _pad1680[256];
    unsigned long long TlsExpansionSlots;
    undefined1 _pad1788[240];
};

struct TEB {
    unsigned long long ExceptionList;
    unsigned long long StackBase;
    unsigned long long StackLimit;
    unsigned long long SubSystemTib;
    unsigned long long FiberData;
    unsigned long long ArbitraryUserPointer;
    _TEB *Self;
    unsigned long long EnvironmentPointer;
    unsigned long long UniqueProcess;
    unsigned long long UniqueThread;
    unsigned long long ActiveRpcHandle;
    unsigned long long ThreadLocalStoragePointer;
    PEB *ProcessEnvironmentBlock;
    unsigned int LastErrorValue;
    unsigned int CountOfOwnedCriticalSections;
    unsigned long long CsrClientThread;
    unsigned long long Win32ThreadInfo;
    undefined1 _pad80[136];
    unsigned int CurrentLocale;
    undefined1 _pad10c[4420];
    unsigned int LastStatusValue;
    undefined1 _pad1254[556];
    unsigned long long TlsSlots[64];
    undefined1 _pad1680[256];
    unsigned long long TlsExpansionSlots;
    undefined1 _pad1788[240];
};


/* globals the code names by address */
extern long long dat_140003310;
extern long long dat_140003327;

/* function prototypes */
void sub_1400013c0(void);
unsigned long long sub_140001010(void);
void sub_1400010f0(void);
unsigned long long sub_140001140(void);
unsigned long long sub_1400013f0(unsigned long long *a0);
unsigned long long sub_140001430(void);
void _XcptFilter(void);
int * sub_14000145c(short *a0);
unsigned int sub_1400014b8(unsigned int a0);
void _amsg_exit(void);
unsigned long long sub_140001510(void);
long long sub_140001520(void *a0,unsigned long long a1);
unsigned long long sub_140001570(long long a0);
bool sub_1400015d0(short *a0);
void sub_140001604(void);
void _initterm(void);
void __C_specific_handler(void);
void * memset(void *a0,int a1,unsigned long long a2);
void sub_140001714(unsigned long long a0);
void sub_140001750(unsigned long long a0);
void sub_140001900(void);
void sub_140001918(unsigned long long a0,unsigned short *a1);
void sub_1400019fc(void);
unsigned long long sub_140001b9c(unsigned long long a0,unsigned long long a1,unsigned long long a2,void *a3);
void sub_140001bc0(unsigned long long a0,void *a1,unsigned int *a2);
void sub_140001c40(long long a0);
void sub_140001c80(void);
void sub_140001cb0(void);
void sub_140001ce0(void);
void sub_140001cf0(unsigned long long *a0);
bool sub_140001d20(unsigned long long *a0);
void sub_140002010(void);

#endif /* WINVER_EXE_H */
