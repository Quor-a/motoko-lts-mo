#!/bin/bash
# motoko LTS 交叉版用户空间 rootfs（全静态、无 libc、无外部依赖）
#   用法: bash mkrootfs-aarch64.sh [目标目录]
# 组成:
#   /usr/bin/*  —— mo2x cfs-aarch64 交叉编译的 29 个 Mo coreutils + mpkg + mosh
#                  （freestanding 静态 ELF，不依赖 bionic/glibc）
#   /bin -> usr/bin, /etc 骨架
#   root 默认 shell = /usr/bin/mosh（墨语言原生 shell）
# 实测: chroot + qemu-user binfmt 下跑 mosh 交互 / coreutils / mpkg 装包
# 依赖: bin/mo2x、aarch64-linux-gnu-gcc、qemu-aarch64-static（binfmt 已注册）
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"   # 仓库根
TARGET="${1:-$HERE/rootfs-aarch64}"
MO2X="$HERE/bin/mo2x"
CC=aarch64-linux-gnu-gcc

rm -rf "$TARGET"
mkdir -p "$TARGET"/{usr/bin,etc,tmp,var/lib/mpkg,proc,sys,dev,root,home}
ln -sf usr/bin "$TARGET/bin"
ln -sf busybox.static "$TARGET/usr/bin/sh"    # POSIX 入口：sh -> busybox(Alpine)，mosh 在 PATH 备选
ln -sf ../usr/bin "$TARGET/usr/bin" 2>/dev/null || true

echo "== 交叉编译 coreutils → $TARGET/usr/bin =="
ok=0
for f in "$HERE"/src/cmds/*.mo; do
  n="$(basename "$f" .mo)"
  "$MO2X" "$f" cfs-aarch64 > "$TARGET/usr/bin/$n.c"
  "$CC" -static -nostdlib -fno-builtin -O2 -o "$TARGET/usr/bin/$n" "$TARGET/usr/bin/$n.c" 2>/dev/null
  ok=$((ok+1))
done
echo "coreutils: $ok"

echo "== mpkg + mosh =="
"$MO2X" "$HERE/src/mpkg.mo" cfs-aarch64 > "$TARGET/usr/bin/mpkg.c"
"$CC" -static -nostdlib -fno-builtin -O2 -o "$TARGET/usr/bin/mpkg" "$TARGET/usr/bin/mpkg.c" 2>/dev/null
"$MO2X" "$HERE/src/mosh.mo" cfs-aarch64 > "$TARGET/usr/bin/mosh.c"
"$CC" -static -nostdlib -fno-builtin -O2 -o "$TARGET/usr/bin/mosh" "$TARGET/usr/bin/mosh.c" 2>/dev/null
# 清掉 .c 中间文件
find "$TARGET/usr/bin" -name '*.c' -delete

echo "motoko-aarch64 (dev snapshot)" > "$TARGET/etc/hostname"

# ---- 多发行版 shell 层 ----
#   a) Ubuntu bash 5.2 完整版（deb 解包 bash + 依赖库）
#   b) Alpine busybox-static（官方 apk，经 mpkg 真装进 rootfs）
#   c) Mo 组件保留在 /usr/bin（mpkg/mosh/Mo coreutils）
DEBDIR="${DEBDIR:-/tmp/arm64debs}"
mkdir -p "$TARGET/tmp"
for d in "$DEBDIR"/bash_*.deb "$DEBDIR"/libtinfo6_*.deb "$DEBDIR"/libc6_*.deb "$DEBDIR"/gcc-14-base_*.deb; do
  [ -f "$d" ] || continue
  if ar t "$d" | grep -q '^data\.tar\.zst$'; then
    ar p "$d" data.tar.zst | tar --zstd -xf - -C "$TARGET"
  else
    ar p "$d" data.tar.xz | tar -xJf - -C "$TARGET"
  fi
done
# /bin -> usr/bin 布局（必须在 busybox apk 安装前就位，否则装进 /bin 的文件会被重建删掉）
rm -rf "$TARGET/bin" "$TARGET/lib" "$TARGET/lib64" "$TARGET/sbin"
ln -sf usr/bin "$TARGET/bin"
ln -sf usr/lib "$TARGET/lib"
ln -sf usr/lib64 "$TARGET/lib64" 2>/dev/null || true
ln -sf usr/sbin "$TARGET/sbin"
BBAPK="${BBAPK:-/tmp/busybox-static-1.36.1-r31.apk}"
if [ -f "$BBAPK" ]; then
  cp "$BBAPK" "$TARGET/tmp/bb.apk"
  chroot "$TARGET" /usr/bin/mpkg install /tmp/bb.apk --root=/ 2>&1 | head -1
fi
BB="$(ls "$TARGET"/usr/bin/busybox "$TARGET"/usr/bin/busybox.static "$TARGET"/bin/busybox 2>/dev/null | head -1)"
[ -n "$BB" ] && ln -sf busybox "$TARGET/usr/bin/sh"
# shell 三选一：bash(Ubuntu) / sh(busybox Alpine) / mosh(Mo)
if [ -x "$TARGET/usr/bin/bash" ]; then ROOTSH=/bin/bash; else ROOTSH=/usr/bin/mosh; fi
[ -n "$BB" ] && [ -x "$TARGET/usr/bin/bash" ] && echo "shell 层: bash(Ubuntu) + sh(busybox/Alpine) + mosh(Mo) 就位"

cat > "$TARGET/etc/passwd" <<EOF
root:x:0:0:root:/root:$ROOTSH
EOF
cat > "$TARGET/etc/group" <<'EOF'
root:x:0:
EOF
printf 'nameserver 8.8.8.8\n' > "$TARGET/etc/resolv.conf"

echo "== chroot 实测（qemu binfmt 透明）=="
echo 'echo mosh_chroot_ok; uname; seq 1 3; pwd' | chroot "$TARGET" /usr/bin/mosh || {
  echo "chroot 失败（binfmt 未注册？）" >&2
  exit 1
}
echo "== 交叉 rootfs 完成: $TARGET =="
