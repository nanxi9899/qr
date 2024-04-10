#!/usr/bin/env bash
#
# Copyright (C) 2022 Ing <https://github.com/wjz304>
#
# This is free software, licensed under the MIT License.
# See /LICENSE for more information.
#

PROMPT=$(sudo -nv 2>&1)
if [ $? -ne 0 ]; then
  echo "This script must be run as root"
  exit 1
fi

function help() {
  echo "Usage: $0 <command> [args]"
  echo "Commands:"
  echo "  create [workspace] [qr.img] - Create the workspace"
  echo "  init - Initialize the environment"
  echo "  make [model] [version] - Make the QNAP system"
  echo "  pack [qr.img] - Pack to qr.img"
  echo "  help - Show this help"
  exit 1
}

function create() {
  WORKSPACE="$(realpath ${1:-"workspace"})"
  QRIMGPATH="$(realpath ${2:-"qr.img"})"

  if [ ! -f "${QRIMGPATH}" ]; then
    echo "File not found: ${QRIMGPATH}"
    exit 1
  fi

  sudo apt update
  sudo apt install -y locales busybox dialog curl xz-utils cpio sed
  sudo locale-gen de_DE.UTF-8 en_US.UTF-8 es_ES.UTF-8 fr_FR.UTF-8 ja_JP.UTF-8 ko_KR.UTF-8 ru_RU.UTF-8 uk_UA.UTF-8 vi_VN.UTF-8 zh_CN.UTF-8 zh_HK.UTF-8 zh_TW.UTF-8

  YQ=$(command -v yq)
  if [ -z "${YQ}" ] || ! ${YQ} --version 2>/dev/null | grep -q "v4."; then
    wget https://github.com/mikefarah/yq/releases/latest/download/yq_linux_amd64 -O "${YQ:-"/usr/bin/yq"}" && chmod +x "${YQ:-"/usr/bin/yq"}"
  fi

  LOOPX=$(sudo losetup -f)
  sudo losetup -P "${LOOPX}" "${QRIMGPATH}"

  echo "Mounting image file"
  rm -rf "/tmp/p1"
  rm -rf "/tmp/p2"
  rm -rf "/tmp/p3"
  #rm -rf "/tmp/p4"
  rm -rf "/tmp/p5"
  rm -rf "/tmp/p6"
  rm -rf "/tmp/p7"
  rm -rf "/tmp/p8"
  mkdir -p "/tmp/p1"
  mkdir -p "/tmp/p2"
  mkdir -p "/tmp/p3"
  #mkdir -p "/tmp/p4"
  mkdir -p "/tmp/p5"
  mkdir -p "/tmp/p6"
  mkdir -p "/tmp/p7"
  mkdir -p "/tmp/p8"
  sudo mount ${LOOPX}p1 "/tmp/p1"
  sudo mount ${LOOPX}p2 "/tmp/p2"
  sudo mount ${LOOPX}p3 "/tmp/p3"
  #sudo mount ${LOOPX}p4 "/tmp/p4"
  sudo mount ${LOOPX}p5 "/tmp/p5"
  sudo mount ${LOOPX}p6 "/tmp/p6"
  sudo mount ${LOOPX}p7 "/tmp/p7"
  sudo mount ${LOOPX}p8 "/tmp/p8"

  echo "Create WORKSPACE"
  rm -rf "${WORKSPACE}"
  mkdir -p "${WORKSPACE}/mnt"
  mkdir -p "${WORKSPACE}/tmp"
  mkdir -p "${WORKSPACE}/initrd"
  cp -rf "/tmp/p1" "${WORKSPACE}/mnt/p1"
  cp -rf "/tmp/p2" "${WORKSPACE}/mnt/p2"
  cp -rf "/tmp/p3" "${WORKSPACE}/mnt/p3"
  #cp -rf "/tmp/p4" "${WORKSPACE}/mnt/p4"
  cp -rf "/tmp/p5" "${WORKSPACE}/mnt/p5"
  cp -rf "/tmp/p6" "${WORKSPACE}/mnt/p6"
  cp -rf "/tmp/p7" "${WORKSPACE}/mnt/p7"
  cp -rf "/tmp/p8" "${WORKSPACE}/mnt/p8"
  (
    cd "${WORKSPACE}/initrd"
    xz -dc <"${WORKSPACE}/mnt/p8/initrd-qr" | cpio -idm
  ) 2>/dev/null
  sudo sync
  sudo umount "/tmp/p1"
  sudo umount "/tmp/p2"
  sudo umount "/tmp/p3"
  #sudo umount "/tmp/p4"
  sudo umount "/tmp/p5"
  sudo umount "/tmp/p6"
  sudo umount "/tmp/p7"
  sudo umount "/tmp/p8"
  rm -rf "/tmp/p1"
  rm -rf "/tmp/p2"
  rm -rf "/tmp/p3"
  #rm -rf "/tmp/p4"
  rm -rf "/tmp/p5"
  rm -rf "/tmp/p6"
  rm -rf "/tmp/p7"
  rm -rf "/tmp/p8"
  sudo losetup --detach ${LOOPX}

  if [ ! -f "${WORKSPACE}/initrd/opt/qr/init.sh" ] || ! [ -f "${WORKSPACE}/initrd/opt/qr/menu.sh" ]; then
    echo "initrd decompression failed."
    exit 1
  fi

  rm -f $(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)/qr.env
  echo "export LOADER_DISK=\"LOCALBUILD\"" >>$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)/qr.env
  echo "export CHROOT_PATH=\"${WORKSPACE}\"" >>$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)/qr.env
  echo "OK."
}

