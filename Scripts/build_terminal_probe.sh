#!/bin/bash
# Build/link/packaging probe ONLY. No guest execution, app changes or host mounts.
set -Eeuo pipefail
# Discard inherited credentials, compiler overrides and user Git configuration.
if [[ ${TERMINAL_PROBE_CLEAN:-} != 1 ]]; then
  exec /usr/bin/env -i HOME="$HOME" USER="${USER:-runner}" TMPDIR="${TMPDIR:-/tmp}" \
    PATH=/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin TERMINAL_PROBE_CLEAN=1 \
    /bin/bash "$0"
fi
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_TERMINAL_PROMPT=0
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1
ROOT=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p "$ROOT/Build/TerminalProbe"
RUN=$(mktemp -d "$ROOT/Build/TerminalProbe/run.XXXXXX")
export RUN
mkdir -p "$RUN/logs" "$RUN/output"
echo "Build probe logs: $RUN/logs/build.log"
exec > "$RUN/logs/build.log" 2>&1
FAILED_COMMAND='' FAILED_LINE=0
trap 'FAILED_COMMAND=$BASH_COMMAND; FAILED_LINE=$LINENO' ERR
finish() {
  local rc=$?
  trap - EXIT ERR
  for b in ios host; do
    if [[ -d "$RUN/$b/meson-logs" ]]; then
      cp -R "$RUN/$b/meson-logs" "$RUN/logs/$b-meson-logs"
    fi
    for f in build.ninja compile_commands.json; do
      [[ ! -f "$RUN/$b/$f" ]] || cp "$RUN/$b/$f" "$RUN/logs/$b-$f"
    done
  done
  RC="$rc" FAILED_COMMAND="$FAILED_COMMAND" FAILED_LINE="$FAILED_LINE" python3 - <<'PY'
import json, os, pathlib, datetime
p = pathlib.Path(os.environ['RUN'])
d = dict(exit_code=int(os.environ['RC']), failed_command=os.environ['FAILED_COMMAND'],
         failed_line=int(os.environ['FAILED_LINE']), completed_utc=datetime.datetime.now(datetime.timezone.utc).isoformat(),
         interpreter_executed=False, app_integrated=False, terminal_ready=False)
(p/'status.json').write_text(json.dumps(d, indent=2)+'\n')
PY
  echo "Probe exit=$rc; results=$RUN"
  exit "$rc"
}
trap finish EXIT
[[ $(uname -s) == Darwin && $(uname -m) == x86_64 ]] || { echo 'ERROR: requires macOS Intel, not Linux or ARM host'; exit 1; }
export DEVELOPER_DIR=/Applications/Xcode_16.4.app/Contents/Developer
[[ -d "$DEVELOPER_DIR" ]] || { echo 'ERROR: pinned Xcode 16.4 missing'; exit 1; }
ISH=0fd17a135e78b7a0cf08a4f5831217bbb76ed22f
REF=1a71df0f381cefde80bf912b723de6f9831bc177
export ISH REF
command -v python3
command -v brew
for formula in llvm lld libarchive ninja pkg-config; do
  if ! brew list --versions "$formula" >/dev/null 2>&1; then brew install "$formula"; fi
done
LLVM=$(brew --prefix llvm)
ARCHIVE=$(brew --prefix libarchive)
export LLVM ARCHIVE
[[ -x "$LLVM/bin/clang" && -x "$LLVM/bin/llvm-readelf" ]]
LLD="$LLVM/bin/ld.lld"
if [[ ! -x "$LLD" ]]; then
  LLD=$(command -v ld.lld || true)
  [[ -n "$LLD" ]] || LLD=/usr/local/opt/lld/bin/ld.lld
