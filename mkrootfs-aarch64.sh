#!/bin/bash
# motoko LTS 多发行版架构 rootfs（aarch64 交叉版）
#   用法: bash mkrootfs-aarch64.sh [目标目录]
# 架构定位：motoko LTS 是多发行版技术架构——
#   1. Ubuntu 24.04 完整用户态命令集（coreutils/util-linux/procps/grep/sed/
#      tar/gzip/findutils/mawk/dash/bash 等 deb 解包）装 /usr/bin —— 默认 PATH
#   2. Alpine busybox-static（官方 apk，经 mpkg 真装）提供 applet 集
#   3. Mo 自研组件（29 coreutils + mpkg + mosh shell 语言）独立装 /opt/motoko/bin
#      —— 与 Ubuntu 共存不覆盖，PATH 追加 opt-in
#   4. root 默认 shell = /bin/bash（Ubuntu 完整版）；/bin/sh -> busybox（Alpine）；
#      mosh（Mo shell 语言）并行可登录
# 实测: chroot + qemu-user binfmt 下跑 bash / busybox / mosh / mpkg 装包
# 依赖: bin/mo2x、aarch64-linux-gnu-gcc、qemu-aarch64-static（binfmt 已注册）、
#       $DEBDIR 下 Ubuntu arm64 debs、$BBAPK busybox apk
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"   # 仓库根
TARGET="${1:-$HERE/rootfs-aarch64}"
MO2X="$HERE/bin/mo2x"
CC=aarch64-linux-gnu-gcc
DEBDIR="${DEBDIR:-/tmp/arm64debs}"
BBAPK="${BBAPK:-/tmp/busybox-static-1.36.1-r31.apk}"

rm -rf "$TARGET"
mkdir -p "$TARGET"/{usr/bin,etc,tmp,var/lib/mpkg,proc,sys,dev,root,home,opt/motoko/bin,var/log/svc,run/svc}
ln -sf usr/bin "$TARGET/bin"

