#!/bin/bash
# motoko LTS 安卓部署（aarch64 用户空间）
#   用法:
#     bash deploy-android.sh tar     # 生成 Termux 传输包（无 adb 时的路径）
#     bash deploy-android.sh full    # 生成完整 GNU rootfs 传输包（proot/chroot 用的路径）
#     bash deploy-android.sh adb     # 有 adb（USB 调试）时直接推装
# ABI 说明（两套路线，别混）:
#   tar/adb   = bionic 宿主内直接跑 Mo 静态 ELF（freestanding，无 libc 依赖）
#   full      = GNU/glibc rootfs（PT_INTERP=/lib/ld-linux-aarch64.so.1），
#               配合 Termux proot 或 root chroot 运行——不要直接 push 单个
#               glibc 二进制到 Android，动态链接器路径不存在必报 not found
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DIST="$HERE/dist-aarch64"
MODE="${1:-tar}"

if [ ! -x "$DIST/mosh" ]; then
  echo "== 先构建 aarch64 产物 =="
  bash "$HERE/xbuild-aarch64.sh" > /dev/null
fi

case "$MODE" in
full)
  OUT="$HERE/motoko-lts-android-fullrootfs.tar.gz"
  [ -d "$HERE/rootfs-aarch64" ] || { echo "先 bash mkrootfs-aarch64.sh 生成 rootfs-aarch64" >&2; exit 1; }
  # 完整 GNU rootfs：Ubuntu 24.04 命令集 + Alpine busybox(init/sh) + Mo 组件(/opt)
  # 含 /init 体系：sbin/init(busybox) inittab rcS fstab os-release
  # 设备节点由 rcS 挂 devtmpfs 时自动补齐（容器内 mknod 无权限不影响真机）
  tar -C "$HERE" -czf "$OUT" \
      --exclude='rootfs-aarch64/root/.ash_history' \
      rootfs-aarch64
  echo "== 完整 rootfs 包完成: $OUT ($(stat -c%s "$OUT")B) =="
  echo "   Termux proot:  pkg install proot-distro && proot-distro 安装路径见 README"
  echo "   或 root chroot: tar xzf 到分区后 boot cmdline init=/sbin/init"
  echo "   PT_INTERP=/lib/ld-linux-aarch64.so.1 —— 链接器和 libc 已随包自带"
  ;;
tar)
  OUT="$HERE/motoko-android.tar.gz"
  # 打包：bin/ + install.sh（Termux 内解开即用）
  STAGE="$(mktemp -d)"
  mkdir -p "$STAGE/motoko/bin"
  for f in "$DIST"/basename "$DIST"/cat "$DIST"/chmod "$DIST"/cp "$DIST"/date \
           "$DIST"/dirname "$DIST"/false "$DIST"/free "$DIST"/grep "$DIST"/head \
           "$DIST"/hostname "$DIST"/id "$DIST"/kill "$DIST"/ln "$DIST"/ls \
           "$DIST"/mkdir "$DIST"/mv "$DIST"/ps "$DIST"/pwd "$DIST"/rm \
           "$DIST"/rmdir "$DIST"/seq "$DIST"/sleep "$DIST"/tail "$DIST"/touch \
           "$DIST"/true "$DIST"/uname "$DIST"/uniq "$DIST"/which \
           "$DIST"/mpkg "$DIST"/mosh \
           "$DIST"/logger "$DIST"/login "$DIST"/monetctl "$DIST"/montp \
           "$DIST"/mos "$DIST"/mosd "$DIST"/mosyslogd "$DIST"/passwd \
           "$DIST"/svcctl "$DIST"/su; do
    cp "$f" "$STAGE/motoko/bin/"
  done
  cat > "$STAGE/motoko/install.sh" <<'EOF'
#!/data/data/com.termux/files/usr/bin/bash
# Termux 内安装：把 motoko/bin 放进 PATH 并注册 mosh
set -e
cd "$(dirname "$0")"
chmod +x bin/*
mkdir -p "$HOME/motoko"
cp bin/* "$HOME/motoko/"
ln -sf "$HOME/motoko/mosh" "$PREFIX/bin/mosh"
for t in uname seq cat grep head ls mkdir ps; do
  ln -sf "$HOME/motoko/$t" "$PREFIX/bin/motoko-$t"
done
echo "== motoko LTS 已装入 Termux =="
echo "   mosh            # 墨语言 shell"
echo "   motoko-uname    # Mo 原生 coreutils（motoko-* 前缀）"
echo "试用: motoko-uname && mosh"
EOF
  chmod +x "$STAGE/motoko/install.sh"
  tar -C "$STAGE" -czf "$OUT" motoko
  rm -rf "$STAGE"
  echo "== 传输包完成: $OUT ($(stat -c%s "$OUT")B) =="
  echo "   Termux 安装: 传到手机后  tar xzf motoko-android.tar.gz && bash motoko/install.sh"
  ;;
adb)
  if ! command -v adb > /dev/null; then
    echo "adb 不存在。无 adb 用: bash deploy-android.sh tar" >&2
    exit 1
  fi
  # /data/local/tmp 是 shell 用户可写且 PATH 常含的目录（无需 root）
  adb shell mkdir -p /data/local/tmp/motoko
  ok=0; fail=0
  for f in "$DIST"/*; do
    case "$f" in
      *.c) continue ;;
    esac
    if adb push "$f" /data/local/tmp/motoko/ > /dev/null 2>&1; then
      adb shell chmod +x "/data/local/tmp/motoko/$(basename "$f")" > /dev/null
      ok=$((ok+1))
    else
      echo "PUSH_FAIL $(basename "$f")"
      fail=$((fail+1))
    fi
  done
  echo "== adb 推送: $ok 成功 / $fail 失败 =="
  echo "== 设备上冒烟（qemu 不需要——真机就是 aarch64）=="
  adb shell /data/local/tmp/motoko/uname
  echo 'echo android_mosh_ok' | adb shell /data/local/tmp/motoko/mosh | tail -2
  ;;
*)
  echo "用法: bash deploy-android.sh tar|adb" >&2
  exit 1
  ;;
esac