fi
[[ -x "$LLD" ]] || { echo 'ERROR: ELF linker ld.lld is missing after explicit llvm/lld dependency installation'; exit 1; }
# Only ld.lld is added to PATH: never put LLVM clang ahead of Apple clang.
mkdir "$RUN/linker-bin"
ln -s "$LLD" "$RUN/linker-bin/ld.lld"
export PATH="$RUN/linker-bin:$PATH"
export PKG_CONFIG_PATH="$ARCHIVE/lib/pkgconfig"
APPLE_CC=$(xcrun --sdk iphoneos --find clang)
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
MAC_SDK=$(xcrun --sdk macosx --show-sdk-path)
export APPLE_CC SDK MAC_SDK
python3 -m venv "$RUN/venv"
"$RUN/venv/bin/python" -m pip --disable-pip-version-check install meson==1.7.2
MESON="$RUN/venv/bin/meson"
{
  xcodebuild -version
  xcrun --sdk iphoneos --show-sdk-version
  "$APPLE_CC" --version
  "$LLVM/bin/clang" --version
  "$LLD" --version
  "$MESON" --version
  ninja --version
  brew list --versions llvm lld libarchive ninja pkg-config
} > "$RUN/logs/tool-versions.txt"
# Blob filtering avoids history blobs; detached source and every submodule remain pinned.
git clone --filter=blob:none --no-tags --no-checkout https://github.com/OpenMinis/ish-arm64.git "$RUN/source"
git -C "$RUN/source" checkout --detach "$ISH"
# Upstream marks deps/linux update=none. Override it to inventory ALL recursive pins.
git -C "$RUN/source" -c submodule.deps/linux.update=checkout submodule update --init --recursive --depth 1
[[ $(git -C "$RUN/source" rev-parse HEAD) == "$ISH" ]]
python3 "$ROOT/Scripts/patch_terminal_gadgets.py" "$RUN/source" "$RUN/logs/gadget-patch.json"
git -C "$RUN/source" diff --binary > "$RUN/logs/localagent-runtime.patch"
git -C "$RUN/source" submodule status --recursive > "$RUN/logs/submodules.txt"
python3 -c 'import pathlib,sys; s=pathlib.Path(sys.argv[1]).read_text(); assert all(x.startswith(" ") for x in s.splitlines()), "uninitialized or mismatched recursive submodule"' "$RUN/logs/submodules.txt"
cp "$RUN/source/.gitmodules" "$RUN/logs/gitmodules.txt"
cp "$RUN/source/vdso/arm64/meson.build" "$RUN/logs/vdso-arm64-meson.build"
cp "$RUN/source/meson_options.txt" "$RUN/logs/meson_options.txt"
# Actual pinned VDSO Meson probes these absolute LLVM paths, not CC.
[[ -x /usr/local/opt/llvm/bin/clang ]]
[[ /usr/local/opt/llvm/bin/clang -ef "$LLVM/bin/clang" ]]
python3 - <<'PY'
import os, pathlib
r=pathlib.Path(os.environ['RUN']); sdk=os.environ['SDK']; cc=os.environ['APPLE_CC']
(r/'ios-cross.ini').write_text(f'''[binaries]
c = ['{cc}', '-arch', 'arm64', '-isysroot', '{sdk}', '-miphoneos-version-min=16.0']
ar = '/usr/bin/ar'
strip = '/usr/bin/strip'
pkg-config = 'false'
[host_machine]
system = 'darwin'
cpu_family = 'aarch64'
cpu = 'aarch64'
endian = 'little'
[built-in options]
c_args = []
c_link_args = ['-L{sdk}/usr/lib']
[properties]
needs_exe_wrapper = true
sys_root = '{sdk}'
''')
mac=os.environ['MAC_SDK']
(r/'host-native.ini').write_text(f"[binaries]\nc = ['{cc}', '-isysroot', '{mac}']\n[built-in options]\nc_args = ['-isysroot', '{mac}']\nc_link_args = ['-isysroot', '{mac}']\n")
PY
cp "$RUN/ios-cross.ini" "$RUN/host-native.ini" "$RUN/logs/"
IOS_OPTIONS=(--buildtype=release -Ddefault_library=static -Db_ndebug=true -Dlog= -Dlog_handler=nslog -Dkernel=ish -Dengine=asbestos -Dguest_arch=arm64 -Djit=false)
"$MESON" setup "$RUN/ios" "$RUN/source" --cross-file "$RUN/ios-cross.ini" --native-file "$RUN/host-native.ini" "${IOS_OPTIONS[@]}"
"$MESON" introspect "$RUN/ios" --buildoptions > "$RUN/logs/ios-options.json"
ninja -C "$RUN/ios" -j3 libish.a libish_emu.a libfakefs.a vdso/arm64/libvdso.so.elf
mkdir -p "$RUN/output/libs" "$RUN/output/resources" "$RUN/output/licenses/upstream"
for a in libish.a libish_emu.a libfakefs.a; do
  test -s "$RUN/ios/$a"
  cp "$RUN/ios/$a" "$RUN/output/libs/"