echo "== 交叉编译 Mo coreutils + mpkg + mosh → $TARGET/opt/motoko/bin =="
ok=0
for f in "$HERE"/src/cmds/*.mo "$HERE"/src/mpkg.mo "$HERE"/src/mosh.mo; do
  n="$(basename "$f" .mo)"
  "$MO2X" "$f" cfs-aarch64 > "$TARGET/opt/motoko/bin/$n.c"
  "$CC" -static -nostdlib -fno-builtin -O2 -o "$TARGET/opt/motoko/bin/$n" "$TARGET/opt/motoko/bin/$n.c" 2>/dev/null
  ok=$((ok+1))
done
find "$TARGET/opt/motoko/bin" -name '*.c' -delete
# Mo 组件双处同步（第六轮铁律：/opt/motoko/bin 与 /usr/bin 一致；r15 修
# "重建后 usr/bin 缺组件需手动补齐"）
for b in "$TARGET"/opt/motoko/bin/*; do
  [ -f "$b" ] && cp "$b" "$TARGET/usr/bin/"
done
echo "Mo 组件: $ok"

# hashsum 一源双名
for alias in sha256sum md5sum; do
  [ -f "$TARGET/opt/motoko/bin/hashsum" ] && cp "$TARGET/opt/motoko/bin/hashsum" "$TARGET/opt/motoko/bin/$alias"
done

# /bin -> usr/bin 布局（必须在 busybox apk 安装前就位，否则装进 /bin 的文件会被重建删掉）
rm -rf "$TARGET/lib" "$TARGET/lib64" "$TARGET/sbin"
ln -sf usr/lib "$TARGET/lib"
ln -sf usr/lib64 "$TARGET/lib64" 2>/dev/null || true
ln -sf usr/sbin "$TARGET/sbin"

echo "== Ubuntu 24.04 完整命令集（deb 解包）=="
n=0
# 解包 DEBDIR 下全部 deb（主包 + 依赖库自动跟齐）
n=0
for d in "$DEBDIR"/*.deb; do
  [ -f "$d" ] || continue
  if ar t "$d" | grep -q '^data\.tar\.zst$'; then
    ar p "$d" data.tar.zst | tar --zstd -xf - -C "$TARGET"
  else
    ar p "$d" data.tar.xz | tar -xJf - -C "$TARGET"
  fi
  n=$((n+1))
done
echo "Ubuntu debs 解包: $n"

echo "== Alpine busybox-static（mpkg 真装 apk）=="
cp "$BBAPK" "$TARGET/tmp/bb.apk"
chroot "$TARGET" /opt/motoko/bin/mpkg install /tmp/bb.apk --root=/ 2>&1 | head -1 || true
# 全部解包后强制 usr-merge（deb/apk 内嵌 ./bin 实目录会覆盖符号链接）
rm -rf "$TARGET/bin" "$TARGET/lib" "$TARGET/lib64" "$TARGET/sbin"
ln -sf usr/bin "$TARGET/bin"
ln -sf usr/lib "$TARGET/lib"
ln -sf usr/lib64 "$TARGET/lib64" 2>/dev/null || true
ln -sf usr/sbin "$TARGET/sbin"
# /proc 由使用者挂载（chroot 实测需 mount -t proc proc $TARGET/proc）
BB="$( { ls "$TARGET"/usr/bin/busybox "$TARGET"/usr/bin/busybox.static "$TARGET"/bin/busybox 2>/dev/null | head -1; } || true )"
[ -n "$BB" ] && ln -sf "$(basename "$BB")" "$TARGET/usr/bin/sh"

# shell 层就位判定 + root shell
ROOTSH=/usr/bin/mosh
[ -x "$TARGET/usr/bin/bash" ] && ROOTSH=/bin/bash
[ -n "$BB" ] && [ -x "$TARGET/usr/bin/bash" ] && echo "shell 层: bash(Ubuntu) + sh(busybox/Alpine) + mosh(Mo, /opt) 就位"

cat > "$TARGET/etc/passwd" <<EOF
root:x:0:0:root:/root:$ROOTSH
user:x:1000:1000:user:/home/user:$ROOTSH
EOF
cat > "$TARGET/etc/group" <<'EOF'
root:x:0:
user:x:1000:
EOF
printf 'nameserver 8.8.8.8\n' > "$TARGET/etc/resolv.conf"
# PATH：/usr/bin(Ubuntu) 优先，Mo 工具 opt-in
cat > "$TARGET/etc/profile" <<'EOF'
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/opt/motoko/bin
EOF

echo "== 可启动/init 体系（安卓裸机/真 Linux 启动必需）=="
# motoko LTS os-release
cat > "$TARGET/etc/os-release" <<'EOF'
NAME="motoko LTS"
VERSION="1.0 (mo)"
ID=motoko
PRETTY_NAME="motoko LTS 1.0 (Mo 原生 + 多发行版 shell)"
EOF
# 目录骨架补全
mkdir -p "$TARGET/run" "$TARGET/etc/init.d" "$TARGET/dev" "$TARGET/mnt" "$TARGET/sdcard"
# 设备节点（devtmpfs 挂载前的兜底；init 脚本会优先挂 devtmpfs）
mknod -m 666 "$TARGET/dev/null"    c 1 3 2>/dev/null || true
mknod -m 666 "$TARGET/dev/zero"    c 1 5 2>/dev/null || true
mknod -m 622 "$TARGET/dev/console" c 5 1 2>/dev/null || true
mknod -m 666 "$TARGET/dev/tty"     c 5 0 2>/dev/null || true
# PID 1：busybox init（Alpine busybox 已在 /usr/bin/busybox）
[ -f "$TARGET/usr/bin/busybox" ] && ln -sf ../usr/bin/busybox "$TARGET/sbin/init"
# busybox 实用 applet 入口（init/mdev/sh 已覆盖的只补缺）
for a in mdev mount umount ps kill halt poweroff reboot sync cat ls mkdir; do
  [ -e "$TARGET/usr/bin/$a" ] || [ -e "$TARGET/bin/$a" ] || ln -sf busybox "$TARGET/usr/bin/$a"
done
cat > "$TARGET/etc/inittab" <<'EOF'
::sysinit:/etc/init.d/rcS
::respawn:/bin/sh
::ctrlaltdel:/sbin/reboot
EOF
cat > "$TARGET/etc/init.d/rcS" <<'EOF'
#!/bin/sh
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev 2>/dev/null || mdev -s
mkdir -p /dev/pts
mount -t devpts devpts /dev/pts 2>/dev/null
mkdir -p /tmp /run /run/svc /var/log/svc /var/log
echo "motoko LTS: starting services (svcctl)"
/opt/motoko/bin/svcctl boot
/opt/motoko/bin/svcctl daemon &
echo "motoko LTS: rcS done"
EOF
chmod +x "$TARGET/etc/init.d/rcS"

# svcctl 服务声明（第七轮：服务管理+系统底座）
mkdir -p "$TARGET/etc/svc"
cat > "$TARGET/etc/svc/syslog.conf" <<'EOF'
# 系统日志守护（RFC3164 UDP 514 -> /var/log/messages）
exec: /opt/motoko/bin/mosyslogd
order: 1
EOF
cat > "$TARGET/etc/svc/net.conf" <<'EOF'
# 示例服务（演示依赖拓扑与 respawn；按需增删 .conf）
exec: /opt/motoko/bin/svc-demo net
after: syslog
respawn: 1
EOF
cat > "$TARGET/etc/fstab" <<'EOF'
proc    /proc   proc    defaults        0 0
sysfs   /sys    sysfs   defaults        0 0
devtmpfs /dev   devtmpfs defaults        0 0
EOF
echo "init 体系: busybox init + inittab + rcS + fstab + os-release 就位"

echo "== chroot 实测（qemu binfmt 透明）=="
printf 'echo bash_ok; bash --version | head -1; ls --version | head -1; seq 1 3\nexit\n' | chroot "$TARGET" /bin/bash || {
  echo "chroot 失败（binfmt 未注册？）" >&2
  exit 1
}
printf 'echo busybox_ok\nexit\n' | chroot "$TARGET" /usr/bin/sh
printf 'X=mosh\nif true; then echo mosh_ok_$X; fi\nexit\n' | chroot "$TARGET" /opt/motoko/bin/mosh
echo "== 交叉 rootfs 完成: $TARGET =="
