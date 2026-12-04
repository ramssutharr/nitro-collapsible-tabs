#!/usr/bin/env python3
"""Drive the installed release example through the shell's behaviours over adb.

Prints PASS or FAIL per behaviour and saves a screenshot per step. Run from
example/ after `bun run android --release`.
"""
import argparse
import os
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--serial', help='ADB serial when multiple devices are connected')
parser.add_argument('--out', default='android-checks', help='Directory for the screenshots')
options = parser.parse_args()

ADB = [os.environ.get('ADB', 'adb')] + (['-s', options.serial] if options.serial else [])
PKG = 'com.example.nitrocollapsibletabsdemo'
OUT = options.out
os.makedirs(OUT, exist_ok=True)
results = []


def adb(*args, binary=False):
    return subprocess.check_output([*ADB, *map(str, args)], text=not binary)


def nodes():
    for attempt in range(4):
        try:
            adb('shell', 'uiautomator', 'dump', '/data/local/tmp/d.xml')
            break
        except subprocess.CalledProcessError:
            time.sleep(1)
    tree = ET.fromstring(adb('shell', 'cat', '/data/local/tmp/d.xml').strip())
    found = {}
    for node in tree.iter('node'):
        text = node.get('text')
        if text:
            l, t, r, b = map(int, re.findall(r'\d+', node.attrib['bounds']))
            found.setdefault(text, []).append(((l + r) // 2, (t + b) // 2))
    return found


def where(label):
    hits = nodes().get(label)
    return hits[0] if hits else None


def snap(name):
    with open(os.path.join(OUT, name + '.png'), 'wb') as f:
        f.write(adb('exec-out', 'screencap', '-p', binary=True))


def check(name, ok, detail=''):
    results.append((name, ok, detail))
    print(('PASS ' if ok else 'FAIL ') + name + (f'  ({detail})' if detail else ''), flush=True)


def swipe(x1, y1, x2, y2, ms=300):
    adb('shell', 'input', 'swipe', x1, y1, x2, y2, ms)
    time.sleep(1.4)


def tap(pos):
    adb('shell', 'input', 'tap', *pos)
    time.sleep(1.2)


size = adb('shell', 'wm', 'size').splitlines()[-1]
W, H = map(int, re.search(r'(\d+)x(\d+)', size).groups())

adb('shell', 'am', 'force-stop', PKG)
adb('shell', 'am', 'start', '-n', f'{PKG}/.MainActivity')
time.sleep(3)
snap('a00-launch')
all_nodes = nodes()
expanded = all_nodes['Posts'][0][1]
check('first row visible under the tab bar', 'Post 1' in all_nodes, f'labels: {sorted(all_nodes)[:8]}')
check('Reels mounts lazily', 'Reel 1' not in all_nodes)

sub = all_nodes['Photographer and trail guide. Pull down to refresh.'][0]
pull = subprocess.Popen([*ADB, *map(str, ['shell', 'input', 'swipe', sub[0], sub[1] - 200, sub[0], sub[1] + 400, 1200])])
time.sleep(1.0)
snap('a00b-header-pull')
pull.wait()
time.sleep(2.5)
check('header pull refresh settles back', abs(where('Posts')[1] - expanded) <= 4, str(where('Posts')))

swipe(W // 2, int(H * 0.85), W // 2, int(H * 0.15), 250)
time.sleep(2.5)  # let the fling settle before measuring the pinned position
pinned = where('Posts')[1]
snap('a01-collapsed')
check('header collapses', expanded - pinned > 700, f'{expanded} -> {pinned}')
check('collapsed title shown', len(nodes().get('Maya Shah', [])) >= 1)

tap(where('Likes'))
snap('a02-short-tab')
check('short tab keeps header collapsed', abs(where('Posts')[1] - pinned) <= 4, str(where('Posts')))

swipe(int(W * 0.2), int(H * 0.6), int(W * 0.9), int(H * 0.6), 200)
snap('a03-swiped-to-photos')
check('swipe keeps header collapsed', abs(where('Posts')[1] - pinned) <= 4, str(where('Posts')))

tap(where('Photos'))
time.sleep(0.5)
snap('a04-tapped-active-tab')
check('active tab tap scrolls to top', abs(where('Posts')[1] - expanded) <= 4, str(where('Posts')))

sub = where('Photographer and trail guide. Pull down to refresh.')
swipe(sub[0], sub[1], sub[0], sub[1] - 500, 400)
snap('a05-header-drag')
check('header drag scrolls page', expanded - where('Posts')[1] > 300, str(where('Posts')))

swipe(W // 2, int(H * 0.5), W // 2, int(H * 0.95), 400)
time.sleep(0.6)
tap(where('Collapse'))
check('collapse()', abs(where('Posts')[1] - pinned) <= 4, str(where('Posts')))
tap(where('Photos'))  # active: back to top
tap(where('Jump to About'))
snap('a06-jump-to-about')
check('setIndex()', where('• Tap the active tab to scroll back to the top.') is not None)

tap(where('Mode: classic'))
tap(where('Tab bar: pinned'))
swipe(W // 2, int(H * 0.85), W // 2, int(H * 0.2), 300)
snap('a07-direction-unpinned')
check('unpinned tab bar scrolls away', where('About') is None or where('About')[1] < 0, str(where('About')))
swipe(W // 2, int(H * 0.5), W // 2, int(H * 0.6), 300)
snap('a08-direction-revealed')
check('direction mode reveals on up-scroll', where('About') is not None, str(where('About')))

failed = [r for r in results if not r[1]]
print(f'{len(results) - len(failed)}/{len(results)} passed')
sys.exit(1 if failed else 0)