done
test -s "$RUN/ios/vdso/arm64/libvdso.so.elf"
cp "$RUN/ios/vdso/arm64/libvdso.so.elf" "$RUN/output/resources/"
cp "$RUN/source/LICENSE.md" "$RUN/source/LICENSE.IOS" "$RUN/output/licenses/upstream/"
"$LLVM/bin/llvm-readelf" -h "$RUN/output/resources/libvdso.so.elf" > "$RUN/logs/vdso-elf-header.txt"
# Real device link probe: force-load all three archives; NEVER execute the result.
printf 'int main(void) { return 0; }\n' > "$RUN/link-probe.c"
"$APPLE_CC" -arch arm64 -isysroot "$SDK" -miphoneos-version-min=16.0 "$RUN/link-probe.c" \
  -Wl,-force_load,"$RUN/output/libs/libish.a" \
  -Wl,-force_load,"$RUN/output/libs/libish_emu.a" \
  -Wl,-force_load,"$RUN/output/libs/libfakefs.a" \
  -lsqlite3 -lz -liconv -framework Foundation -framework Security \
  -Wl,-map,"$RUN/logs/device-link.map" -o "$RUN/output/link-probe"
xcrun vtool -show-build "$RUN/output/link-probe" > "$RUN/logs/device-link-build.txt"
# Host-only converter uses x86 guest configuration; no Intel ARM64-guest gadgets exist.
"$MESON" setup "$RUN/host" "$RUN/source" --native-file "$RUN/host-native.ini" \
  --buildtype=release -Ddefault_library=static -Db_ndebug=true -Dlog= \
  -Dkernel=ish -Dengine=asbestos -Dguest_arch=x86 -Djit=false
"$MESON" introspect "$RUN/host" --buildoptions > "$RUN/logs/host-options.json"
ninja -C "$RUN/host" -j3 tools/fakefsify
ROOTFS_URL=https://dl-cdn.alpinelinux.org/alpine/v3.21/releases/aarch64/alpine-minirootfs-3.21.0-aarch64.tar.gz
ROOTFS_SHA=f31202c4070c4ef7de9e157e1bd01cb4da3a2150035d74ea5372c5e86f1efac1
export ROOTFS_URL ROOTFS_SHA
curl --fail --location --retry 3 --connect-timeout 30 --max-time 300 --max-filesize 67108864 \
  "$ROOTFS_URL" -o "$RUN/alpine.tar.gz"
printf '%s  %s\n' "$ROOTFS_SHA" "$RUN/alpine.tar.gz" | shasum -a 256 -c -
# Inspect, never extract on host: fakefsify preserves guest link/device metadata.
python3 - <<'PY'
import json, os, pathlib, posixpath, tarfile
r=pathlib.Path(os.environ['RUN']); total=count=0; inventory=[]
with tarfile.open(r/'alpine.tar.gz', 'r|gz') as t:
    for m in t:
        name=posixpath.normpath(m.name)
        if m.name.startswith('/') or name=='..' or name.startswith('../'):
            raise SystemExit('ERROR: unsafe rootfs member '+m.name)
        if m.islnk():
            target=posixpath.normpath(m.linkname)
            if m.linkname.startswith('/') or target=='..' or target.startswith('../'):
                raise SystemExit('ERROR: unsafe rootfs hardlink '+m.linkname)
        if not (m.isfile() or m.isdir() or m.issym() or m.islnk() or m.isdev() or m.isfifo()):
            raise SystemExit('ERROR: unsupported tar member '+m.name)
        total+=m.size; count+=1
        if total>64*1024*1024 or count>100000:
            raise SystemExit('ERROR: rootfs exceeds 64 MiB / 100000 members')
        inventory.append(dict(name=m.name,size=m.size,type=m.type.decode(),link=m.linkname))
