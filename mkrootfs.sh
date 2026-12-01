#!/bin/bash
# motoko LTS rootfs 组装脚本（真实现：产物可直接 chroot 使用）
#   用法: bash mkrootfs.sh [目标目录]
# 组成:
#   /usr/bin/*.elf   —— 29 个 Mo 原生 coreutils + mpkg（墨语言写，moc 编译，无 libc）
#   /bin/bash,/bin/sh —— 借 Ubuntu 的 bash + 链接的动态库（用户明确允许 shell/bash 用 Ubuntu 的）
#   /lib             —— bash 所需动态库
#   /etc,/tmp,/var,/proc,/sys,/dev 标准目录骨架
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"   # 仓库根
TARGET="${1:-$HERE/rootfs}"
CC="${MOC:-$HERE/bin/moc}"

rm -rf "$TARGET"
mkdir -p "$TARGET"/{usr/bin,bin,lib,etc,tmp,var/lib/mpkg,proc,sys,dev,root,home}

# 1) Mo 原生 coreutils —— 逐个编译，失败即中止（不造假实现）
echo "== 编译 Mo coreutils =="
ok=0
for f in "$HERE"/src/cmds/*.mo; do
  n="$(basename "$f" .mo)"
  "$CC" "$f" "$TARGET/usr/bin/$n" > /dev/null
  ok=$((ok+1))
done
echo "coreutils: $ok 个编译完成"

# hashsum 一源双名（argv[0] 自判 md5/sha256）
for alias in sha256sum md5sum; do
  [ -f "$TARGET/usr/bin/hashsum" ] && cp "$TARGET/usr/bin/hashsum" "$TARGET/usr/bin/$alias"
done

# 2) mpkg 包管理器 + mosh（Mo 原生 shell，root 默认 shell）
echo "== 编译 mpkg / mosh =="
B="$HERE/src"
"$CC" "$B/mpkg.mo" "$TARGET/usr/bin/mpkg" > /dev/null
"$CC" "$HERE/src/mosh.mo" "$TARGET/usr/bin/mosh" > /dev/null
echo "mpkg/mosh: 编译完成"

# 3) 借 Ubuntu 的 bash（需保证 /bin/bash 存在）
echo "== 借用 Ubuntu bash =="
cp /bin/bash "$TARGET/bin/bash"
ln -sf bash "$TARGET/bin/sh"
mkdir -p "$TARGET/lib/x86_64-linux-gnu"
for lib in $(ldd /bin/bash | awk '{print $3}' | grep -E '^/'); do
  cp "$lib" "$TARGET$lib"
done
if [ -e /lib64/ld-linux-x86-64.so.2 ]; then
  mkdir -p "$TARGET/lib64"
  cp /lib64/ld-linux-x86-64.so.2 "$TARGET/lib64/"
fi

# 4) /etc 骨架
echo "motoko LTS (dev snapshot)" > "$TARGET/etc/hostname"
cat > "$TARGET/etc/passwd" <<'EOF'
root:x:0:0:root:/root:/usr/bin/mosh
user:x:1000:1000:user:/home/user:/usr/bin/mosh
EOF
cat > "$TARGET/etc/group" <<'EOF'
root:x:0:
user:x:1000:
EOF
printf 'nameserver 8.8.8.8\n' > "$TARGET/etc/resolv.conf"

# 5) init 体系（inittab + rcS + svcctl 服务管理，第七轮）
mkdir -p "$TARGET/etc/init.d" "$TARGET/etc/svc" "$TARGET/run/svc" "$TARGET/var/log/svc"
cat > "$TARGET/etc/inittab" <<'EOF'
::sysinit:/etc/init.d/rcS
::respawn:/usr/bin/mosh
::ctrlaltdel:/usr/bin/sync
EOF
cat > "$TARGET/etc/init.d/rcS" <<'EOF'
#!/bin/sh
mkdir -p /tmp /run /run/svc /var/log/svc /var/log
echo "motoko LTS: starting services (svcctl)"
/usr/bin/svcctl boot
/usr/bin/svcctl daemon &
echo "motoko LTS: rcS done"
EOF
chmod +x "$TARGET/etc/init.d/rcS"
cat > "$TARGET/etc/svc/syslog.conf" <<'EOF'
# 系统日志守护（RFC3164 UDP 514 -> /var/log/messages）
exec: /usr/bin/mosyslogd
order: 1
EOF
cat > "$TARGET/etc/svc/net.conf" <<'EOF'
# 示例服务（演示依赖拓扑与 respawn；按需增删 .conf）
exec: /usr/bin/svc-demo net
after: syslog
respawn: 1
EOF

echo "== rootfs 完成: $TARGET =="
