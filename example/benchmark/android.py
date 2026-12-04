#!/usr/bin/env python3
"""Verify the installed release demo and print gfxinfo for the scroll workload."""

import argparse
import os
import re
import subprocess
import time
import xml.etree.ElementTree as ET

PACKAGE = 'com.example.nitrocollapsibletabsdemo'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--serial', help='ADB serial when multiple devices are connected')
    parser.add_argument('--cycles', type=int, default=5)
    options = parser.parse_args()
    if options.cycles < 1:
        parser.error('--cycles must be at least one')

    command = [os.environ.get('ADB', 'adb')]
    if options.serial:
        command += ['-s', options.serial]

    def adb(*args):
        return subprocess.check_output([*command, *map(str, args)], text=True)

    def location(label):
        dump = '/data/local/tmp/nitro-collapsible-tabs-benchmark.xml'
        adb('shell', 'uiautomator', 'dump', dump)
        tree = ET.fromstring(adb('shell', 'cat', dump).strip())
        for node in tree.iter('node'):
            if node.get('text') == label:
                left, top, right, bottom = map(int, re.findall(r'\d+', node.attrib['bounds']))
                return (left + right) // 2, (top + bottom) // 2
        return None

    def swipe(start, end):
        adb('shell', 'input', 'swipe', width // 2, int(height * start), width // 2, int(height * end), 400)
        time.sleep(0.35)

    def tap(position):
        adb('shell', 'input', 'tap', *position)
        time.sleep(0.2)

    assert 'package:' in adb('shell', 'pm', 'path', PACKAGE), 'Install the release example first.'
    size = adb('shell', 'wm', 'size').splitlines()[-1]
    width, height = map(int, re.search(r'(\d+)x(\d+)', size).groups())
    adb('shell', 'am', 'force-stop', PACKAGE)
    adb('shell', 'monkey', '-p', PACKAGE, '-c', 'android.intent.category.LAUNCHER', 1)
    time.sleep(2)

    expanded = location('Posts')
    assert expanded and location('Maya Shah'), 'The example did not show the expanded profile.'
    swipe(0.75, 0.38)
    posts = location('Posts')
    likes = location('Likes')
    assert posts and likes and expanded[1] - posts[1] > height * 0.1, 'The bar did not pin.'
    tap(likes)
    assert location('Likes 1'), 'Tapping Likes did not show its scene.'
    assert abs(location('Likes')[1] - likes[1]) <= 3, 'Switching to Likes moved the pinned bar.'
    tap(posts)
    assert abs(location('Posts')[1] - posts[1]) <= 3, 'Switching to Posts moved the pinned bar.'
    swipe(0.36, 0.85)
    assert abs(location('Posts')[1] - expanded[1]) <= 3, 'The header did not expand.'

    adb('shell', 'dumpsys', 'gfxinfo', PACKAGE, 'reset')
    for _ in range(options.cycles):
        swipe(0.75, 0.38)
        tap(likes)
        tap(posts)
        swipe(0.36, 0.85)
    summary = adb('shell', 'dumpsys', 'gfxinfo', PACKAGE)
    stats = adb('shell', 'dumpsys', 'gfxinfo', PACKAGE, 'framestats')
    assert re.search(r'Total frames rendered: [1-9]\d*', summary), 'No rendered frames were captured.'
    print(f'Profile collapse, pinning and tab selection verified. Measured {options.cycles} cycles.')
    print(stats)


if __name__ == '__main__':
    main()
