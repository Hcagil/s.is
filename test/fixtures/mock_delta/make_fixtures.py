#!/usr/bin/env python3
import sys
import os
import hashlib
import json
import zipfile
import tempfile
import shutil
from pathlib import Path

def full_zip(files: dict, out: Path):
    with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED) as zf:
        for name in sorted(files):
            zi = zipfile.ZipInfo(name, date_time=(2020, 1, 1, 0, 0, 0))
            zi.compress_type = zipfile.ZIP_DEFLATED
            zi.external_attr = 0o100644 << 16
            zf.writestr(zi, files[name])

def fake_bytes(seed, n):
    out = bytearray()
    k = 0
    while len(out) < n:
        out += hashlib.sha256(f'{seed}-{k}'.encode()).digest()
        k += 1
    return bytes(out[:n])


def write_zip(out: Path, members: list):
    with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED) as zf:
        for name, data in members:
            zi = zipfile.ZipInfo(name, date_time=(2020, 1, 1, 0, 0, 0))
            zi.compress_type = zipfile.ZIP_DEFLATED
            zi.external_attr = 0o100644 << 16
            zf.writestr(zi, data)

def main():
    if len(sys.argv) != 3:
        print("Usage: python3 -I make_fixtures.py <tool_scripts_dir> <out_dir>")
        sys.exit(1)

    tool_scripts_dir = Path(sys.argv[1]).resolve()
    out_dir = Path(sys.argv[2]).resolve()
    sys.path.insert(0, str(tool_scripts_dir))
    import mock_delta as md

    PREV = {
        'index.html': b'<!doctype html><html><head><base href="/__sis_preview__/"></head><body>v1</body></html>',
        'flutter_bootstrap.js': b'// boot v1',
        'flutter.js': b'// flutter',
        'main.dart.js': b'// main v1 ' + b'x'*2000,
        'assets/data.json': b'{"k":1}',
        'gone.js': b'// removed in v2',
    }
    NEW = {
        'index.html': PREV['index.html'],
        'flutter_bootstrap.js': PREV['flutter_bootstrap.js'],
        'flutter.js': PREV['flutter.js'],
        'main.dart.js': b'// main v2 ' + b'y'*3000,
        'assets/data.json': PREV['assets/data.json'],
        'new.js': b'// added in v2',
    }

    with tempfile.TemporaryDirectory() as tmpdir:
        tmp = Path(tmpdir)
        prev_dir = tmp / 'prev'
        new_dir = tmp / 'new'
        prev_dir.mkdir()
        new_dir.mkdir()

        def write_files(base, files):
            for name, data in files.items():
                path = base / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(data)

        write_files(prev_dir, PREV)
        write_files(new_dir, NEW)

        prev_files = {name: (prev_dir / name).read_bytes() for name in PREV}
        new_files = {name: (new_dir / name).read_bytes() for name in NEW}
        prev_paths = {n: str(prev_dir / n) for n in PREV}
        new_paths = {n: str(new_dir / n) for n in NEW}

        out_dir.mkdir(parents=True, exist_ok=True)

        prev_full_zip = out_dir / 'prev_full.zip'
        full_zip(prev_files, prev_full_zip)
        print(prev_full_zip)

        new_full_zip = out_dir / 'new_full.zip'
        full_zip(new_files, new_full_zip)
        print(new_full_zip)

        pe = md.file_entries(prev_paths)
        ne = md.file_entries(new_paths)
        names = md.changed_names(pe, ne)

        delta_zip = out_dir / 'delta.zip'
        md.pack_delta(new_paths, ne, names, str(delta_zip))
        print(delta_zip)

        # Tampered deltas
        t_extra_zip = out_dir / 't_extra.zip'
        members = [(n, new_files[n]) for n in names]
        members.append(('extra.js', b'// not listed'))
        members.append((md.DELTA_MANIFEST, md.manifest_bytes(ne)))
        write_zip(t_extra_zip, members)
        print(t_extra_zip)

        t_size_zip = out_dir / 't_size.zip'
        members = [(n, new_files[n]) for n in names]
        # modify main.dart.js size
        main_name = 'main.dart.js'
        new_main = new_files[main_name] + b'z'
        members = [(n, new_main if n == main_name else new_files[n]) for n in names]
        members.append((md.DELTA_MANIFEST, md.manifest_bytes(ne)))
        write_zip(t_size_zip, members)
        print(t_size_zip)

        t_hash_zip = out_dir / 't_hash.zip'
        members = [(n, new_files[n]) for n in names]
        # modify last byte of main.dart.js
        main_bytes = bytearray(new_files[main_name])
        main_bytes[-1] = ord('q')
        members = [(n, bytes(main_bytes) if n == main_name else new_files[n]) for n in names]
        members.append((md.DELTA_MANIFEST, md.manifest_bytes(ne)))
        write_zip(t_hash_zip, members)
        print(t_hash_zip)

        t_missing_zip = out_dir / 't_missing.zip'
        members = [(n, new_files[n]) for n in names if n != 'new.js']
        members.append((md.DELTA_MANIFEST, md.manifest_bytes(ne)))
        write_zip(t_missing_zip, members)
        print(t_missing_zip)

        t_noncanon_zip = out_dir / 't_noncanon.zip'
        manifest_bytes = md.manifest_bytes(ne)
        noncanon = json.dumps(json.loads(manifest_bytes.decode()), indent=1).encode()
        members = [(n, new_files[n]) for n in names]
        members.append((md.DELTA_MANIFEST, noncanon))
        write_zip(t_noncanon_zip, members)
        print(t_noncanon_zip)

        # BIG set
        BIG = NEW.copy()
        BIG['big.js'] = b'\0' * (12*1024*1024 + 1)
        big_dir = tmp / 'big'
        write_files(big_dir, BIG)
        big_files = dict(BIG)
        be = md.file_entries({n: str(big_dir / n) for n in BIG})
        big_names = md.changed_names(pe, be)
        big_members = [(n, big_files[n]) for n in big_names]
        big_members.append((md.DELTA_MANIFEST, md.manifest_bytes(be)))
        t_big_zip = out_dir / 't_big.zip'
        write_zip(t_big_zip, big_members)
        print(t_big_zip)

        # BIG set
        BIGS = {f'big{i}.js': fake_bytes(f'big{i}', 11 * 1024 * 1024) for i in (1, 2)}
        LPREV = dict(PREV); LPREV.update(BIGS)
        LNEW = dict(NEW); LNEW.update(BIGS)
        LNEW['big3.js'] = fake_bytes('big3', 4 * 1024 * 1024)
        lprev_dir = tmp / 'lprev'; lnew_dir = tmp / 'lnew'
        write_files(lprev_dir, LPREV); write_files(lnew_dir, LNEW)
        lpe = md.file_entries({n: str(lprev_dir / n) for n in LPREV})
        lne = md.file_entries({n: str(lnew_dir / n) for n in LNEW})
        lnames = md.changed_names(lpe, lne)
        md.pack_delta({n: str(lnew_dir / n) for n in LNEW}, lne, lnames, str(out_dir / 'large_delta.zip'))
        print(out_dir / 'large_delta.zip')

        meta = {
            "base": md.manifest_digest(pe),
            "new_digest": md.manifest_digest(ne),
            "changed": names,
            "new_names": sorted(NEW.keys()),
            "large_base": md.manifest_digest(lpe),
            "large_changed": lnames,
        }
        meta_path = out_dir / 'meta.json'
        with meta_path.open('w', encoding='utf-8') as f:
            json.dump(meta, f, indent=1, sort_keys=True)
        print(meta_path)

if __name__ == "__main__":
    main()
