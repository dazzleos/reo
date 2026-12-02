#!/usr/bin/env python3
"""Checks reo-speech against the reo command line: run after `zig build`,
from the top directory."""
import os, socket, subprocess, tempfile, time

def run(dir):
    ref = {}
    for name, args, text in (('en', [], 'Hello world.'), ('es', ['--language', 'es', '--dictionary', 'data/es_dict'], 'Hola mundo.')):
        path = os.path.join(dir, name + '.pcm')
        subprocess.run(['zig-out/bin/reo', *args, '--raw', text, path], check=True)
        ref[name] = open(path, 'rb').read()

    sock = os.path.join(dir, 'sock')
    service = subprocess.Popen(['zig-out/bin/reo-speech', sock, 'data'])
    try:
        while not os.path.exists(sock):
            time.sleep(0.01)
        def connect():
            s = socket.socket(socket.AF_UNIX)
            s.connect(sock)
            return s, s.makefile('rb')
        def audio(f):
            """The samples up to the next "done"."""
            data = b''
            while (line := f.readline()) != b'done\n':
                assert line.startswith(b'audio '), line
                data += f.read(2 * int(line[6:]))
            return data

        a, fa = connect()
        a.sendall(b'say Hello world.\n')
        assert audio(fa) == ref['en'], 'say'

        # a new "say" stops the last, which still ends with "done"
        a.sendall(b'say This sentence is stopped part of the way through.\n')
        line = fa.readline()
        fa.read(2 * int(line[6:]))
        a.sendall(b'say Hello world.\n')
        audio(fa)
        assert audio(fa) == ref['en'], 'say after stopping'

        a.sendall(b'language klingon\n')
        assert fa.readline() == b'unavailable\n'

        # two new clients at once, in different languages (a speaker keeps a
        # little state from one text to the next, as eSpeak NG does)
        a, fa = connect()
        b, fb = connect()
        b.sendall(b'language es\n')
        assert fb.readline() == b'ok\n'
        a.sendall(b'say Hello world.\n')
        b.sendall(b'say Hola mundo.\n')
        got = {fa: b'', fb: b''}
        busy = [fa, fb]
        while busy:
            for f in list(busy):
                line = f.readline()
                if line == b'done\n':
                    busy.remove(f)
                else:
                    got[f] += f.read(2 * int(line[6:]))
        assert got[fa] == ref['en'] and got[fb] == ref['es'], 'two clients'
    finally:
        service.kill()
    print('reo-speech: ok')

# Unix socket paths are short: use a short directory.
with tempfile.TemporaryDirectory(dir='/tmp') as dir:
    run(dir)
