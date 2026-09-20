#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# ArkTS 结构体检查（无需 DevEco / tsc）
#
# 为什么需要：本仓库的鸿蒙工程无法在本机编译（缺 DevEco / hvigor / API 12 SDK），
# 修改 .ets 后没有编译反馈。本脚本用一个小状态机词法器跳过注释、字符串与模板字符串，
# 再统计 {} () [] 是否平衡、是否存在未闭合构造，作为「语法结构正确」的廉价证据。
#
# 用法：python tool/check_arkts_structure.py   （0 = 全部通过，1 = 有结构问题）
import io
import os
import sys


def scan(src):
    i = 0
    n = len(src)
    depth = {'{': 0, '(': 0, '[': 0}
    stack = []
    state = 'code'
    unterminated = []
    while i < n:
        c = src[i]
        nxt = src[i + 1] if i + 1 < n else ''
        if state == 'code':
            if c == '/' and nxt == '/':
                state = 'line_comment'
                i += 2
                continue
            if c == '/' and nxt == '*':
                state = 'block_comment'
                i += 2
                continue
            if c == "'":
                state = 'squote'
                i += 1
                continue
            if c == '"':
                state = 'dquote'
                i += 1
                continue
            if c == '`':
                state = 'template'
                i += 1
                continue
            if c in '{([':
                depth[c] += 1
                stack.append((c, i))
            elif c in '})]':
                opener = {'}': '{', ')': '(', ']': '['}[c]
                depth[opener] -= 1
                if stack and stack[-1][0] == opener:
                    stack.pop()
                elif not stack:
                    unterminated.append('extra %s at %d' % (c, i))
                else:
                    unterminated.append('mismatch %s at %d' % (c, i))
        elif state == 'line_comment':
            if c == '\n':
                state = 'code'
        elif state == 'block_comment':
            if c == '*' and nxt == '/':
                state = 'code'
                i += 2
                continue
        elif state in ('squote', 'dquote'):
            if c == '\\':
                i += 2
                continue
            if (state == 'squote' and c == "'") or (state == 'dquote' and c == '"'):
                state = 'code'
            elif c == '\n':
                unterminated.append('%s string spans a line at %d' % (state, i))
                state = 'code'
        elif state == 'template':
            if c == '\\':
                i += 2
                continue
            if c == '`':
                state = 'code'
        i += 1
    if state != 'code':
        unterminated.append('file ends inside %s' % state)
    return depth, unterminated, len(stack)


import os.path
HARMONYOS = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'harmonyos', 'entry', 'src')
roots = [os.path.join(HARMONYOS, 'main', 'ets'), os.path.join(HARMONYOS, 'ohosTest')]
files = []
for root in roots:
    for r, _d, fs in os.walk(root):
        for f in fs:
            if f.endswith('.ets') or f.endswith('.ts'):
                files.append(os.path.join(r, f))

bad = 0
for f in sorted(files):
    src = io.open(f, encoding='utf-8').read()
    depth, problems, open_stack = scan(src)
    name = f.replace('D:/StyleMe/harmonyos/entry/src/', '')
    ok = all(v == 0 for v in depth.values()) and not problems and open_stack == 0
    flag = 'OK  ' if ok else 'FAIL'
    if not ok:
        bad += 1
    print('%s %-58s brace=%+d paren=%+d bracket=%+d stack=%d %s'
          % (flag, name[:58], depth['{'], depth['('], depth['['], open_stack,
             ('| ' + '; '.join(problems[:2])) if problems else ''))

print()
print('%d files checked, %d with structural problems' % (len(files), bad))
sys.exit(1 if bad else 0)