(r/'logs/rootfs-inventory.json').write_text(json.dumps(dict(uncompressed_bytes=total,members=inventory),indent=2)+'\n')
PY
"$RUN/host/tools/fakefsify" "$RUN/alpine.tar.gz" "$RUN/output/resources/alpine-rootfs"
test -s "$RUN/output/resources/alpine-rootfs/meta.db"
test -d "$RUN/output/resources/alpine-rootfs/data"
# Validate objects with Apple tools and collect undefined symbols, no blanket nm success claim.
for a in libish.a libish_emu.a libfakefs.a; do
  xcrun lipo -info "$RUN/output/libs/$a" > "$RUN/logs/$a-lipo.txt"
  xcrun lipo "$RUN/output/libs/$a" -verify_arch arm64
  xcrun ar -t "$RUN/output/libs/$a" > "$RUN/logs/$a-members.txt"
  xcrun nm -u "$RUN/output/libs/$a" > "$RUN/logs/$a-undefined.txt"
done
python3 - <<'PY'
import datetime, hashlib, json, os, pathlib, re, shutil, sqlite3, struct, subprocess
r=pathlib.Path(os.environ['RUN']); src=r/'source'; out=r/'output'; logs=r/'logs'
def sha(p):
    h=hashlib.sha256()
    with p.open('rb') as f:
        for b in iter(lambda:f.read(1048576),b''): h.update(b)
    return h.hexdigest()
def call(*args): return subprocess.check_output(args, text=True)
def require(ok,msg):
    if not ok: raise SystemExit('ERROR: '+msg)
substatus=(logs/'submodules.txt').read_text()
require(all(s.startswith(' ') for s in substatus.splitlines()),'recursive submodule pin mismatch')
options=json.loads((logs/'ios-options.json').read_text())
opts={o['name']:o['value'] for o in options}
for k,v in dict(jit=False,guest_arch='arm64',kernel='ish',engine='asbestos',default_library='static').items():
    require(opts[k]==v,'unexpected iOS option '+k)
elf=(out/'resources/libvdso.so.elf').read_bytes()
require(elf[:6]==b'\x7fELF\x02\x01' and struct.unpack_from('<H',elf,18)[0]==183,'VDSO not AArch64 ELF64 little endian')
checks={}
for archive in sorted((out/'libs').glob('*.a')):
    # macOS ar -p returns raw representative object, then vtool checks device/minOS.
    names=(logs/(archive.name+'-members.txt')).read_text().splitlines()
    members=[n for n in names if not n.startswith('__.SYMDEF')]
    require(bool(members),'empty archive '+archive.name)
    member=members[0]; obj=logs/(archive.name+'-representative.o')
    obj.write_bytes(subprocess.check_output(['xcrun','ar','-p',str(archive),member]))
    text=call('xcrun','vtool','-show-build',str(obj))
    (logs/(archive.name+'-build-version.txt')).write_text(text)
    require(bool(re.search(r'platform\s+IOS\b',text)),'not device IOS: '+archive.name)
    require(bool(re.search(r'minos\s+16\.0\b',text)),'deployment target mismatch: '+archive.name)
    arch=call('xcrun','lipo','-archs',str(archive)).strip()
    require(arch=='arm64','non-arm64 archive '+archive.name)
    checks[archive.name]=dict(sha256=sha(archive),architecture=arch,member_count=len(members),representative=member,build_version=text)
rootfs=out/'resources/alpine-rootfs'
rootfs_bytes=sum(p.stat().st_size for p in rootfs.rglob('*') if p.is_file())
require(rootfs_bytes<=64*1024*1024,'converted rootfs exceeds 64 MiB')
with sqlite3.connect(f'file:{rootfs}/meta.db?mode=ro',uri=True) as db:
    require(db.execute('PRAGMA quick_check').fetchone()[0]=='ok','fakefs SQLite corruption')
# Export tracked headers retaining paths, plus all available upstream/submodule notices.
tracked=subprocess.check_output(['git','-C',str(src),'ls-files','--recurse-submodules','-z']).decode().split('\0')
licenses=[]
for rel in filter(None,tracked):
    p=src/rel
    if not p.is_file(): continue
    if p.suffix=='.h' and not rel.startswith('deps/'):
        dest=out/'include/ish'/rel; dest.parent.mkdir(parents=True,exist_ok=True); shutil.copy2(p,dest)
    if re.match(r'(?i)^(licen[sc]e|copying|copyright|notice|gpl|lgpl|agpl)([._-]|$)',p.name):
        dest=out/'licenses/source'/rel; dest.parent.mkdir(parents=True,exist_ok=True); shutil.copy2(p,dest)
        licenses.append(rel)