function init() {
  if [ ! -f $(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)/qr.env ]; then
    echo "Please run init first"
    exit 1
  fi
  . $(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)/qr.env
  pushd "${CHROOT_PATH}/initrd/opt/qr"
  echo "init"
  ./init.sh
  RET=$?
  popd
  [ ${RET} -ne 0 ] && echo "Failed." || echo "Success."
  return ${RET}
}

function make() {
  if [ ! -f $(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)/qr.env ]; then
    echo "Please run init first"
    exit 1
  fi
  . $(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)/qr.env
  pushd "${CHROOT_PATH}/initrd/opt/qr"
  echo "menu"
  ./menu.sh
  RET=$?
  popd
  [ ${RET} -ne 0 ] && echo "Failed." || echo "Success."
  return ${RET}
}

function pack() {
  if [ ! -f $(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)/qr.env ]; then
    echo "Please run init first"
    exit 1
  fi
  . $(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)/qr.env

  QRIMGPATH="$(realpath ${2:-"qr.img"})"
  if [ ! -f "${QRIMGPATH}" ]; then
    gzip -dc "${CHROOT_PATH}/initrd/opt/qr/grub.img.gz" >"${QRIMGPATH}"
  fi
  fdisk -l "${QRIMGPATH}"

  LOOPX=$(sudo losetup -f)
  sudo losetup -P "${LOOPX}" "${QRIMGPATH}"

  echo "Mounting image file"
  rm -rf "/tmp/p1"
  rm -rf "/tmp/p2"
  rm -rf "/tmp/p3"
  #rm -rf "/tmp/p4"
  rm -rf "/tmp/p5"
  rm -rf "/tmp/p6"
  rm -rf "/tmp/p7"
  rm -rf "/tmp/p8"
  mkdir -p "/tmp/p1"
  mkdir -p "/tmp/p2"
  mkdir -p "/tmp/p3"
  #mkdir -p "/tmp/p4"
  mkdir -p "/tmp/p5"
  mkdir -p "/tmp/p6"
  mkdir -p "/tmp/p7"
  mkdir -p "/tmp/p8"
  sudo mount ${LOOPX}p1 "/tmp/p1"
  sudo mount ${LOOPX}p2 "/tmp/p2"
  sudo mount ${LOOPX}p3 "/tmp/p3"
  #sudo mount ${LOOPX}p4 "/tmp/p4"
  sudo mount ${LOOPX}p5 "/tmp/p5"
  sudo mount ${LOOPX}p6 "/tmp/p6"
  sudo mount ${LOOPX}p7 "/tmp/p7"
  sudo mount ${LOOPX}p8 "/tmp/p8"

  echo "Pack image file"
  cp -rf "${CHROOT_PATH}/mnt/p1/"* "/tmp/p1"
  cp -rf "${CHROOT_PATH}/mnt/p2/"* "/tmp/p2"
  cp -rf "${CHROOT_PATH}/mnt/p3/"* "/tmp/p3"
  #cp -rf "${CHROOT_PATH}/mnt/p4/"* "/tmp/p4"
  cp -rf "${CHROOT_PATH}/mnt/p5/"* "/tmp/p5"
  cp -rf "${CHROOT_PATH}/mnt/p6/"* "/tmp/p6"
  cp -rf "${CHROOT_PATH}/mnt/p7/"* "/tmp/p7"
  cp -rf "${CHROOT_PATH}/mnt/p8/"* "/tmp/p8"
  sudo sync
  sudo umount "/tmp/p1"
  sudo umount "/tmp/p2"
  sudo umount "/tmp/p3"
  #sudo umount "/tmp/p4"
  sudo umount "/tmp/p5"
  sudo umount "/tmp/p6"
  sudo umount "/tmp/p7"
  sudo umount "/tmp/p8"
  rm -rf "/tmp/p1"
  rm -rf "/tmp/p2"
  rm -rf "/tmp/p3"
  #rm -rf "/tmp/p4"
  rm -rf "/tmp/p5"
  rm -rf "/tmp/p6"
  rm -rf "/tmp/p7"
  rm -rf "/tmp/p8"
  sudo losetup --detach ${LOOPX}
  echo "OK."
}

$@
