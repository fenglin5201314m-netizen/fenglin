#!/usr/bin/env python3
"""Pinned-source fix: retain canonical math.S gadgets; never allow duplicate symbols."""
from pathlib import Path
import hashlib,json,sys
source=Path(sys.argv[1]);log=Path(sys.argv[2])
p=source/'asbestos/guest-arm64/gadgets-aarch64/bits.S'
math=source/'asbestos/guest-arm64/gadgets-aarch64/math.S'
gen=source/'asbestos/guest-arm64/gen.c'
expected={p:'f7b3e532d4e80880097edda8b520a7304d2ca6c65492b301c23d17be067d5814',math:'b0022475fbf611a6aba2268d5d727ea44227d232a5055514e61810a0d7c70c29',gen:'e7cbefd7dc5fdf8df3827f0530f9c13e20e63ee843008a62e99535fa70c08c91'}
for file,want in expected.items():
 assert hashlib.sha256(file.read_bytes()).hexdigest()==want,'Upstream source changed: '+str(file)
s=p.read_text();m=math.read_text();g=gen.read_text();original=s
blocks={
 'sxtw':'.gadget sxtw\n    sxtw _tmp, w0\n    gret\n',
 'uxtb':'.gadget uxtb\n    uxtb w0, w0\n    mov _tmp, x0\n    gret\n',
 'uxth':'.gadget uxth\n    uxth w0, w0\n    mov _tmp, x0\n    gret\n',
 'rev32':'.gadget rev32\n    rev w0, w0\n    mov _tmp, x0\n    gret\n'}
for name,block in blocks.items():
 assert s.count(block)==1 and m.count('.gadget '+name+'\n')==1
 assert 'gadget_'+name in g
 s=s.replace(block,'// LocalAgent integration: canonical gadget is in math.S.\n')
# math.S uxtb/uxth consume sf; bits.S did not. math.S rev32 consumes rd/rn.
assert 'gen(state, sf);' in g and 'rd | (rn << 8)' in g
p.write_text(s)
log.write_text(json.dumps({'patch':'remove-four-obsolete-bits-definitions','upstream_sha256':hashlib.sha256(original.encode()).hexdigest(),'patched_sha256':hashlib.sha256(s.encode()).hexdigest(),'canonical_file':'math.S','removed':list(blocks),'runtime_tested':False},indent=2))
print('Applied pinned-source canonical gadget fix; no duplicate-symbol tolerance enabled')
