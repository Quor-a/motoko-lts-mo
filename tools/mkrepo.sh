#!/bin/bash
# mkrepo.sh —— motoko LTS Mo 原生源构建工具（宿主机侧，bash 实现源构建）
# 用法: mkrepo.sh <repo-dir>
# 扫描目录下 *.mo *.deb *.apk，生成 TSV 索引 Packages:
#   name<TAB>version<TAB>size<TAB>sha256<TAB>filename
set -euo pipefail
cd "$1"
: > Packages
for f in *.mo; do
  [ -e "$f" ] || continue
  ctrl=$(tar -xOf "$f" control 2>/dev/null || tar -xOf "$f" ./control 2>/dev/null || true)
  name=$(echo "$ctrl" | awk -F': ' '/^Package:/{print $2; exit}')
  ver=$(echo "$ctrl" | awk -F': ' '/^Version:/{print $2; exit}')
  [ -n "$name" ] || { echo "skip $f (no control/Package)" >&2; continue; }
  [ -n "$ver" ] || ver="0"
  printf '%s\t%s\t%s\t%s\t%s\n' "$name" "$ver" "$(stat -c%s "$f")" "$(sha256sum "$f" | cut -d' ' -f1)" "$f" >> Packages
done
for f in *.deb; do
  [ -e "$f" ] || continue
  name=$(dpkg-deb -f "$f" Package 2>/dev/null || basename "$f" .deb)
  ver=$(dpkg-deb -f "$f" Version 2>/dev/null || echo 0)
  printf '%s\t%s\t%s\t%s\t%s\n' "$name" "$ver" "$(stat -c%s "$f")" "$(sha256sum "$f" | cut -d' ' -f1)" "$f" >> Packages
done
for f in *.apk; do
  [ -e "$f" ] || continue
  name=$(tar -xOf "$f" .PKGINFO 2>/dev/null | awk -F' = ' '/^pkgname =/{print $2; exit}')
  ver=$(tar -xOf "$f" .PKGINFO 2>/dev/null | awk -F' = ' '/^pkgver =/{print $2; exit}')
  [ -n "$name" ] || name=$(basename "$f" .apk)
  [ -n "$ver" ] || ver="0"
  printf '%s\t%s\t%s\t%s\t%s\n' "$name" "$ver" "$(stat -c%s "$f")" "$(sha256sum "$f" | cut -d' ' -f1)" "$f" >> Packages
done
echo "Packages:"; cat Packages
