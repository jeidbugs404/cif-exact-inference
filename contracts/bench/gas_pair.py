#!/usr/bin/env python3
"""Derive the trace-pair figures Section 4.4 states, from the two gas receipts beside this file.

Reads GAS-RECEIPT-QVM2.txt (the 7,135-step trace) and GAS-RECEIPT-QVM2-LARGE.txt (the 2,099,813-step trace), takes
each receipt's lie-at-the-last-write summary, and writes GAS-TRACE-PAIR.txt with the two summaries and the ratios
the paper rounds to whole or tenths of a percent. Refuses if the arithmetic does not reproduce a printed figure, so
the file cannot drift from the receipts.

usage: gas_pair.py [--check]   (--check compares the file on disk with the derived text; exit 1 on any difference)
"""
import pathlib
import re
import sys

HERE = pathlib.Path(__file__).resolve().parent
SRC = {'small': 'GAS-RECEIPT-QVM2.txt', 'large': 'GAS-RECEIPT-QVM2-LARGE.txt'}
OUT = 'GAS-TRACE-PAIR.txt'


def block(path):
    """The first lie-at-the-last-write summary block: its steps, rounds, total gas and largest transaction."""
    text = pathlib.Path(path).read_text()
    lines = text.splitlines()
    start = next(i for i, l in enumerate(lines) if 'lying receipt, honest challenger: steps ' in l)
    steps = int(re.search(r'steps (\d+)', lines[start]).group(1))
    rounds = gas = None
    largest = None
    for l in lines[start + 1:start + 30]:
        m = re.search(r'rounds (\d+)', l)
        if m and rounds is None:
            rounds = int(m.group(1))
        m = re.search(r'gas, all transactions (\d+)', l)
        if m and gas is None:
            gas = int(m.group(1))
        m = re.search(r'largest single transaction (\d+)', l)
        if m and largest is None:
            largest = int(m.group(1))
            break
    assert rounds is not None and gas is not None and largest is not None, path
    return steps, rounds, gas, largest


def main():
    s = block(HERE / SRC['small'])
    g = block(HERE / SRC['large'])
    longer = g[0] // s[0]
    gas_pct = round((g[2] / s[2] - 1) * 100)
    big_pct = round((g[3] / s[3] - 1) * 100, 1)
    share = round(789379 / (2 ** 24) * 100, 1)
    assert s[0] == 7135 and g[0] == 2099813, (s, g)
    assert longer == 294, longer
    assert gas_pct == 51, gas_pct
    assert big_pct == 1.9, big_pct
    assert share == 4.7, share
    text = (
        '# derived from %s and %s by bench/gas_pair.py; the receipts carry the file pins\n'
        '# steps %d rounds %d gas %d largest %d (%s, a lie at the last write)\n'
        '# steps %d rounds %d gas %d largest %d (%s, the same case)\n'
        'From %d steps to %d, %d times longer, the dispute costs %d%% more and its largest transaction %.1f%% more.\n'
        'The largest dispute transaction measured, 789379 gas, is %.1f%% of the 2^24 gas Ethereum allows one '
        'transaction.\n'
        % (SRC['small'], SRC['large'], s[0], s[1], s[2], s[3], SRC['small'],
           g[0], g[1], g[2], g[3], SRC['large'], s[0], g[0], longer, gas_pct, big_pct, share))
    out = HERE / OUT
    if '--check' in sys.argv:
        have = out.read_text() if out.exists() else ''
        if have != text:
            print('DIFFERS %s' % out)
            return 1
        print('MATCHES %s (%d bytes)' % (out, len(text)))
        return 0
    out.write_text(text)
    print('wrote %s (%d bytes): %d -> %d steps, %d%% more gas, %.1f%% larger transaction'
          % (out, len(text), s[0], g[0], gas_pct, big_pct))
    return 0


if __name__ == '__main__':
    sys.exit(main())
