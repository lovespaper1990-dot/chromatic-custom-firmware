"""Verify read-only inventory of physical and SD game snapshot layouts."""
from pathlib import Path
import hashlib
import json
import struct
import subprocess
import tempfile

root=Path(__file__).resolve().parents[2]
source=(root/'mcu/components/snapshot/snapshot.c').read_text()
first=source.index('typedef struct {\n    unsigned entries, files;')
functions=source[first:source.index('static void worker(',first)]
prefix='''#include "slot.h"
#include <dirent.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
'''
with tempfile.TemporaryDirectory() as directory:
    tmp=Path(directory)
    data=tmp/'SNAP'
    data.mkdir()
    for slot in range(1,4):
        for game in range(2):
            identity=bytes([0x1b,3,3,0xca,0x77,0x88,0x99,game])
            folder=data if slot==1 else data/f'SLOT{slot}'/identity[:4].hex().upper()
            folder.mkdir(parents=True,exist_ok=True)
            for generation in range(2):
                filename=folder/(identity[4:].hex().upper()+f'.S{generation}')
                filename.write_bytes(b'CSS\2'+identity+struct.pack('>I',generation+7)+b'payload')
    (data/'ignored.txt').write_text('test')
    (data/'12345678.S0').write_bytes(b'short')
    before={f.relative_to(data).as_posix():hashlib.sha256(f.read_bytes()).hexdigest() for f in data.rglob('*') if f.is_file()}
    c=tmp/'files.c'
    c.write_text(prefix + functions + '''
int main(int argc, char **argv) {
    if (argc == 2) return list_snapshot_files(argv[1]);
    if (argc == 3 && !strcmp(argv[2], "virtual")) return list_virtual_snapshot_files(argv[1]);
    return 9;
}
''')
    binary=tmp/'files'
    subprocess.run(['cc','-std=c11','-Wall','-Wextra','-Werror','-fsanitize=address,undefined','-I'+str(root/'mcu/components/snapshot'),str(c),'-o',str(binary)],check=True)
    out=subprocess.check_output([str(binary),str(data)],text=True)
    lines=[json.loads(s) for s in out.splitlines()]
    assert len(lines)==14,lines
    files=lines[:-1]
    assert lines[-1]['files']==13 and not lines[-1]['limited'] and lines[-1]['result']==0
    assert sum(f['css2_header'] for f in files)==12
    assert {f['identity'] for f in files if f['css2_header']}=={'1b0303ca77889900','1b0303ca77889901'}
    assert {f['generation'] for f in files if f['css2_header']}=={7,8}
    after={f.relative_to(data).as_posix():hashlib.sha256(f.read_bytes()).hexdigest() for f in data.rglob('*') if f.is_file()}
    assert before==after
    missing=tmp/'missing'
    empty=json.loads(subprocess.check_output([str(binary),str(missing)],text=True))
    assert empty['files']==0 and empty['result']==0 and not missing.exists()

    virtual = tmp / 'SNAPV'
    digests = [bytes(range(32)), bytes(reversed(range(32)))]
    for digest in digests:
        game = virtual / digest.hex().upper()
        game.mkdir(parents=True)
        for slot in range(1, 4):
            for generation in range(2):
                path = game / f'SLOT{slot}.S{generation}'
                path.write_bytes(b'CSS\3' + digest + struct.pack('>I', 0xfffffffe + generation) + b'data')
    damaged_game = virtual / ('23' * 32)
    damaged_game.mkdir()
    short = damaged_game / 'slot2.s0'
    short.write_bytes(b'short')
    mapped_digest = bytes([42] * 32)
    mapped_game = virtual / mapped_digest.hex().upper()
    mapped_game.mkdir()
    (mapped_game / 'SLOT3.S1').write_bytes(b'CSS\4' + mapped_digest + struct.pack('>I', 6) + bytes([0x1b, 3, 0, 0]))
    (virtual / ('A' * 64)).write_bytes(b'file instead of directory')
    (virtual / 'ignored.txt').write_text('notes')
    (virtual / digests[1].hex().upper() / 'SLOT4.S0').write_bytes(b'out of range')
    before = {p.relative_to(virtual): p.read_bytes() for p in virtual.rglob('*') if p.is_file()}
    found = subprocess.check_output([str(binary), str(virtual), 'virtual'], text=True)
    *files, summary = map(json.loads, found.splitlines())
    assert summary['scope'] == 'virtual' and summary['files'] == len(files) == 14
    assert summary['result'] == 0 and not summary['limited']
    assert {f['identity'] for f in files if f['css3_header']} == {digest.hex() for digest in digests}
    assert {f['generation'] for f in files if f['css3_header']} == {0xfffffffe, 0xffffffff}
    assert [f['path'] for f in files if not f['css3_header'] and not f['css4_header']] == [short.relative_to(virtual).as_posix()]
    [mapped] = [f for f in files if f['css4_header']]
    assert mapped['identity'] == mapped_digest.hex() and mapped['generation'] == 6
    assert mapped['cart_type'] == 0x1b and mapped['ram_code'] == 3
    assert before == {p.relative_to(virtual): p.read_bytes() for p in virtual.rglob('*') if p.is_file()}
    empty = json.loads(subprocess.check_output([str(binary), str(missing), 'virtual'], text=True))
    assert empty['scope'] == 'virtual' and empty['files'] == 0 and empty['result'] == 0 and not missing.exists()

    for game_index in range(22):
        digest = game_index.to_bytes(32, 'big')
        game = virtual / digest.hex()
        game.mkdir()
        for slot in range(1, 4):
            for generation in range(2):
                path = game / f'SLOT{slot}.S{generation}'
                path.write_bytes(b'CSS\3' + digest + struct.pack('>I', generation))
    found = subprocess.check_output([str(binary), str(virtual), 'virtual'], text=True)
    *files, summary = map(json.loads, found.splitlines())
    assert summary['result'] == 0 and summary['limited'] and summary['files'] == len(files) == 128
    print('PASS physical and virtual snapshot inventory: 3 slots, 2 identities, 2 generations, short header, missing root, unchanged files, bounded output; ASan/UBSan')
