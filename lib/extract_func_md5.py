#!/usr/bin/env python3
"""从 C++ 源码中提取指定函数的完整函数体，输出其 MD5。

用法: extract_func_md5.py <file> <func_name>
函数定位: 找到 "func_name(" 首次出现，向前回溯到行首的函数签名，
          再按花括号配平找到函数体结束。忽略空白差异。"""
import sys, re, hashlib

def extract(src, name):
    m = re.search(r"\b" + re.escape(name) + r"\s*\(", src)
    if not m:
        return None
    start = m.start()
    brace = src.find("{", m.end())
    if brace < 0:
        return None
    depth = 0
    i = brace
    while i < len(src):
        c = src[i]
        if c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                break
        i += 1
    body = src[brace:i+1]
    # 归一化: 去掉所有空白，消除格式差异
    norm = re.sub(r"\s+", "", body)
    return hashlib.md5(norm.encode()).hexdigest()

def main():
    if len(sys.argv) != 3:
        sys.exit("usage: extract_func_md5.py <file> <func_name>")
    src = open(sys.argv[1], encoding="utf-8", errors="replace").read()
    h = extract(src, sys.argv[2])
    if not h:
        sys.exit("函数未找到: " + sys.argv[2])
    print(h)

if __name__ == "__main__":
    main()