#!/usr/bin/env bash

set -e
[ -z "${WORK_PATH}" -o ! -d "${WORK_PATH}/include" ] && WORK_PATH="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"

. ${WORK_PATH}/include/functions.sh
. ${WORK_PATH}/include/addons.sh

export LD_LIBRARY_PATH="${WORK_PATH}/qnaptool"
SETCFG="${WORK_PATH}/qnaptool/setcfg"
GETCFG="${WORK_PATH}/qnaptool/getcfg"
MODEL_NAME="$(readConfigKey "modelName" "${USER_CONFIG_FILE}")"

echo -n "$(TEXT "Extracting rd ...")"
rm -rf "${UNTAR_INITRD_PATH}"
mkdir -p "${UNTAR_INITRD_PATH}"
(
  cd "${UNTAR_INITRD_PATH}"
  if [ "213" = "$(od -bcN2 "${ORI_INITRD_FILE}" | head -1 | awk '{print $3}')" ]; then
    gzip -dc "${ORI_INITRD_FILE}" | cpio -idm >/dev/null
  else
    lzma -dc "${ORI_INITRD_FILE}" | cpio -idm >/dev/null
  fi
  #if [ "213" = "$(od -bcN2 /mnt/p2/boot/rootfs2.bz | head -1 | awk '{print $3}')" ]; then
  #  gzip -dc "/mnt/p2/boot/rootfs2.bz" | cpio -idm >/dev/null
  #else
  #  lzma -dc "/mnt/p2/boot/rootfs2.bz" | cpio -idm >/dev/null
  #fi
)
MODEL_CONF="${UNTAR_INITRD_PATH}/etc/model.conf"
echo "$(TEXT "OK!")"