require(bool(licenses),'missing upstream notices')
require((src/'LICENSE.md').is_file() and (src/'LICENSE.IOS').is_file(),'required GPL/iOS notices missing')
require((r/'ios/cpu-offsets.h').is_file(),'generated cpu-offsets.h missing')
shutil.copy2(r/'ios/cpu-offsets.h',out/'include/ish/cpu-offsets.h')
notes='''BUILD/LINK PROBE ONLY; not a production dependency package or terminal-ready claim.
No ARM64 guest interpreter, shell, PID1, app, model, host bind mounts or offload registration executed.
Never use a one-shot shell as guest PID1: pinned kernel/exit.c halt_system calls host _exit(0).
Keep an inert guest init before any future runtime tests. No runtime bridge is included here.
Historical Alpine 3.21.0 is a SHA-verified probe fixture, NOT recommended for distribution.
Rootfs is unchanged; guest directory setup, package/source notices, sandbox, signed-device execution,
resource installation/inode rebuild and license compliance/distribution review remain future work.
Upstream GPL and LICENSE.IOS preserved with recursive third-party notices; no license exemption claimed.
No AOT image, JIT execution, entitlements, RootfsPatch.bundle or app source integration.
'''
(out/'PROBE-NOTES.txt').write_text(notes)
config=src/'deps/config.h'
if config.is_file():
    dest=out/'include/ish/deps/config.h'; dest.parent.mkdir(parents=True,exist_ok=True); shutil.copy2(config,dest)
repo=r.parent.parent.parent
info=dict(schema=1,scope='dependency-build-link-probe-only',created_utc=datetime.datetime.now(datetime.timezone.utc).isoformat(),
    source=dict(url='https://github.com/OpenMinis/ish-arm64.git',sha=os.environ['ISH'],reference_openminis_sha=os.environ['REF'],
                recursive_submodules=substatus.splitlines(),source_modified=True,local_patch=json.loads((logs/'gadget-patch.json').read_text())),
    scripts={f:sha(repo/f) for f in ['Scripts/build_terminal_probe.sh','Scripts/patch_terminal_gadgets.py','.github/workflows/terminal-runtime-probe.yml']},
    target=dict(platform='iphoneos',architecture='arm64',deployment_target='16.0',sdk=os.environ['SDK'],host='macos-15-intel'),
    ios_options=opts,host_options=json.loads((logs/'host-options.json').read_text()),jobs=3,
    tool_versions=(logs/'tool-versions.txt').read_text(),llvm=os.environ['LLVM'],apple_clang=os.environ['APPLE_CC'],meson='1.7.2',
    rootfs=dict(url=os.environ['ROOTFS_URL'],sha256=os.environ['ROOTFS_SHA'],limit_bytes=67108864,converted_bytes=rootfs_bytes,production=False),
    archives=checks,vdso=dict(format='ELF64',machine='AArch64',sha256=sha(out/'resources/libvdso.so.elf')),
    checks=dict(archive_architecture=True,representative_objects_device_ios16=True,all_archives_force_load_link=True,
                rootfs_sqlite_quick_check=True,interpreter_executed=False,app_integrated=False,terminal_ready=False),
    licenses=licenses,warnings=notes.splitlines())
(out/'info.json').write_text(json.dumps(info,indent=2)+'\n')
manifest=[dict(path=str(p.relative_to(out)),bytes=p.stat().st_size,sha256=sha(p)) for p in sorted(out.rglob('*')) if p.is_file()]
(out/'sha256-manifest.json').write_text(json.dumps(manifest,indent=2)+'\n')
PY
tar -czf "$RUN/terminal-probe.tar.gz" -C "$RUN" output logs
shasum -a 256 "$RUN/terminal-probe.tar.gz" > "$RUN/terminal-probe.tar.gz.sha256"
echo 'PASS: static build, device force-load link, VDSO and rootfs packaging checks; NOT interpreter execution.'
