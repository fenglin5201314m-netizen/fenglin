import ctypes as c, pathlib, random, subprocess, json, tempfile
ROOT=pathlib.Path(__file__).resolve().parents[1]
class Gate(c.Structure):
    _fields_=[('request',c.c_uint8*16),('workspace',c.c_uint8*16),('binding',c.c_uint8*32),('generation',c.c_uint64),('expiry',c.c_uint64),('state',c.c_uint32)]
checks=0

def check(condition):
    global checks
    assert condition
    checks+=1

def path_oracle(raw):
    try: value=raw.decode('utf8')
    except UnicodeDecodeError:return False
    if not 0<len(raw)<=2048:return False
    parts=value.split('/')
    if any(not p or p in ('.','..') or len(p.encode())>255 or p.startswith('.la-transaction-') for p in parts):return False
    for ch in value:
        v=ord(ch)
        if v<32 or v==127 or ch=='\\' or 0x80<=v<=0x9f or v in (0x2028,0x2029) or 0x202a<=v<=0x202e or 0x2066<=v<=0x2069:return False
    return True

reports=[]
with tempfile.TemporaryDirectory(prefix='localagent-tests-') as tmp:
 for compiler in ('cc','clang'):
    libfile=pathlib.Path(tmp)/(compiler+'.so')
    subprocess.run([compiler,'-shared','-fPIC','-std=c11','-Wall','-Wextra','-Werror',str(ROOT/'Core/ApprovalGate.c'),'-o',str(libfile)],check=True)
    lib=c.CDLL(str(libfile)); ptr=c.POINTER(c.c_uint8)
    lib.la_gate_init.argtypes=[c.POINTER(Gate),ptr,ptr,ptr,c.c_uint64,c.c_uint64]
    lib.la_gate_decide.argtypes=[c.POINTER(Gate),c.c_int,c.c_uint64]
    lib.la_gate_consume.argtypes=[c.POINTER(Gate),ptr,ptr,ptr,c.c_uint64,c.c_uint64]
    lib.la_gate_invalidate.argtypes=[c.POINTER(Gate)]
    lib.la_path_valid.argtypes=[ptr,c.c_size_t]
    rng=random.Random(73199); start=checks
    for _ in range(10000):
        r=(c.c_uint8*16)(*rng.randbytes(16));w=(c.c_uint8*16)(*rng.randbytes(16));b=(c.c_uint8*32)(*rng.randbytes(32))
        g=Gate();lib.la_gate_init(c.byref(g),r,w,b,42,1000)
        state=1
        for _ in range(12):
            action=rng.randrange(3);now=rng.randrange(850,1100)
            if action==0:
                answer=rng.choice([-1,0,1,2]);expected=1 if state!=1 else 2 if now>=1000 else 0
                if state==1:state=3 if now>=1000 or answer!=1 else 2
                actual=lib.la_gate_decide(c.byref(g),answer,now)
            elif action==1:
                wrong=rng.choice([True,False]);expected=1 if state!=2 else 2 if now>=1000 else 3 if wrong else 0
                if state==2:state=4
                actual=lib.la_gate_consume(c.byref(g),r,w,b,41 if wrong else 42,now)
            else:
                lib.la_gate_invalidate(c.byref(g));state=3;actual=0;expected=0
            check(actual==expected);check(g.state==state)
    vectors=[b'',b'/etc/passwd',b'a/../b',b'a\x00b',b'.la-transaction-x',b'a'*255,b'a'*256,'目录/代码.py'.encode(),'emoji/😀.txt'.encode()]
    vectors += [rng.randbytes(rng.randrange(1,80)) for _ in range(12000)]
    for raw in vectors:
        array=(c.c_uint8*max(1,len(raw)))(*raw)
        check(bool(lib.la_path_valid(array,len(raw)))==path_oracle(raw))
    reports.append({'compiler':compiler,'assertions':checks-start,'status':'PASS'})
source=(ROOT/'Core/ReleaseSafety.swift').read_text()
check('originalCommitsQualified = false' in source)
check('isolatedGuestQualified = false' in source)
check('guard ReleaseSafety.originalCommitsQualified' in (ROOT/'Core/SafeFileIO.swift').read_text())
check('la_path_valid' in (ROOT/'Core/SafeFileIO.swift').read_text())
report={'scope':'Actual production C gate/path implementation; Swift source contract only, NOT iOS runtime validation','assertions':checks,'tests':reports,'status':'PASS'}
(ROOT/'Build').mkdir(exist_ok=True)
(ROOT/'Build/security-results.json').write_text(json.dumps(report,indent=2))
print(json.dumps(report,indent=2))
