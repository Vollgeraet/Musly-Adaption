# Baut aus den Bionic-Quellen (AOSP) eine kleine Link-Umgebung fuer arm64, API 24.
import re,subprocess,os,shutil
B='/tmp/bionic'; S='/tmp/ndk/sys'
os.makedirs(S+'/lib',exist_ok=True)
API=24
def syms(path):
    out=[];ver=None;skip=False
    for l in open(path):
        l=l.rstrip()
        m=re.match(r'^(\w+)\s*\{(.*)$',l)
        if m:
            tags=m[2]; ver=m[1]
            skip='PRIVATE' in ver or 'PLATFORM' in ver or '_DEPRECATED' in ver or 'platform-only' in tags
            sect=tags; continue
        if l.startswith('}'): ver=None; continue
        m=re.match(r'^\s+([\w$.]+);\s*(#.*)?$',l)
        if not m or not ver or skip: continue
        name,t=m[1],(m[2] or '')
        toks=t.replace('#','').split()
        for tt in [toks,(sect.split('#')[1].split() if '#' in sect else [])]:
            a=[x for x in tt if x in('arm','arm64','x86','x86_64','riscv64')]
            if a and 'arm64' not in a: break
            i=[int(x.split('=')[1]) for x in tt if x.startswith('introduced=') and x.split('=')[1].isdigit()]
            i+= [int(x.split('=')[1]) for x in tt if x.startswith('introduced-arm64=')]
            if i and max(i)>API: break
            if any(x in ('platform-only','apex','llndk','systemapi') for x in tt): break
        else: out.append((name,'var' in toks))
    return out
for lib,p in (('c','libc/libc.map.txt'),('m','libm/libm.map.txt'),('dl','libdl/libdl.map.txt')):
    s=syms(f'{B}/{p}')
    seen=set();c=''
    for n,v in s:
        if n in seen: continue
        seen.add(n)
        c+=f'.globl {n}\n.type {n},%{"object" if v else "function"}\n{n}:\n.xword 0\n.size {n},8\n'
    open(f'{S}/{lib}.s','w').write('.data\n'+c)
    subprocess.check_call(['clang','--target=aarch64-linux-android24','-c',f'{S}/{lib}.s','-o',f'{S}/{lib}.o'])
    subprocess.check_call(['ld.lld','-shared','-m','aarch64linux','-soname',f'lib{lib}.so',f'{S}/{lib}.o','-o',f'{S}/lib/lib{lib}.so'])
    print(lib,len(seen))
inc=S+'/include'
shutil.rmtree(inc,ignore_errors=True)
shutil.copytree(B+'/libc/include',inc)
for d in ('uapi','android/uapi'): shutil.copytree(f'{B}/libc/kernel/{d}',inc,dirs_exist_ok=True)
shutil.copytree(B+'/libc/kernel/uapi/asm-arm64',inc,dirs_exist_ok=True)
for d in ('scsi',):
    p=f'{B}/libc/kernel/android/scsi/{d}'
    if os.path.isdir(p): shutil.copytree(p,f'{inc}/{d}',dirs_exist_ok=True)
for f in os.listdir(B+'/libm/include') if os.path.isdir(B+'/libm/include') else []:
    if f.endswith('.h'): shutil.copy(f'{B}/libm/include/{f}',inc)