DEVPATH2FULLPATH() {
  FULLPATH=""
  for P in ${1//// }; do
    if $(lspci -s "${P}" >/dev/null 2>&1); then
      [ "${FULLPATH}" = "" ] && FULLPATH=${P/0000:/} || FULLPATH=${FULLPATH}/${P/0000:/}
    fi
  done
  echo ${FULLPATH}
}
PCIPATH2QNAPPATH() {
  PCI_PATH=${1/0000:/}
  printf "B%02d:D%02d:F%X" "0x${PCI_PATH:0:2}" "0x${PCI_PATH:3:2}" "0x${PCI_PATH:6:1}"
}

# model.conf
echo -n "$(TEXT "Patching model.conf ...")"
echo -n "" >"${MODEL_CONF}"
# [System Enclosure]
for F in $(ls ${UNTAR_INITRD_PATH}/etc/model_*.conf 2>/dev/null); do
  MODELTMP="$(${GETCFG} "System Enclosure" "MODEL" -f "${F}" || true)"
  [ "${MODEL_NAME}" = "${MODELTMP}" ] || continue

  SE=(
    VENDOR
    MODEL
    CAP
    MAX_DISK_NUM
    MAX_FAN_NUM
    MAX_TEMP_NUM
    MAX_NET_PORT_NUM
    INTERNAL_NET_PORT_NUM
    CPU_TEMP_UNIT
    SYSTEM_TEMP_UNIT
    SIO_DEVICE
    PWR_RECOVERY_UNIT
    PWR_RECOVERY_CMOS_STORE
    BOARD_SN_DEVICE
    ETH_MAC_DEVICE
    DISK_DRV_TYPE
    DISK_DEFAULT_MAX_LINK_SPEED
    SYSTEM_DISK_CACHEABLE_BITMAP
    SS_MAX_CHANNELS
    SS_FREE_CHANNELS
  )
  for S in ${SE[@]}; do
    V=$(${GETCFG} "System Enclosure" "${S}" -f "${F}" || true)
    [ "${S}" = "BOARD_SN_DEVICE" ] && V="USBDOM"
    [ -n "${V}" ] && ${SETCFG} "System Enclosure" "${S}" ${V} -f "${MODEL_CONF}"
  done
  cp -f ${F/model/hal_util} "${UNTAR_INITRD_PATH}/etc/hal_util.conf"
  break
done

LOADER_DISK="$(blkid | grep 'LABEL="QR8_BOOTLOADER"' | cut -d8 -f1)"
LOADER_ID_BUS="$(udevadm info --query property --name ${LOADER_DISK} | grep ID_BUS | cut -d= -f2)"
LOADER_DEVPATH="$(DEVPATH2FULLPATH $(udevadm info --query property --name ${LOADER_DISK} | grep DEVPATH | cut -d= -f2))"
LOADER_DEV_BUS="${LOADER_DEVPATH%%/*}"
[ ${#LOADER_DEVPATH} -gt 7 ] && LOADER_SUB_BUS="${LOADER_DEVPATH##*/}" || LOADER_SUB_BUS=""
[ -n "${LOADER_SUB_BUS}" ] && LOADER_PHY_SLOT="$(lspci -vvv -s ${LOADER_SUB_BUS} 2>/dev/null | grep "Physical Slot" | awk '{print $NF}' | awk -F'-' '{printf $1}')" || LOADER_PHY_SLOT=""
if [ "${LOADER_ID_BUS}" = "ata" ]; then
  LOADER_DEV_PORT=$(($(cat /sys$(udevadm info --query property --name ${LOADER_DISK} | grep DEVPATH | cut -d= -f2)/../../../../../ata_port/ata*/port_no) - 1))
elif [ "${LOADER_ID_BUS}" = "usb" ]; then
  LOADER_DEV_PORT=$(udevadm info --query property --name ${LOADER_DISK} | grep DEVPATH | cut -d= -f2 | cut -d'-' -f2 | cut -d'/' -f1)
else
  LOADER_DEV_PORT=0
fi
# [Boot Enclosure]
${SETCFG} "Boot Enclosure" "VENDOR" "QNAP" -f "${MODEL_CONF}"
${SETCFG} "Boot Enclosure" "MODEL" "BOOT" -f "${MODEL_CONF}"
${SETCFG} "Boot Enclosure" "MAX_DISK_NUM" 1 -f "${MODEL_CONF}"
${SETCFG} "Boot Enclosure" "DISK_DRV_TYPE" "${LOADER_ID_BUS^^}" -f "${MODEL_CONF}"
# [Boot Disk 1]
QLOADER_DEV_BUS="$(PCIPATH2QNAPPATH ${LOADER_DEV_BUS})"
[ -n "${LOADER_SUB_BUS}" ] && QLOADER_DEV_BRIDGE_BUS="$(PCIPATH2QNAPPATH ${LOADER_SUB_BUS})"
${SETCFG} "Boot Disk 1" "DEV_BUS" "${QLOADER_DEV_BUS}" -f "${MODEL_CONF}"
#${SETCFG} "Boot Disk 1" "DISK_DRV_TYPE" "${LOADER_ID_BUS^^}" -f "${MODEL_CONF}"
[ -n "${LOADER_DEV_PORT}" ] && ${SETCFG} "Boot Disk 1" "DEV_PORT" "${LOADER_DEV_PORT}" -f "${MODEL_CONF}"
#[ -n "${LOADER_PHY_SLOT}" ] && ${SETCFG} "Boot Disk 1" "PCI_SWITCH_PORT" "${LOADER_PHY_SLOT}" -f "${MODEL_CONF}"
[ -n "${LOADER_SUB_BUS}" ] && ${SETCFG} "Boot Disk 1" "DEV_BRIDGE_BUS" "${QLOADER_DEV_BRIDGE_BUS}" -f "${MODEL_CONF}"
#[ -n "${LOADER_SUB_BUS}" ] && ${SETCFG} "Boot Disk 1" "DEV_BUS" "${QLOADER_DEV_BRIDGE_BUS}" -f "${MODEL_CONF}"

# [System Disk *]
IDX=0
HDDIDX=0
for PCI in $( # ATA
  lspci -d ::106 | awk '{print $1}'
); do
  NUM=$(ls -l /sys/class/scsi_host 2>/dev/null | grep "${PCI}" | wc -l)
  FULLPATH="$(lspci -PP -s ${PCI} | awk -F' ' '{print $1}')"
  DEV_BUS="${FULLPATH%%/*}"
  [ ${#FULLPATH} -gt 7 ] && SUB_BUS="${FULLPATH##*/}" || SUB_BUS=""
  [ -n "${SUB_BUS}" ] && PHY_SLOT="$(lspci -vvv -s ${SUB_BUS} 2>/dev/null | grep "Physical Slot" | awk '{print $NF}' | awk -F'-' '{printf $1}')" || PHY_SLOT=""
  QSD_DEV_BUS="$(PCIPATH2QNAPPATH ${DEV_BUS})"
  [ -n "${SUB_BUS}" ] && QSD_DEV_BRIDGE_BUS="$(PCIPATH2QNAPPATH ${SUB_BUS})"
  for N in $(seq 0 $((${NUM} - 1))); do
    [ "${LOADER_DEVPATH}" = "${FULLPATH}" -a "${N}" = "${LOADER_DEV_PORT}" ] && continue
    IDX=$((${IDX} + 1))
    HDDIDX=$((${HDDIDX} + 1))
    ${SETCFG} "System Disk ${IDX}" "DEV_BUS" "${QSD_DEV_BUS}" -f "${MODEL_CONF}"
    ${SETCFG} "System Disk ${IDX}" "DEV_PORT" "${N}" -f "${MODEL_CONF}"
    ${SETCFG} "System Disk ${IDX}" "SLOT_NAME" "Disk ${HDDIDX}" -f "${MODEL_CONF}"
    [ -n "${PHY_SLOT}" ] && ${SETCFG} "System Disk ${IDX}" "PCI_SWITCH_PORT" "${PHY_SLOT}" -f "${MODEL_CONF}"
    [ -n "${SUB_BUS}" ] && ${SETCFG} "System Disk ${IDX}" "DEV_BRIDGE_BUS" "${QSD_DEV_BRIDGE_BUS}" -f "${MODEL_CONF}"
  done
done
M2IDX=0
for PCI in $( # NVME
  lspci -d ::108 | awk '{print $1}'
); do
  NUM=$(ls -l /sys/class/nvme 2>/dev/null | grep "${PCI}" | wc -l)
  FULLPATH="$(lspci -PP -s ${PCI} | awk -F' ' '{print $1}')"
  DEV_BUS="${FULLPATH%%/*}"
  [ ${#FULLPATH} -gt 7 ] && SUB_BUS="${FULLPATH##*/}" || SUB_BUS=""
  [ -n "${SUB_BUS}" ] && PHY_SLOT="$(lspci -vvv -s ${SUB_BUS} 2>/dev/null | grep "Physical Slot" | awk '{print $NF}' | awk -F'-' '{printf $1}')" || PHY_SLOT=""
  QSD_DEV_BUS="$(PCIPATH2QNAPPATH ${DEV_BUS})"
  [ -n "${SUB_BUS}" ] && QSD_DEV_BRIDGE_BUS="$(PCIPATH2QNAPPATH ${SUB_BUS})"
  for N in $(seq 0 $((${NUM} - 1))); do
    [ "${LOADER_DEVPATH}" = "${FULLPATH}" -a "${N}" = "${LOADER_DEV_PORT}" ] && continue
    IDX=$((${IDX} + 1))
    M2IDX=$((${M2IDX} + 1))
    ${SETCFG} "System Disk ${IDX}" "DEV_BUS" "${QSD_DEV_BUS}" -f "${MODEL_CONF}"
    ${SETCFG} "System Disk ${IDX}" "DEV_PORT" "${N}" -f "${MODEL_CONF}"
    ${SETCFG} "System Disk ${IDX}" "DISK_DRV_TYPE" "M_2" -f "${MODEL_CONF}"
    ${SETCFG} "System Disk ${IDX}" "BUS_TYPE" "NVME" -f "${MODEL_CONF}"
    ${SETCFG} "System Disk ${IDX}" "DISK_FORM_TYPE" "PD_FORM_M_2_PCIE" -f "${MODEL_CONF}"
    ${SETCFG} "System Disk ${IDX}" "SLOT_NAME" "M.2 SSD ${M2IDX}" -f "${MODEL_CONF}"
    [ -n "${PHY_SLOT}" ] && ${SETCFG} "System Disk ${IDX}" "PCI_SWITCH_PORT" "${PHY_SLOT}" -f "${MODEL_CONF}"
    [ -n "${SUB_BUS}" ] && ${SETCFG} "System Disk ${IDX}" "DEV_BRIDGE_BUS" "${QSD_DEV_BRIDGE_BUS}" -f "${MODEL_CONF}"
  done
done
[ ${IDX} -gt 0 ] && ${SETCFG} "System Enclosure" "MAX_DISK_NUM" ${IDX} -f "${MODEL_CONF}"

# [System Network *]
IDX=0
ETH=$(cat /proc/net/dev | grep eth | awk -F':' '{print $1}')
for I in ${ETH[@]}; do
  EP=$(ethtool -i $I | grep bus-info | awk -F': ' '{print $2}')
  if ! $(lspci -s "${EP}" >/dev/null 2>&1); then continue; fi
  FULLPATH=$(lspci -PP -s ${EP} | awk -F' ' '{print $1}')
  DEV_BUS=${FULLPATH%%/*}
  [ ${#FULLPATH} -gt 7 ] && SUB_BUS=${FULLPATH##*/} || SUB_BUS=""
  [ -n ${SUB_BUS} ] && PHY_SLOT=$(lspci -vvv -s ${SUB_BUS} 2>/dev/null | grep "Physical Slot" | awk '{print $NF}' | awk -F'-' '{printf $1}') || PHY_SLOT=""
  QSN_DEV_BUS="$(PCIPATH2QNAPPATH ${DEV_BUS})"
  IDX=$((${IDX} + 1))
  ${SETCFG} "System Network ${IDX}" "DEV_BUS" "${QSN_DEV_BUS}" -f "${MODEL_CONF}"
  ${SETCFG} "System Network ${IDX}" "DEV_PORT" "0" -f "${MODEL_CONF}"
  [ -n "${PHY_SLOT}" ] && ${SETCFG} "System Network ${IDX}" "PCI_SWITCH_PORT" "${PHY_SLOT}" -f "${MODEL_CONF}"
done
[ ${IDX} -gt 0 ] && ${SETCFG} "System Enclosure" "MAX_NET_PORT_NUM" ${IDX} -f "${MODEL_CONF}"
[ ${IDX} -gt 0 ] && ${SETCFG} "System Enclosure" "INTERNAL_NET_PORT_NUM" ${IDX} -f "${MODEL_CONF}"

# [Usb Enclosure]
${SETCFG} "Usb Enclosure" "VENDOR" "QNAP" -f "${MODEL_CONF}"
${SETCFG} "Usb Enclosure" "MODEL" "USB" -f "${MODEL_CONF}"
${SETCFG} "Usb Enclosure" "MAX_PORT_NUM" 7 -f "${MODEL_CONF}"
${SETCFG} "Usb Enclosure" "EXT_PORT_NUM" 2 -f "${MODEL_CONF}"
${SETCFG} "Usb Enclosure" "USB3_PORT_BITMAP" "0xFF" -f "${MODEL_CONF}"

# [Usb Port *]
IDX=0
for PCI in $(lspci -d ::0c03 | awk '{print $1}'); do
  FULLPATH="$(lspci -PP -s ${PCI} | awk -F' ' '{print $1}')"
  DEV_BUS="${FULLPATH%%/*}"
  QUP_DEV_BUS="$(PCIPATH2QNAPPATH ${DEV_BUS})"
  for P in $(ls -l /sys/bus/usb/devices 2>/dev/null | grep ${PCI} | cut -d' ' -f9 | grep : | cut -d: -f1 | cut -d- -f2); do
    [ "${LOADER_DEVPATH}" = "${FULLPATH}" -a "${P}" = "${LOADER_DEV_PORT}" ] && continue
    IDX=$((${IDX} + 1))
    ${SETCFG} "Usb Port ${IDX}" "DEV_BUS" "${QUP_DEV_BUS}" -f "${MODEL_CONF}"
    ${SETCFG} "Usb Port ${IDX}" "DEV_PORT" "${P}" -f "${MODEL_CONF}"
  done
done
[ ${IDX} -gt 0 ] && ${SETCFG} "Usb Enclosure" "MAX_PORT_NUM" ${IDX} -f "${MODEL_CONF}"
[ ${IDX} -gt 0 ] && ${SETCFG} "Usb Enclosure" "USB3_PORT_BITMAP" "$(printf "0x%X" "${IDX}")" -f "${MODEL_CONF}"

echo "$(TEXT "OK!")"

# patch files
sed -i 's/242304/242304 | 393216/g' "${UNTAR_INITRD_PATH}/sbin/hal_tool"
mv -f "${UNTAR_INITRD_PATH}/sbin/hal_app" "${UNTAR_INITRD_PATH}/sbin/hal_app_bak"
cp -f "${WORK_PATH}/patch/hal_app" "${UNTAR_INITRD_PATH}/sbin/hal_app"
cp -f "${WORK_PATH}/patch/blkid" "${UNTAR_INITRD_PATH}/sbin/blkid"
#cp -f "${WORK_PATH}/patch/busybox" "${UNTAR_INITRD_PATH}/bin/busybox"
cp -f "${WORK_PATH}/patch/libblkid.so.1.1.0" "${UNTAR_INITRD_PATH}/lib/libblkid.so.1.1.0"
ln -sf "libblkid.so.1.1.0" "${UNTAR_INITRD_PATH}/lib/libblkid.so.1"
ln -sf "libblkid.so.1" "${UNTAR_INITRD_PATH}/lib/libblkid.so"
chmod +x "${UNTAR_INITRD_PATH}/sbin/hal_app"* "${UNTAR_INITRD_PATH}/sbin/blkid" # "${UNTAR_INITRD_PATH}/bin/busybox"
chmod +x "${UNTAR_INITRD_PATH}/lib/libblkid.so.1.1.0"

Model_Name=$(cat ${UNTAR_INITRD_PATH}/etc/default_config/Model_Name.conf 2>/dev/null)
[ -n "${Model_Name}" ] && sed -i "s/TS-KVM/${Model_Name}/g" "${UNTAR_INITRD_PATH}/etc/init.d/init_check.sh"

# addons
echo -n "$(TEXT "Patching addons ...")"

mkdir -p "${UNTAR_INITRD_PATH}/addons"
echo "#!/bin/sh" >"${UNTAR_INITRD_PATH}/addons/addons.sh"
echo 'echo "addons.sh called with params ${@}"' >>"${UNTAR_INITRD_PATH}/addons/addons.sh"
chmod +x "${UNTAR_INITRD_PATH}/addons/addons.sh"
sed -i "\/sbin\/hal_app --boot/i    . \/addons\/addons.sh beforeboot || true" ${UNTAR_INITRD_PATH}/etc/init.d/init_check.sh
sed -i "\/sbin\/hal_app --boot/a    . \/addons\/addons.sh afterboot || true" ${UNTAR_INITRD_PATH}/etc/init.d/init_check.sh
sed -i "\/var\/\.boot_finished/i    . \/addons\/addons.sh beforefinish || true" ${UNTAR_INITRD_PATH}/etc/init.d/init_check.sh
sed -i "\/var\/\.boot_finished/a    . \/addons\/addons.sh afterfinish || true" ${UNTAR_INITRD_PATH}/etc/init.d/init_check.sh

# User addons
declare -A ADDONS
while IFS=': ' read KEY VALUE; do
  [ -n "${KEY}" ] && ADDONS["${KEY}"]="${VALUE}"
done < <(readConfigMap "addons" "${USER_CONFIG_FILE}")
installAddon eudev
echo "/addons/eudev.sh \${1} " >>"${UNTAR_INITRD_PATH}/addons/addons.sh" 2>"${LOG_FILE}"

for ADDON in ${!ADDONS[@]}; do
  PARAMS=${ADDONS[${ADDON}]}
  if ! installAddon ${ADDON}; then
    echo "ADDON ${ADDON} not found!" | tee -a "${LOG_FILE}"
    exit 1
  fi
  echo "/addons/${ADDON}.sh \${1} ${PARAMS}" >>"${UNTAR_INITRD_PATH}/addons/addons.sh" 2>"${LOG_FILE}"
done

echo "$(TEXT "OK!")"

echo -n "$(TEXT "Patching modules ...")"
# User modules
declare -A MODULES
while IFS=': ' read KEY VALUE; do
  [ -n "${KEY}" ] && MODULES["${KEY}"]="${VALUE}"
done < <(readConfigMap "modules" "${USER_CONFIG_FILE}")
rm -rf "${TMP_PATH}/modules"
mkdir -p "${TMP_PATH}/modules"
ARCH="x86_64"
KVER="$(file "${ORI_ZIMAGE_FILE}" | sed "s/.*version \(.*\)-qnap.*/\1/")"
tar -zxf "${MODULES_PATH}/${ARCH}-${KVER}.tgz" -C "${TMP_PATH}/modules"
for F in $(ls "${TMP_PATH}/modules/modules/${KVER}-qnap/"*.ko 2>/dev/null); do
  M=$(basename ${F})
  [ "${ODP}" = "true" -a -f "${UNTAR_INITRD_PATH}/lib/modules/${KVER}-qnap/${M}" ] && continue
  if arrayExistItem "${M:0:-3}" "${!MODULES[@]}"; then
    cp -f "${F}" "${UNTAR_INITRD_PATH}/lib/modules/${KVER}-qnap/${M}"
  else
    rm -f "${UNTAR_INITRD_PATH}/lib/modules/${KVER}-qnap/${M}"
  fi
done
mkdir -p "${UNTAR_INITRD_PATH}/lib/firmware"
cp -Rf "${TMP_PATH}/modules/firmware/"* "${UNTAR_INITRD_PATH}/lib/firmware/"
# [ ! -f "${WORK_PATH}/depmod" ] && ln -sf "${WORK_PATH}/kmod" "${WORK_PATH}/depmod"
# ${WORK_PATH}/depmod -a -b ${UNTAR_INITRD_PATH} 2>/dev/null
rm -rf "${TMP_PATH}/modules"

echo "$(TEXT "OK!")"

(cd "${UNTAR_INITRD_PATH}" && find . | cpio -o -H newc >"${MOD_INITRD_FILE}") >"${LOG_FILE}" 2>&1
cp -f ${ORI_ZIMAGE_FILE} ${MOD_ZIMAGE_FILE}

# Clean
#rm -rf "${UNTAR_INITRD_PATH}"
