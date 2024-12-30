#!/usr/bin/env bash

[ -z "${WORK_PATH}" ] || [ ! -d "${WORK_PATH}/include" ] && WORK_PATH="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"

. "${WORK_PATH}/include/functions.sh"
. "${WORK_PATH}/include/addons.sh"
. "${WORK_PATH}/include/modules.sh"

[ -z "${LOADER_DISK}" ] && die "$(TEXT "Loader is not init!")"

# Disable the XON/XOFF flow control in the terminal
# stty -ixon

alias DIALOG='dialog --backtitle "$(backtitle)" --colors --aspect 50'

# lock
exec 304>"${WORK_PATH}/menu.lock"
flock -n 304 || {
  MSG="$(TEXT "The menu.sh instance is already running in another terminal. To avoid conflicts, please operate in one instance only.")"
  dialog --colors --aspect 50 --title "$(TEXT "Error")" --msgbox "${MSG}" 0 0
  exit 1
}
trap 'flock -u 304; rm -f "${WORK_PATH}/menu.lock"' EXIT INT TERM HUP

# Check partition 8 space, if < 2GiB is necessary clean cache folder
SPACELEFT=$(df -m ${PART8_PATH} 2>/dev/null | awk 'NR==2 {print $4}')
CLEARCACHE=0
if [ ${SPACELEFT:-0} -lt 430 ]; then
  CLEARCACHE=1
fi

# Get actual IP
IP="$(getIP)"
echo "${IP}" | grep -q "^169\.254\." && IP=""

# Debug flag
# DEBUG=""

MODELID="$(readConfigKey "modelID" "${USER_CONFIG_FILE}")"
MODELNAME="$(readConfigKey "modelName" "${USER_CONFIG_FILE}")"
MODELBAY="$(readConfigKey "modelBay" "${USER_CONFIG_FILE}")"
VERSION="$(readConfigKey "version" "${USER_CONFIG_FILE}")"
LAYOUT="$(readConfigKey "layout" "${USER_CONFIG_FILE}")"
KEYMAP="$(readConfigKey "keymap" "${USER_CONFIG_FILE}")"
QNAPLOGO="$(readConfigKey "qnaplogo" "${USER_CONFIG_FILE}")"
DIRECTBOOT="$(readConfigKey "directboot" "${USER_CONFIG_FILE}")"
PRERELEASE="$(readConfigKey "prerelease" "${USER_CONFIG_FILE}")"
BOOTWAIT="$(readConfigKey "bootwait" "${USER_CONFIG_FILE}")"
BOOTIPWAIT="$(readConfigKey "bootipwait" "${USER_CONFIG_FILE}")"
KERNELWAY="$(readConfigKey "kernelway" "${USER_CONFIG_FILE}")"
KERNELPANIC="$(readConfigKey "kernelpanic" "${USER_CONFIG_FILE}")"
SN="$(readConfigKey "sn" "${USER_CONFIG_FILE}")"

PROXY=$(readConfigKey "global_proxy" "${USER_CONFIG_FILE}")
if [ -n "${PROXY}" ]; then
  export http_proxy="${PROXY}"
  export https_proxy="${PROXY}"
fi

###############################################################################
# Mounts backtitle dynamically
function backtitle() {
  BACKTITLE=""
  if [ "LOCALBUILD" = "${LOADER_DISK}" ]; then
    BACKTITLE="LOCAL "
  fi
  BACKTITLE+="$([ -z "${QR_RELEASE}" ] && echo "${QR_TITLE}" || echo "${QR_TITLE}(${QR_RELEASE})")"
  if [ -n "${MODELNAME}" ]; then
    BACKTITLE+=" ${MODELNAME}"
  else
    BACKTITLE+=" (no model)"
  fi
  if [ -n "${VERSION}" ]; then
    BACKTITLE+=" ${VERSION}"
  else
    BACKTITLE+=" (no version)"
  fi
  if [ -n "${SN}" ]; then
    BACKTITLE+=" ${SN}"
  else
    BACKTITLE+=" (no SN)"
  fi
  if [ -n "${IP}" ]; then
    BACKTITLE+=" ${IP}"
  else
    BACKTITLE+=" (no IP)"
  fi
  if [ -n "${KEYMAP}" ]; then
    BACKTITLE+=" (${LAYOUT}/${KEYMAP})"
  else
    BACKTITLE+=" (qwerty/us)"
  fi
  if [ -d "/sys/firmware/efi" ]; then
    BACKTITLE+=" [UEFI]"
  else
    BACKTITLE+=" [BIOS]"
  fi
  echo ${BACKTITLE}
}

###############################################################################
# Shows available models to user choose one
function modelMenu() {
  if [ -z "${1}" ]; then
    DIALOG --title "$(TEXT "Model")" \
      --infobox "$(TEXT "Getting models ...")" 0 0
  fi

  local DATA=$(curl -skL --connect-timeout 10 "https://www.qnap.com.cn/api/v1/download/models?locale_set=en-us")
  if [ -z "${DATA}" ] || [ ! "$(echo "${DATA}" | jq -r '.success' 2>/dev/null)" = "true" ]; then
    if [ -z "${1}" ]; then
      MSG="$(TEXT "Network error, please check the network connection and try again.")"
      DIALOG --title "$(TEXT "Model")" \
        --msgbox "${MSG}" 0 0
    fi
    return 1
  fi

  echo -n "" >"${TMP_PATH}/menu"
  while IFS=':' read MODELID NAME TYPE; do
    BAY="$(echo "${DATA}" | jq -r --arg type "${TYPE}" '.bayTypeList[] | select(.bayType == $type) | .bayName')"
    echo "${MODELID} \"\Z1${NAME}\Zn \Z2${BAY}\Zn\"" >>"${TMP_PATH}/menu"
  done <<<$(echo "${DATA}" | jq -r '.modelList[] | select(.product_line_id == 1 and (.category_id == "1" or .category_id == "2")) | .modelID + ":" + .name + ":" + .type')

  if [ ! -s "${TMP_PATH}/menu" ]; then
    if [ -z "${1}" ]; then
      MSG="$(TEXT "Network error, please check the network connection and try again.")"
      DIALOG --title "$(TEXT "Model")" \
        --msgbox "${MSG}" 0 0
    fi
    return 1
  fi

  if [ -z "${1}" ]; then
    DIALOG --title "$(TEXT "Model")" \
      --menu "$(TEXT "Choose the model")" 0 0 20 --file "${TMP_PATH}/menu" \
      2>${TMP_PATH}/resp
    [ $? -ne 0 ] && return 0
    resp=$(cat ${TMP_PATH}/resp)
    [ -z "${resp}" ] && return 1
  else
    grep -wq "^${1} " "${TMP_PATH}/menu" || return 1
    resp="${1}"
  fi

  # If user changes model, clean build* and pat* and SN
  if [ "${MODELID}" != "${resp}" ]; then
    MODELID="${resp}"
    MODELNAME="$(echo "${DATA}" | jq -r --arg modelID "${MODELID}" '.modelList[] | select(.modelID == $modelID) | .name')"
    BAYTYPE="$(echo "${DATA}" | jq -r --arg modelID "${MODELID}" '.modelList[] | select(.modelID == $modelID) | .type')"
    MODELBAY="$(echo "${DATA}" | jq -r --arg bayType "${BAYTYPE}" '.bayTypeList[] | select(.bayType == $bayType) | .hdd_count')"
    writeConfigKey "modelID" "${MODELID}" "${USER_CONFIG_FILE}"
    writeConfigKey "modelName" "${MODELNAME}" "${USER_CONFIG_FILE}"
    writeConfigKey "modelBay" "${MODELBAY}" "${USER_CONFIG_FILE}"
    VERSION=""
    IMGURL=""
    IMGSUM=""
    writeConfigKey "version" "" "${USER_CONFIG_FILE}"
    writeConfigKey "imgurl" "" "${USER_CONFIG_FILE}"
    writeConfigKey "imgsum" "" "${USER_CONFIG_FILE}"
    writeConfigKey "zimage-hash" "" "${USER_CONFIG_FILE}"
    writeConfigKey "initrd-hash" "" "${USER_CONFIG_FILE}"
    SN=$(generateSerial)
    writeConfigKey "sn" "${SN}" "${USER_CONFIG_FILE}"
    rm -rf "${PART2_PATH}/boot/"* "${PART3_PATH}/boot/"*
    rm -f "${MOD_ZIMAGE_FILE}" "${MOD_INITRD_FILE}"
    touch ${PART1_PATH}/.build
  fi
}

###############################################################################
function _getKernelArch() {
  echo "x86_64"
}

###############################################################################
function _getKernelVer() {
  if [ -f "${MOD_ZIMAGE_FILE}" ]; then
    KVER="$(file "${MOD_ZIMAGE_FILE}" 2>/dev/null | sed "s/.*version \(.*\)-qnap.*/\1/")"
    echo "${KVER}"
  else
    local VER="$(echo "${VERSION}" | cut -d'.' -f1 | sed 's/^h//')"
    if [ ${VER:-5} -gt "4" ]; then
      echo "5.10.60"
    elif [ ${VER:-5} -gt "3" ]; then
      echo "4.14.24"
    else
      echo ""
    fi
  fi
}

###############################################################################
# Shows available buildnumbers from a model to user choose one
function versionMenu() {
  if [ -z "${1}" ]; then
    DIALOG --title "$(TEXT "Version")" \
      --infobox "$(TEXT "Getting versions ...")" 0 0
  fi

  local DATA=$(curl -skL --connect-timeout 10 "https://www.qnap.com.cn/api/v1/download/files?locale_set=en-us&model_id=${MODELID}")
  if [ -z "${DATA}" ] || [ ! "$(echo "${DATA}" | jq -r '.success' 2>/dev/null)" = "true" ]; then
    DIALOG --title "$(TEXT "Version")" \
      --msgbox "$(TEXT "Network error, please check the network connection and try again.")" 0 0
    return 1
  fi

  echo "${DATA}" | jq '.downloads.firmware[] | select(.category == "QTS" and (.name == "QTS" or .name == "QuTS hero")) | .version' | sort -r >"${TMP_PATH}/menu"
  if [ ! -s "${TMP_PATH}/menu" ]; then
    DIALOG --title "$(TEXT "Version")" \
      --msgbox "$(TEXT "No available versions to choose, please rechoose another model.")" 0 0
    return 1
  fi

  if [ -z "${1}" ]; then
    DIALOG --title "$(TEXT "Version")" \
      --no-items --menu "$(TEXT "Choose a version")" 0 0 0 --file "${TMP_PATH}/menu" \
      2>${TMP_PATH}/resp
    [ $? -ne 0 ] && return 1
    resp=$(cat ${TMP_PATH}/resp)
  else
    grep -q "${1}" "${TMP_PATH}/menu" || return 1
    resp="${1}"
  fi

  if [ "${PRODUCTVER}" = "${resp}" ]; then
    DIALOG --title "$(TEXT "Version")" \
      --yesno "$(printf "$(TEXT "The current version has been set to %s. Do you want to reset the version?")" "${PRODUCTVER}")" 0 0
    [ $? -ne 0 ] && return 1
  fi

  VERSION="${resp}"
  IMGURL="https:$(echo "${DATA}" | jq -r --arg version "${VERSION}" '.downloads.firmware[] | select(.version == $version) | .links.global')"
  IMGSUM="$(echo "${DATA}" | jq -r --arg version "${VERSION}" '.downloads.firmware[] | select(.version == $version) | .md5')"

  writeConfigKey "version" "${VERSION}" "${USER_CONFIG_FILE}"
  writeConfigKey "imgurl" "${IMGURL}" "${USER_CONFIG_FILE}"
  writeConfigKey "imgsum" "${IMGSUM}" "${USER_CONFIG_FILE}"
  writeConfigKey "zimage-hash" "" "${USER_CONFIG_FILE}"
  writeConfigKey "initrd-hash" "" "${USER_CONFIG_FILE}"

  rm -rf "${PART2_PATH}/boot/"* "${PART3_PATH}/boot/"*
  rm -f "${MOD_ZIMAGE_FILE}" "${MOD_INITRD_FILE}"
  touch ${PART1_PATH}/.build
}

###############################################################################
# Parse Img
function ParseImg() {
  DIALOG --title "$(TEXT "Parse img")" \
    --msgbox "$(TEXT "This function has not yet been implemented, so stay tuned!")" 0 0
  return 0
}

###############################################################################
# Manage addons
function addonMenu() {
  ARCH="$(_getKernelArch)"
  KVER="$(_getKernelVer)"

  NEXT="a"
  while true; do
    unset ADDONS
    declare -A ADDONS
    while IFS=': ' read -r KEY VALUE; do
      [ -n "${KEY}" ] && ADDONS["${KEY}"]="${VALUE}"
    done <<<$(readConfigMap "addons" "${USER_CONFIG_FILE}")
    rm -f "${TMP_PATH}/menu"
    {
      echo "a \"$(TEXT "Add an addon")\""
      echo "d \"$(TEXT "Delete addons")\""
      echo "s \"$(TEXT "Show all addons")\""
      echo "u \"$(TEXT "Upload a external addon")\""
      echo "e \"$(TEXT "Exit")\""
    } >"${TMP_PATH}/menu"
    DIALOG --title "$(TEXT "Addons")" \
      --default-item ${NEXT} \
      --menu "$(TEXT "Choose a option")" 0 0 0 --file "${TMP_PATH}/menu" \
      2>${TMP_PATH}/resp
    [ $? -ne 0 ] && return
    case "$(cat ${TMP_PATH}/resp)" in
    a)
      rm -f "${TMP_PATH}/menu"
      while read -r ADDON DESC; do
        arrayExistItem "${ADDON}" "${!ADDONS[@]}" && continue # Check if addon has already been added
        echo "${ADDON} \"${DESC}\"" >>"${TMP_PATH}/menu"
      done <<<$(availableAddons "${ARCH}" "${KVER}")
      if [ ! -f "${TMP_PATH}/menu" ]; then
        DIALOG --title "$(TEXT "Addons")" \
          --msgbox "$(TEXT "No available addons to add")" 0 0
        NEXT="e"
        continue
      fi
      DIALOG --title "$(TEXT "Addons")" \
        --menu "$(TEXT "Select an addon")" 0 0 20 --file "${TMP_PATH}/menu" \
        2>"${TMP_PATH}/resp"
      [ $? -ne 0 ] && continue
      ADDON="$(cat "${TMP_PATH}/resp")"
      [ -z "${ADDON}" ] && continue
      DIALOG --title "$(TEXT "Addons")" \
        --inputbox "$(TEXT "Type a optional params to addon")" 0 70 \
        2>${TMP_PATH}/resp
      [ $? -ne 0 ] && continue
      VALUE="$(cat "${TMP_PATH}/resp")"
      ADDONS[${ADDON}]="${VALUE}"
      writeConfigKey "addons.\"${ADDON}\"" "${VALUE}" "${USER_CONFIG_FILE}"
      touch ${PART1_PATH}/.build
      ;;
    d)
      if [ ${#ADDONS[@]} -eq 0 ]; then
        DIALOG --title "$(TEXT "Addons")" \
          --msgbox "$(TEXT "No user addons to remove")" 0 0
        continue
      fi
      rm -f "${TMP_PATH}/opts"
      for I in "${!ADDONS[@]}"; do
        echo "\"${I}\" \"${I}\" \"off\"" >>"${TMP_PATH}/opts"
      done
      DIALOG --title "$(TEXT "Addons")" \
        --no-tags --checklist "$(TEXT "Select addon to remove")" 0 0 0 --file "${TMP_PATH}/opts" \
        2>"${TMP_PATH}/resp"
      [ $? -ne 0 ] && continue
      ADDON="$(cat "${TMP_PATH}/resp")"
      [ -z "${ADDON}" ] && continue
      for I in ${ADDON}; do
        unset ADDONS[${I}]
        deleteConfigKey "addons.\"${I}\"" "${USER_CONFIG_FILE}"
      done
      touch ${PART1_PATH}/.build
      ;;
    s)
      MSG="$(TEXT "Name with color \"\Z4blue\Zn\" have been added, with color \"black\" are not added.\n")"
      MSG+="\n"
      while read -r MODULE DESC; do
        if arrayExistItem "${MODULE}" "${!ADDONS[@]}"; then
          MSG+="\Z4${MODULE}\Zn"
        else
          MSG+="${MODULE}"
        fi
        MSG+=": \Z5${DESC}\Zn\n"
      done <<<$(availableAddons "${ARCH}" "${KVER}")
      DIALOG --title "$(TEXT "Addons")" \
        --msgbox "${MSG}" 0 0
      ;;
    u)
      if ! tty 2>/dev/null | grep -q "/dev/pts"; then #if ! tty 2>/dev/null | grep -q "/dev/pts" || [ -z "${SSH_TTY}" ]; then
        MSG="$(TEXT "This feature is only available when accessed via ssh (Requires a terminal that supports ZModem protocol).\n")"
        DIALOG --title "$(TEXT "Addons")" \
          --msgbox "${MSG}" 0 0
        continue
      fi
      DIALOG --title "$(TEXT "Addons")" \
        --msgbox "$(TEXT "Please upload the *.addon file.")" 0 0
      TMP_UP_PATH=${TMP_PATH}/users
      USER_FILE=""
      rm -rf ${TMP_UP_PATH}
      mkdir -p ${TMP_UP_PATH}
      pushd ${TMP_UP_PATH}
      rz -be
      for F in $(ls -A 2>/dev/null); do
        USER_FILE=${F}
        break
      done
      popd
      if [ -z "${USER_FILE}" ]; then
        DIALOG --title "$(TEXT "Addons")" \
          --msgbox "$(TEXT "Not a valid file, please try again!")" 0 0
      else
        if [ -d "${ADDONS_PATH}/$(basename ${USER_FILE} .addon)" ]; then
          DIALOG --title "$(TEXT "Addons")" \
            --yesno "$(TEXT "The addon already exists. Do you want to overwrite it?")" 0 0
          RET=$?
          [ ${RET} -ne 0 ] && return
        fi
        ADDON="$(untarAddon "${TMP_UP_PATH}/${USER_FILE}")"
        if [ -n "${ADDON}" ]; then
          [ -f "${ADDONS_PATH}/VERSION" ] && rm -f "${ADDONS_PATH}/VERSION"
          DIALOG --title "$(TEXT "Addons")" \
            --msgbox "$(printf "$(TEXT "Addon '%s' added to loader, Please enable it in 'Add an addon' menu.")" "${ADDON}")" 0 0
          touch ${PART1_PATH}/.build
        else
          DIALOG --title "$(TEXT "Addons")" \
            --msgbox "$(TEXT "File format not recognized!")" 0 0
        fi
      fi
      ;;
    e)
      return
      ;;
    esac
  done
}

###############################################################################
function moduleMenu() {
  ARCH="$(_getKernelArch)"
  KVER="$(_getKernelVer)"
  NEXT="c"
  # loop menu
  while true; do
    rm -f "${TMP_PATH}/menu"
    {
      echo "s \"$(TEXT "Show/Select modules")\""
      echo "l \"$(TEXT "Select loaded modules")\""
      echo "u \"$(TEXT "Upload a external module")\""
      echo "p \"$(TEXT "Priority use of official drivers:") \Z4${ODP}\Zn\""
      echo "f \"$(TEXT "Edit modules that need to be copied to QNAP")\""
      echo "b \"$(TEXT "modprobe blacklist")\""
      echo "e \"$(TEXT "Exit")\""
    } >"${TMP_PATH}/menu"
    DIALOG --title "$(TEXT "Modules")" \
      --default-item ${NEXT} --menu "$(TEXT "Choose a option")" 0 0 0 --file "${TMP_PATH}/menu" \
      2>${TMP_PATH}/resp
    [ $? -ne 0 ] && break
    case "$(cat ${TMP_PATH}/resp)" in
    s)
      while true; do
        DIALOG --title "$(TEXT "Modules")" \
          --infobox "$(TEXT "Reading modules ...")" 0 0
        ALLMODULES=$(getAllModules "${ARCH}" "${KVER}")
        unset USERMODULES
        declare -A USERMODULES
        while IFS=': ' read -r KEY VALUE; do
          [ -n "${KEY}" ] && USERMODULES["${KEY}"]="${VALUE}"
        done <<<$(readConfigMap "modules" "${USER_CONFIG_FILE}")
        rm -f "${TMP_PATH}/opts"
        while read -r ID DESC; do
          arrayExistItem "${ID}" "${!USERMODULES[@]}" && ACT="on" || ACT="off"
          echo "${ID} ${DESC} ${ACT}" >>"${TMP_PATH}/opts"
        done <<<${ALLMODULES}
        DIALOG --title "$(TEXT "Modules")" \
          --extra-button --extra-label "$(TEXT "Select all")" \
          --help-button --help-label "$(TEXT "Deselect all")" \
          --checklist "$(TEXT "Select modules to include")" 0 0 0 --file "${TMP_PATH}/opts" \
          2>${TMP_PATH}/resp
        RET=$?
        case ${RET} in
        0)
          # ok-button
          writeConfigKey "modules" "{}" "${USER_CONFIG_FILE}"
          mergeConfigModules "$(cat "${TMP_PATH}/resp" 2>/dev/null)" "${USER_CONFIG_FILE}"
          touch ${PART1_PATH}/.build
          break
          ;;
        3)
          # extra-button
          writeConfigKey "modules" "{}" "${USER_CONFIG_FILE}"
          mergeConfigModules "$(echo "${ALLMODULES}" | awk '{print $1}')" "${USER_CONFIG_FILE}"
          touch ${PART1_PATH}/.build
          ;;
        2)
          # help-button
          writeConfigKey "modules" "{}" "${USER_CONFIG_FILE}"
          touch ${PART1_PATH}/.build
          ;;
        1)
          # cancel-button
          break
          ;;
        255)
          # ESC
          break
          ;;
        esac
      done
      ;;
    l)
      DIALOG --title "$(TEXT "Modules")" \
        --infobox "$(TEXT "Selecting loaded modules")" 0 0
      KOLIST=""
      for I in $(lsmod 2>/dev/null | awk -F' ' '{print $1}' | grep -v 'Module'); do
        KOLIST+="$(getdepends "${ARCH}" "${KVER}" "${I}") ${I} "
      done
      KOLIST=($(echo ${KOLIST} | tr ' ' '\n' | sort -u))
      writeConfigKey "modules" "{}" "${USER_CONFIG_FILE}"
      for ID in ${KOLIST[@]}; do
        writeConfigKey "modules.\"${ID}\"" "" "${USER_CONFIG_FILE}"
      done
      touch ${PART1_PATH}/.build
      ;;
    u)
      if ! tty 2>/dev/null | grep -q "/dev/pts"; then #if ! tty 2>/dev/null | grep -q "/dev/pts" || [ -z "${SSH_TTY}" ]; then
        MSG=""
        MSG+="$(TEXT "This feature is only available when accessed via ssh (Requires a terminal that supports ZModem protocol).")"
        DIALOG --title "$(TEXT "Modules")" \
          --msgbox "${MSG}" 0 0
        return
      fi
      MSG=""
      MSG+="$(TEXT "This function is experimental and dangerous. If you don't know much, please exit.\n")"
      MSG+="$(TEXT "The imported .ko of this function will be implanted into the corresponding arch's modules package, which will affect all models of the arch.\n")"
      MSG+="$(TEXT "This program will not determine the availability of imported modules or even make type judgments, as please double check if it is correct.\n")"
      MSG+="$(TEXT "If you want to remove it, please go to the \"Update Menu\" -> \"Update modules\" to forcibly update the modules. All imports will be reset.\n")"
      MSG+="$(TEXT "Do you want to continue?")"
      DIALOG --title "$(TEXT "Modules")" \
        --yesno "${MSG}" 0 0
      [ $? -ne 0 ] && continue
      DIALOG --title "$(TEXT "Modules")" \
        --msgbox "$(TEXT "Please upload the *.ko file.")" 0 0
      TMP_UP_PATH=${TMP_PATH}/users
      USER_FILE=""
      rm -rf ${TMP_UP_PATH}
      mkdir -p ${TMP_UP_PATH}
      pushd ${TMP_UP_PATH}
      rz -be
      for F in $(ls -A 2>/dev/null); do
        USER_FILE=${F}
        break
      done
      popd
      if [ -n "${USER_FILE}" ] && [ "${USER_FILE##*.}" = "ko" ]; then
        addToModules "${ARCH}" "${KVER}" "${TMP_UP_PATH}/${USER_FILE}"
        [ -f "${MODULES_PATH}/VERSION" ] && rm -f "${MODULES_PATH}/VERSION"
        DIALOG --title "$(TEXT "Modules")" \
          --msgbox "$(printf "$(TEXT "Module '%s' added to %s-%s")" "${USER_FILE}" "${PLATFORM}" "$([ -n "${KPRE}" ] && echo "${KPRE}-")${KVER}")" 0 0
        rm -f "${TMP_UP_PATH}/${USER_FILE}"
        touch ${PART1_PATH}/.build
      else
        DIALOG --title "$(TEXT "Modules")" \
          --msgbox "$(TEXT "Not a valid file, please try again!")" 0 0
      fi
      ;;
    p)
      [ "${ODP}" = "false" ] && ODP='true' || ODP='false'
      writeConfigKey "odp" "${ODP}" "${USER_CONFIG_FILE}"
      touch ${PART1_PATH}/.build
      ;;
    f)
      if [ -f ${USER_UP_PATH}/modulelist ]; then
        cp -f "${USER_UP_PATH}/modulelist" "${TMP_PATH}/modulelist.tmp"
      else
        cp -f "${WORK_PATH}/patch/modulelist" "${TMP_PATH}/modulelist.tmp"
      fi
      while true; do
        DIALOG --title "$(TEXT "Edit with caution")" \
          --editbox "${TMP_PATH}/modulelist.tmp" 0 0 2>"${TMP_PATH}/modulelist.user"
        [ $? -ne 0 ] && break
        [ ! -d "${USER_UP_PATH}" ] && mkdir -p "${USER_UP_PATH}"
        mv -f "${TMP_PATH}/modulelist.user" "${USER_UP_PATH}/modulelist"
        dos2unix "${USER_UP_PATH}/modulelist"
        touch ${PART1_PATH}/.build
        break
      done
      ;;
    b)
      # modprobe.blacklist
      MSG=""
      MSG+="$(TEXT "The blacklist is used to prevent the kernel from loading specific modules.\n")"
      MSG+="$(TEXT "The blacklist is a list of module names separated by ','.\n")"
      MSG+="$(TEXT "For example: \Z4evbug,cdc_ether\Zn\n")"
      while true; do
        modblacklist="$(readConfigKey "modblacklist" "${USER_CONFIG_FILE}")"
        DIALOG --title "$(TEXT "Modules")" \
          --inputbox "${MSG}" 12 70 "${modblacklist}" \
          2>${TMP_PATH}/resp
        [ $? -ne 0 ] && break
        VALUE="$(cat "${TMP_PATH}/resp")"
        if echo "${VALUE}" | grep -q " "; then
          DIALOG --title "$(TEXT "Cmdline")" \
            --yesno "$(TEXT "Invalid list, No spaces should appear, retry?")" 0 0
          [ $? -eq 0 ] && continue || break
        fi
        writeConfigKey "modblacklist" "${VALUE}" "${USER_CONFIG_FILE}"
        break
      done
      ;;
    e)
      break
      ;;
    esac
  done
}

###############################################################################
function cmdlineMenu() {
  # Loop menu
  while true; do
    rm -f "${TMP_PATH}/menu"
    {
      echo "a \"$(TEXT "Add/Edit a cmdline item")\""
      echo "d \"$(TEXT "Show/Delete cmdline items")\""
      if [ -n "${MODEL}" ]; then
        echo "s \"$(TEXT "Define SN")\""
      fi
      echo "e \"$(TEXT "Exit")\""
    } >"${TMP_PATH}/menu"
    DIALOG --title "$(TEXT "Cmdline")" \
      --menu "$(TEXT "Choose a option")" 0 0 0 --file "${TMP_PATH}/menu" \
      2>${TMP_PATH}/resp
    [ $? -ne 0 ] && return
    case "$(cat ${TMP_PATH}/resp)" in
    a)
      MSG=""
      MSG+="$(TEXT "Commonly used cmdlines:\n")"
      MSG+="$(TEXT " * \Z4SpectreAll_on=\Zn\n    Enable Spectre and Meltdown protection to mitigate the threat of speculative execution vulnerability.\n")"
      MSG+="$(TEXT " * \Z4init_debug=yes\Zn\n    enter init debug mode.\n")"
      MSG+="$(TEXT " * \Z4disable_mtrr_trim=\Zn\n    disables kernel trim any uncacheable memory out.\n")"
      MSG+="$(TEXT " * \Z4intel_idle.max_cstate=1\Zn\n    Set the maximum C-state depth allowed by the intel_idle driver.\n")"
      MSG+="$(TEXT " * \Z4pcie_port_pm=off\Zn\n    Turn off the power management of the PCIe port.\n")"
      MSG+="$(TEXT " * \Z4libata.force=noncq\Zn\n    Disable NCQ for all SATA ports.\n")"
      MSG+="$(TEXT " * \Z4scsi_mod.scan=sync\Zn\n    Synchronize scanning of devices on the SCSI bus during system startup(Resolve the disorderly order of HBA disks).\n")"
      MSG+="$(TEXT " * \Z4i915.enable_guc=2\Zn\n    Enable the GuC firmware on Intel graphics hardware.(value: 1,2 or 3)\n")"
      MSG+="$(TEXT " * \Z4i915.max_vfs=7\Zn\n    Set the maximum number of virtual functions (VFs) that can be created for Intel graphics hardware.\n")"
      MSG+="$(TEXT " * \Z4i915.modeset=0\Zn\n    Disable the kernel mode setting (KMS) feature of the i915 driver.\n")"
      MSG+="$(TEXT " * \Z4apparmor.mode=complain\Zn\n    Set the AppArmor security module to complain mode.\n")"
      MSG+="$(TEXT " * \Z4pci=nommconf\Zn\n    Disable the use of Memory-Mapped Configuration for PCI devices(use this parameter cautiously).\n")"
      MSG+="$(TEXT " * \Z4consoleblank=300\Zn\n    Set the console to auto turnoff display 300 seconds after no activity (measured in seconds).\n")"
      MSG+="$(TEXT "Please enter the parameter key and value you need to add.\n")"

      LINENUM=0
      while read -r L; do LINENUM=$((LINENUM + 1 + ${#L} / 96)); done <<<"$(printf "${MSG}")" # When the width is 100, each line displays 96 characters.
      LINENUM=$((${LINENUM:-0} + 9))                                                          # When there are 2 parameters, 9 is the minimum value to include 1 line of MSG.

      DIALOG_MAXX=$(ttysize 2>/dev/null | awk '{print $1}')
      DIALOG_MAXY=$(ttysize 2>/dev/null | awk '{print $2}')
      if [ ${LINENUM:-0} -ge ${DIALOG_MAXY:-0} ]; then
        MSG="$(TEXT "Please enter the parameter key and value you need to add.\n")"
        LINENUM=9
      fi

      while true; do
        DIALOG --title "$(TEXT "Cmdline")" \
          --form "${MSG}" ${LINENUM:-9} 100 2 "Name:" 1 1 "" 1 10 85 0 "Value:" 2 1 "" 2 10 85 0 \
          2>"${TMP_PATH}/resp"
        RET=$?
        case ${RET} in
        0)
          # ok-button
          NAME="$(sed -n '1p' "${TMP_PATH}/resp" 2>/dev/null)"
          VALUE="$(sed -n '2p' "${TMP_PATH}/resp" 2>/dev/null)"
          [ "${NAME: -1}" = "=" ] && NAME="${NAME:0:-1}"
          [ "${VALUE:0:1}" = "=" ] && VALUE="${VALUE:1}"
          if [ -z "${NAME//\"/}" ]; then
            DIALOG --title "$(TEXT "Cmdline")" \
              --yesno "$(TEXT "Invalid parameter name, retry?")" 0 0
            [ $? -eq 0 ] && continue || break
          fi
          writeConfigKey "cmdline.\"${NAME//\"/}\"" "${VALUE}" "${USER_CONFIG_FILE}"
          break
          ;;
        1)
          # cancel-button
          break
          ;;
        255)
          # ESC
          break
          ;;
        esac
      done
      ;;
    d)
      # Read cmdline from user config
      unset CMDLINE
      declare -A CMDLINE
      while IFS=': ' read -r KEY VALUE; do
        [ -n "${KEY}" ] && CMDLINE["${KEY}"]="${VALUE}"
      done <<<$(readConfigMap "cmdline" "${USER_CONFIG_FILE}")
      if [ ${#CMDLINE[@]} -eq 0 ]; then
        DIALOG --title "$(TEXT "Cmdline")" \
          --msgbox "$(TEXT "No user cmdline to remove")" 0 0
        continue
      fi
      rm -f "${TMP_PATH}/opts"
      for I in "${!CMDLINE[@]}"; do
        echo "\"${I}\" \"${CMDLINE[${I}]}\" \"off\"" >>"${TMP_PATH}/opts"
      done
      DIALOG --title "$(TEXT "Cmdline")" \
        --checklist "$(TEXT "Select cmdline to remove")" 0 0 0 --file "${TMP_PATH}/opts" \
        2>"${TMP_PATH}/resp"
      [ $? -ne 0 ] && continue
      RESP=$(cat "${TMP_PATH}/resp")
      [ -z "${RESP}" ] && continue
      for I in ${RESP}; do
        unset CMDLINE[${I}]
        deleteConfigKey "cmdline.\"${I}\"" "${USER_CONFIG_FILE}"
      done
      ;;
    s)
      MSG="$(TEXT "Note: The SN must be 10 characters long.\n")"
      sn="${SN}"
      while true; do
        DIALOG --title "$(TEXT "Cmdline")" \
          --extra-button --extra-label "$(TEXT "Random")" \
          --form "${MSG}" 11 60 3 "sn" 1 1 "${sn}" 1 5 50 0 \
          2>"${TMP_PATH}/resp"
        RET=$?
        case ${RET} in
        0)
          # ok-button
          sn="$(sed -n '1p' "${TMP_PATH}/resp" 2>/dev/null | sed 's/.*/\U&/')"
          if [ -z "${sn}" ]; then
            DIALOG --title "$(TEXT "Cmdline")" \
              --yesno "$(TEXT "Invalid SN, retry?")" 0 0
            [ $? -eq 0 ] && continue || break
          fi
          SN="${sn}"
          writeConfigKey "sn" "${SN}" "${USER_CONFIG_FILE}"
          break
          ;;
        3)
          # extra-button
          sn=$(generateSerial)
          ;;
        1)
          # cancel-button
          break
          ;;
        255)
          # ESC
          break
          ;;
        esac
      done
      ;;
    e)
      return
      ;;
    esac
  done
}

###############################################################################
# Extract linux and ramdisk files from the QNAP .pat
function extractQnapFiles() {
  IMGURL="$(readConfigKey "imgurl" "${USER_CONFIG_FILE}")"
  IMGSUM="$(readConfigKey "imgsum" "${USER_CONFIG_FILE}")"

  ZIPFILE="${IMGURL##*/}"
  ZIPPATH="${PART8_PATH}/dl/${ZIPFILE}"
  IMGNAME="${ZIPFILE%.zip}"

  if [ ! -f "${ZIPPATH}" ]; then
    # If we have little disk space, clean cache folder
    if [ ${CLEARCACHE} -eq 1 ]; then
      echo "$(TEXT "Cleaning cache ...")"
      rm -rf "${PART8_PATH}/dl"
      CLEARCACHE=0
    fi
    mkdir -p "${PART8_PATH}/dl"

    printf "$(TEXT "Downloading %s ...\n")" "${ZIPFILE}"
    # Check disk space left
    SPACELEFT=$(df --block-size=1 ${PART8_PATH} 2>/dev/null | awk 'NR==2 {print $4}')
    # Discover remote file size
    FILESIZE=$(curl -skLI --connect-timeout 10 "${IMGURL}" | grep -i Content-Length | tail -n 1 | tr -d '\r\n' | awk '{print $2}')
    if [ ${FILESIZE:-0} -ge ${SPACELEFT:-0} ]; then
      # No disk space to download, change it to RAMDISK
      ZIPPATH="${TMP_PATH}/${ZIPFILE}"
    fi
    touch "${ZIPPATH}.downloading"
    STATUS=$(curl -kL --connect-timeout 10 -w "%{http_code}" "${IMGURL}" -o "${ZIPPATH}")
    RET=$?
    rm -f "${ZIPPATH}.downloading"
    if [ ${RET} -ne 0 ] || [ ${STATUS:-0} -ne 200 ]; then
      rm -f "${ZIPPATH}"
      MSG="$(printf "%s\n%s: %d:%d\n%s\n" "$(TEXT "Check internet or cache disk space.")" "$(TEXT "Error")" "${RET}" "${STATUS}" "$(TEXT "(Please via https://curl.se/libcurl/c/libcurl-errors.html check error description.)")")"
      echo -e "${MSG}" >"${LOG_FILE}"
      return 1
    fi
  else
    printf "$(TEXT "%s cached.")" "${ZIPFILE}"
  fi

  printf "$(TEXT "Checking hash of %s: ")" "${ZIPFILE}"
  if [ "$(md5sum ${ZIPPATH} | awk '{print $1}')" != "${IMGSUM}" ]; then
    rm -f ${ZIPPATH}
    echo -e "$(TEXT "md5 hash of zip not match, Please reget zip data from the version menu and try again!")" >"${LOG_FILE}"
    return 1
  fi
  echo "$(TEXT "OK")"

  echo -n "$(TEXT "Extracting zip ...")"
  rm -f "${TMP_PATH}/${IMGNAME}.img"
  unzip "${ZIPPATH}" -d "${TMP_PATH}" >"${LOG_FILE}" 2>&1
  if [ $? -ne 0 ] || [ ! -f "${TMP_PATH}/${IMGNAME}.img" ]; then
    return 1
  fi
  echo "$(TEXT "OK")"
  echo -n "$(TEXT "Encrypting img ...")"
  rm -f "${TMP_PATH}/${IMGNAME}.tar.gz"
  ${WORK_PATH}/qnaptool/PC1 d QNAPNASVERSION4 "${TMP_PATH}/${IMGNAME}.img" "${TMP_PATH}/${IMGNAME}.tar.gz" >"${LOG_FILE}" 2>&1
  if [ $? -ne 0 ] || [ ! -f "${TMP_PATH}/${IMGNAME}.tar.gz" ]; then
    return 1
  fi
  echo "$(TEXT "OK")"
  BOOTFILES=(
    bzImage bzImage.cksum bzImage.sign
    initrd.boot initrd.boot.cksum initrd.boot.sign
    qpkg.tar qpkg.tar.cksum qpkg.tar.sign
    rootfs2.bz rootfs2.bz.cksum rootfs2.bz.sign
    rootfs_ext.tgz rootfs_ext.tgz.cksum rootfs_ext.tgz.sign
  )
  echo -n "$(TEXT "Extracting tgz ...")"
  rm -rf "${UNTAR_IMG_PATH}"
  mkdir "${UNTAR_IMG_PATH}"
  tar -zxf "${TMP_PATH}/${IMGNAME}.tar.gz" -C "${UNTAR_IMG_PATH}" ${BOOTFILES[@]} >"${LOG_FILE}" 2>&1
  if [ $? -ne 0 ] || [ ! -f "${UNTAR_IMG_PATH}/initrd.boot" ]; then
    return 1
  fi
  echo "$(TEXT "OK")"
  echo -n "$(TEXT "Setting hash: ")"
  ZIMAGE_HASH="$(sha256sum ${UNTAR_IMG_PATH}/bzImage | awk '{print $1}')"
  INITRD_HASH="$(sha256sum ${UNTAR_IMG_PATH}/initrd.boot | awk '{print $1}')"
  writeConfigKey "zimage-hash" "${ZIMAGE_HASH}" "${USER_CONFIG_FILE}"
  writeConfigKey "initrd-hash" "${INITRD_HASH}" "${USER_CONFIG_FILE}"
  echo "$(TEXT "OK")"

  echo -n "$(TEXT "Copying files: ")"
  [ -d "${PART2_PATH}/boot" ] && rm -rf "${PART2_PATH}/boot"
  [ -d "${PART3_PATH}/boot" ] && rm -rf "${PART3_PATH}/boot"
  cp -rf "${UNTAR_IMG_PATH}" "${PART2_PATH}" >"${LOG_FILE}" 2>&1
  cp -rf "${UNTAR_IMG_PATH}" "${PART3_PATH}" >"${LOG_FILE}" 2>&1
  # clear
  rm -rf "${TMP_PATH}/${IMGNAME}"*
  rm -rf "${UNTAR_IMG_PATH}"
  echo "$(TEXT "OK")"
}

###############################################################################
# Where the magic happens!
# 1 - silent
function make() {
  ARCH="$(_getKernelArch)"
  KVER="$(_getKernelVer)"

  function __make() {
    if [ ! -f "${ORI_ZIMAGE_FILE}" ] || [ ! -f "${ORI_INITRD_FILE}" ]; then
      extractQnapFiles || return 1
    fi

    SIZE=256 # initrd-dsm + zImage-dsm ≈ 210M
    SPACELEFT=$(df -m ${PART8_PATH} 2>/dev/null | awk 'NR==2 {print $4}')
    ZIMAGESIZE=$(du -m ${MOD_ZIMAGE_FILE} 2>/dev/null | awk '{print $1}')
    RDGZSIZE=$(du -m ${MOD_INITRD_FILE} 2>/dev/null | awk '{print $1}')
    SPACEALL=$((${SPACELEFT:-0} + ${ZIMAGESIZE:-0} + ${RDGZSIZE:-0}))
    if [ ${SPACEALL:-0} -lt ${SIZE} ]; then
      echo -e "$(TEXT "No disk space left, please clean the cache and try again!")" >"${LOG_FILE}"
      return 1
    fi

    ${WORK_PATH}/patch.sh || {
      printf "%s\n%s\n%s:\n%s\n" "$(TEXT "Do not patched")" "$(TEXT "Please upgrade the bootloader version and try again.")" "$(TEXT "Error")" "$(cat "${LOG_FILE}")" >"${LOG_FILE}"
      return 1
    }

    rm -f ${PART1_PATH}/.build
    echo "$(TEXT "Cleaning ...")"
    rm -rf "${INITRD_PATH}"
    rm -f "${LOG_FILE}"
    echo "$(TEXT "Ready!")"
    sleep 3
    return 0
  }

  rm -f "${LOG_FILE}"
  if [ ! "${1}" = "-1" ]; then
    __make 2>&1 | DIALOG --title "$(TEXT "Main menu")" \
      --progressbox "$(TEXT "Making ... ('ctrl + c' to exit)")" 20 100
  else
    __make
  fi

  if [ -f "${LOG_FILE}" ]; then
    if [ ! "${1}" = "-1" ]; then
      DIALOG --title "$(TEXT "Error")" \
        --msgbox "$(cat ${LOG_FILE})" 0 0
    else
      cat "${LOG_FILE}"
    fi
    rm -f "${LOG_FILE}"
    return 1
  else
    return 0
  fi
}

###############################################################################
# Calls boot.sh to boot into QNAP kernel/ramdisk
function boot() {
  [ -f ${PART1_PATH}/.build ] && DIALOG --title "$(TEXT "Alert")" \
    --yesno "$(TEXT "Config changed, would you like to rebuild the loader?")" 0 0
  if [ $? -eq 0 ]; then
    make || return
  fi
  ${WORK_PATH}/boot.sh
}

###############################################################################
# Show disks information
function showDisksInfo() {
  MSG=""
  NUMPORTS=0
  [ $(lspci -d ::106 2>/dev/null | wc -l) -gt 0 ] && MSG+="\nSATA:\n"
  for PCI in $(lspci -d ::106 2>/dev/null | awk '{print $1}'); do
    NAME=$(lspci -s "${PCI}" 2>/dev/null | sed "s/\ .*://")
    MSG+="\Zb${NAME}\Zn\nPorts: "
    PORTS=$(ls -l /sys/class/scsi_host 2>/dev/null | grep "${PCI}" | awk -F'/' '{print $NF}' | sed 's/host//' | sort -n)
    for P in ${PORTS}; do
      if lsscsi -bS 2>/dev/null | awk '$3 != "0"' | grep -v - | grep -q "\[${P}:"; then
        if [ "$(cat /sys/class/scsi_host/host${P}/ahci_port_cmd 2>/dev/null)" = "0" ]; then
          MSG+="\Z1$(printf "%02d" ${P})\Zn "
        else
          MSG+="\Z2$(printf "%02d" ${P})\Zn "
        fi
      else
        MSG+="$(printf "%02d" ${P}) "
      fi
      NUMPORTS=$((${NUMPORTS} + 1))
    done
    MSG+="\n"
  done
  [ $(lspci -d ::104 2>/dev/null | wc -l) -gt 0 ] && MSG+="\nRAID:\n"
  for PCI in $(lspci -d ::104 2>/dev/null | awk '{print $1}'); do
    NAME=$(lspci -s "${PCI}" 2>/dev/null | sed "s/\ .*://")
    PORT=$(ls -l /sys/class/scsi_host 2>/dev/null | grep "${PCI}" | awk -F'/' '{print $NF}' | sed 's/host//' | sort -n)
    PORTNUM=$(lsscsi -bS 2>/dev/null | awk '$3 != "0"' | grep -v - | grep "\[${PORT}:" | wc -l)
    [ ${PORTNUM} -eq 0 ] && continue
    MSG+="\Zb${NAME}\Zn\nNumber: ${PORTNUM}\n"
    NUMPORTS=$((${NUMPORTS} + ${PORTNUM}))
  done
  [ $(lspci -d ::107 2>/dev/null | wc -l) -gt 0 ] && MSG+="\nSAS:\n"
  for PCI in $(lspci -d ::107 2>/dev/null | awk '{print $1}'); do
    NAME=$(lspci -s "${PCI}" 2>/dev/null | sed "s/\ .*://")
    PORT=$(ls -l /sys/class/scsi_host 2>/dev/null | grep "${PCI}" | awk -F'/' '{print $NF}' | sed 's/host//' | sort -n)
    PORTNUM=$(lsscsi -bS 2>/dev/null | awk '$3 != "0"' | grep -v - | grep "\[${PORT}:" | wc -l)
    [ ${PORTNUM} -eq 0 ] && continue
    MSG+="\Zb${NAME}\Zn\nNumber: ${PORTNUM}\n"
    NUMPORTS=$((${NUMPORTS} + ${PORTNUM}))
  done
  [ $(lspci -d ::100 2>/dev/null | wc -l) -gt 0 ] && MSG+="\nSCSI:\n"
  for PCI in $(lspci -d ::100 2>/dev/null | awk '{print $1}'); do
    NAME=$(lspci -s "${PCI}" 2>/dev/null | sed "s/\ .*://")
    PORTNUM=$(ls -l /sys/block/* 2>/dev/null | grep "${PCI}" | wc -l)
    [ ${PORTNUM} -eq 0 ] && continue
    MSG+="\Zb${NAME}\Zn\nNumber: ${PORTNUM}\n"
    NUMPORTS=$((${NUMPORTS} + ${PORTNUM}))
  done
  [ $(lspci -d ::101 2>/dev/null | wc -l) -gt 0 ] && MSG+="\nIDE:\n"
  for PCI in $(lspci -d ::101 2>/dev/null | awk '{print $1}'); do
    NAME=$(lspci -s "${PCI}" 2>/dev/null | sed "s/\ .*://")
    PORTNUM=$(ls -l /sys/block/* 2>/dev/null | grep "${PCI}" | wc -l)
    [ ${PORTNUM} -eq 0 ] && continue
    MSG+="\Zb${NAME}\Zn\nNumber: ${PORTNUM}\n"
    NUMPORTS=$((${NUMPORTS} + ${PORTNUM}))
  done
  [ $(ls -l /sys/class/scsi_host 2>/dev/null | grep usb | wc -l) -gt 0 ] && MSG+="\nUSB:\n"
  for PCI in $(lspci -d ::c03 2>/dev/null | awk '{print $1}'); do
    NAME=$(lspci -s "${PCI}" 2>/dev/null | sed "s/\ .*://")
    PORT=$(ls -l /sys/class/scsi_host 2>/dev/null | grep "${PCI}" | awk -F'/' '{print $NF}' | sed 's/host//' | sort -n)
    PORTNUM=$(lsscsi -bS 2>/dev/null | awk '$3 != "0"' | grep -v - | grep "\[${PORT}:" | wc -l)
    [ ${PORTNUM} -eq 0 ] && continue
    MSG+="\Zb${NAME}\Zn\nNumber: ${PORTNUM}\n"
    NUMPORTS=$((${NUMPORTS} + ${PORTNUM}))
  done
  [ $(ls -l /sys/block/mmc* | wc -l) -gt 0 ] && MSG+="\nMMC:\n"
  for PCI in $(lspci -d ::805 2>/dev/null | awk '{print $1}'); do
    NAME=$(lspci -s "${PCI}" 2>/dev/null | sed "s/\ .*://")
    PORTNUM=$(ls -l /sys/block/mmc* 2>/dev/null | grep "${PCI}" | wc -l)
    [ ${PORTNUM} -eq 0 ] && continue
    MSG+="\Zb${NAME}\Zn\nNumber: ${PORTNUM}\n"
    NUMPORTS=$((${NUMPORTS} + ${PORTNUM}))
  done
  [ $(lspci -d ::108 2>/dev/null | wc -l) -gt 0 ] && MSG+="\nNVME:\n"
  for PCI in $(lspci -d ::108 2>/dev/null | awk '{print $1}'); do
    NAME=$(lspci -s "${PCI}" 2>/dev/null | sed "s/\ .*://")
    PORT=$(ls -l /sys/class/nvme 2>/dev/null | grep "${PCI}" | awk -F'/' '{print $NF}' | sed 's/nvme//' | sort -n)
    PORTNUM=$(lsscsi -bS 2>/dev/null | awk '$3 != "0"' | grep -v - | grep "\[N:${PORT}:" | wc -l)
    [ ${PORTNUM} -eq 0 ] && continue
    MSG+="\Zb${NAME}\Zn\nNumber: ${PORTNUM}\n"
    NUMPORTS=$((${NUMPORTS} + ${PORTNUM}))
  done
  if [ $(lsblk -dpno KNAME,SUBSYSTEMS 2>/dev/null | grep 'vmbus:acpi' | wc -l) -gt 0 ]; then
    MSG+="\nVMBUS:\n"
    NAME="vmbus:acpi"
    PORTNUM=$(lsblk -dpno KNAME,SUBSYSTEMS 2>/dev/null | grep 'vmbus:acpi' | wc -l)
    [ ${PORTNUM} -eq 0 ] || {
      MSG+="\Zb${NAME}\Zn\nNumber: ${PORTNUM}\n"
      NUMPORTS=$((${NUMPORTS} + ${PORTNUM}))
    }
  fi
  MSG+="\n"
  MSG+="$(printf "$(TEXT "Total of ports: %s\n")" "${NUMPORTS}")"
  MSG+="\n"
  MSG+="$(TEXT "Ports with color \Z1red\Zn as DUMMY, color \Z2green\Zn has drive connected.")"
  [ ${NUMPORTS} -eq 0 ] && MSG="$(TEXT "No disk found!")"
  DIALOG --title "$(TEXT "Advanced")" \
    --msgbox "${MSG}" 0 0
  return
}

###############################################################################
# Format disk
function formatDisks() {
  rm -f "${TMP_PATH}/opts"
  while read -r KNAME ID SIZE TYPE PKNAME; do
    [ "${KNAME}" = "N/A" ] || [ "${SIZE:0:1}" = "0" ] && continue
    [ "${KNAME:0:7}" = "/dev/md" ] && continue
    [ "${KNAME}" = "${LOADER_DISK}" ] || [ "${PKNAME}" = "${LOADER_DISK}" ] && continue
    printf "\"%s\" \"%-6s %-4s %s\" \"off\"\n" "${KNAME}" "${SIZE}" "${TYPE}" "${ID}" >>"${TMP_PATH}/opts"
  done <<<$(lsblk -Jpno KNAME,ID,SIZE,TYPE,PKNAME 2>/dev/null | sed 's|null|"N/A"|g' | jq -r '.blockdevices[] | "\(.kname) \(.id) \(.size) \(.type) \(.pkname)"' 2>/dev/null)
  if [ ! -f "${TMP_PATH}/opts" ]; then
    DIALOG --title "$(TEXT "Advanced")" \
      --msgbox "$(TEXT "No disk found!")" 0 0
    return
  fi
  DIALOG --title "$(TEXT "Advanced")" \
    --checklist "$(TEXT "Advanced")" 0 0 0 --file "${TMP_PATH}/opts" \
    2>${TMP_PATH}/resp
  [ $? -ne 0 ] && return
  RESP=$(cat "${TMP_PATH}/resp")
  [ -z "${RESP}" ] && return
  DIALOG --title "$(TEXT "Advanced")" \
    --yesno "$(TEXT "Warning:\nThis operation is irreversible. Please backup important data. Do you want to continue?")" 0 0
  [ $? -ne 0 ] && return
  if [ $(ls /dev/md[0-9]* 2>/dev/null | wc -l) -gt 0 ]; then
    DIALOG --title "$(TEXT "Advanced")" \
      --yesno "$(TEXT "Warning:\nThe current hds is in raid, do you still want to format them?")" 0 0
    [ $? -ne 0 ] && return
    for I in $(ls /dev/md[0-9]* 2>/dev/null); do
      mdadm -S "${I}" >/dev/null 2>&1
    done
  fi
  for I in ${RESP}; do
    if [ "${I:0:8}" = "/dev/mmc" ]; then
      echo y | mkfs.ext4 -T largefile4 -E nodiscard "${I}"
    else
      echo y | mkfs.ext4 -T largefile4 "${I}"
    fi
  done 2>&1 | DIALOG --title "$(TEXT "Advanced")" \
    --progressbox "$(TEXT "Formatting ...")" 20 100
  DIALOG --title "$(TEXT "Advanced")" \
    --msgbox "$(TEXT "Formatting is complete.")" 0 0
  return
}

###############################################################################
# Choose a language
function languageMenu() {
  rm -f "${TMP_PATH}/menu"
  while read -r L; do
    A="$(echo "$(strings "${WORK_PATH}/lang/${L}/LC_MESSAGES/qr.mo" 2>/dev/null | grep "Last-Translator" | sed "s/Last-Translator://")")"
    echo "${L} \"${A:-"anonymous"}\"" >>"${TMP_PATH}/menu"
  done <<<$(ls ${WORK_PATH}/lang/*/LC_MESSAGES/qr.mo 2>/dev/null | sort | sed -E 's/.*\/lang\/(.*)\/LC_MESSAGES\/qr\.mo$/\1/')

  DIALOG --title "$(TEXT "Settings")" \
    --default-item "${LAYOUT}" --menu "$(TEXT "Choose a language")" 0 0 20 --file "${TMP_PATH}/menu" \
    2>${TMP_PATH}/resp
  [ $? -ne 0 ] && return
  resp=$(cat ${TMP_PATH}/resp 2>/dev/null)
  [ -z "${resp}" ] && return
  LANGUAGE=${resp}
  echo "${LANGUAGE}.UTF-8" >${PART1_PATH}/.locale
  export LC_ALL="${LANGUAGE}.UTF-8"
}

###############################################################################
# Choose a timezone
function timezoneMenu() {
  OPTIONS="$(find /usr/share/zoneinfo/right -type f | cut -d '/' -f 6- | sort | uniq | xargs)"
  DIALOG --title "$(TEXT "Settings")" \
    --default-item "${LAYOUT}" --no-items --menu "$(TEXT "Choose a timezone")" 0 0 20 ${OPTIONS} \
    2>${TMP_PATH}/resp
  [ $? -ne 0 ] && return
  resp=$(cat ${TMP_PATH}/resp 2>/dev/null)
  [ -z "${resp}" ] && return
  TIMEZONE=${resp}
  echo "${TIMEZONE}" >${PART1_PATH}/.timezone
  ln -sf "/usr/share/zoneinfo/right/${TIMEZONE}" /etc/localtime
}

###############################################################################
# Choose a keymap
function keymapMenu() {
  OPTIONS="$(ls /usr/share/keymaps/i386 2>/dev/null | grep -v include)"
  DIALOG --title "$(TEXT "Settings")" \
    --default-item "${LAYOUT}" --no-items --menu "$(TEXT "Choose a layout")" 0 0 20 ${OPTIONS} \
    2>${TMP_PATH}/resp
  [ $? -ne 0 ] && return
  LAYOUT="$(cat ${TMP_PATH}/resp)"
  OPTIONS="$(find /usr/share/keymaps/i386/${LAYOUT} -maxdepth 1 -type f -name "*.map.gz" -exec basename {} .map.gz \; | sort)"
  DIALOG --title "$(TEXT "Settings")" \
    --default-item "${KEYMAP}" --no-items --menu "$(TEXT "Choice a keymap")" 0 0 20 ${OPTIONS} \
    2>${TMP_PATH}/resp
  [ $? -ne 0 ] && return
  resp=$(cat ${TMP_PATH}/resp 2>/dev/null)
  [ -z "${resp}" ] && return
  KEYMAP=${resp}
  writeConfigKey "layout" "${LAYOUT}" "${USER_CONFIG_FILE}"
  writeConfigKey "keymap" "${KEYMAP}" "${USER_CONFIG_FILE}"
  loadkeys /usr/share/keymaps/i386/${LAYOUT}/${KEYMAP}.map.gz
}

###############################################################################
# Permits user edit the grub.cfg
function editModelConf() {
  mkdir -p "${INITRD_PATH}"
  (
    cd "${INITRD_PATH}"
    cat "${MOD_INITRD_FILE}" | cpio -idm >/dev/null
  )
  MODEL_CONF="${INITRD_PATH}/etc/model.conf"
  if [ ! -f "${MODEL_CONF}" ]; then
    DIALOG --title "$(TEXT "Error")" \
      --msgbox "$(TEXT "model.conf not found!")" 0 0
    return 1
  fi
  while true; do
    DIALOG --title "$(TEXT "Edit with caution")" \
      --editbox "${MODEL_CONF}" 0 0 2>"${TMP_PATH}/model.conf"
    [ $? -ne 0 ] && return
    cp -f "${TMP_PATH}/model.conf" "${MODEL_CONF}"
    dos2unix "${MODEL_CONF}"
    (
      cd "${INITRD_PATH}"
      find . 2>/dev/null | cpio -o -H newc >"${MOD_INITRD_FILE}"
    ) >/dev/null 2>"${LOG_FILE}" || dieLog
    break
  done
  rm -rf "${INITRD_PATH}"
}

###############################################################################
# Permits user edit the user config
function editUserConfig() {
  while true; do
    DIALOG --title "$(TEXT "Edit with caution")" \
      --editbox "${USER_CONFIG_FILE}" 0 0 2>"${TMP_PATH}/userconfig"
    [ $? -ne 0 ] && return
    mv -f "${TMP_PATH}/userconfig" "${USER_CONFIG_FILE}"
    dos2unix "${USER_CONFIG_FILE}"
    ERRORS=$(checkConfigFile "${USER_CONFIG_FILE}")
    [ $? -eq 0 ] && break
    DIALOG --title "$(TEXT "Settings")" \
      --msgbox "${ERRORS}" 0 0
  done
  OLDMODEL=${MODEL}
  OLDPRODUCTVER=${PRODUCTVER}
  OLDBUILDNUM=${BUILDNUM}
  MODEL="$(readConfigKey "model" "${USER_CONFIG_FILE}")"
  PRODUCTVER="$(readConfigKey "productver" "${USER_CONFIG_FILE}")"
  BUILDNUM="$(readConfigKey "buildnum" "${USER_CONFIG_FILE}")"
  SN="$(readConfigKey "sn" "${USER_CONFIG_FILE}")"

  if [ "${MODEL}" != "${OLDMODEL}" ] || [ "${PRODUCTVER}" != "${OLDPRODUCTVER}" ] || [ "${BUILDNUM}" != "${OLDBUILDNUM}" ]; then
    # Remove old files
    rm -f "${MOD_ZIMAGE_FILE}"
    rm -f "${MOD_INITRD_FILE}"
  fi
  touch ${PART1_PATH}/.build
}

###############################################################################
# Permits user edit the grub.cfg
function editGrubCfg() {
  while true; do
    DIALOG --title "$(TEXT "Edit with caution")" \
      --editbox "${USER_GRUB_CONFIG}" 0 0 2>"${TMP_PATH}/usergrub.cfg"
    [ $? -ne 0 ] && return
    mv -f "${TMP_PATH}/usergrub.cfg" "${USER_GRUB_CONFIG}"
    dos2unix "${USER_GRUB_CONFIG}"
    break
  done
}

###############################################################################
# Try to recovery a QNAP already installed
function tryRecoveryQNAP() {
  DIALOG --title "$(TEXT "Advanced")" \
    --msgbox "$(TEXT "This function has not yet been implemented, so stay tuned!")" 0 0
  return 0
}

###############################################################################
# Clone bootloader disk
function cloneBootloaderDisk() {
  rm -f "${TMP_PATH}/opts"
  while read -r KNAME ID SIZE PKNAME; do
    [ "${KNAME}" = "N/A" ] || [ "${SIZE:0:1}" = "0" ] && continue
    [ "${KNAME}" = "${LOADER_DISK}" ] || [ "${PKNAME}" = "${LOADER_DISK}" ] && continue
    printf "\"%s\" \"%-6s %s\" \"off\"\n" "${KNAME}" "${SIZE}" "${ID}" >>"${TMP_PATH}/opts"
  done <<<$(lsblk -Jdpno KNAME,ID,SIZE,PKNAME 2>/dev/null | sed 's|null|"N/A"|g' | jq -r '.blockdevices[] | "\(.kname) \(.id) \(.size) \(.pkname)"' 2>/dev/null)

  if [ ! -f "${TMP_PATH}/opts" ]; then
    DIALOG --title "$(TEXT "Settings")" \
      --msgbox "$(TEXT "No disk found!")" 0 0
    return
  fi

  DIALOG --title "$(TEXT "Settings")" \
    --radiolist "$(TEXT "Choose a disk to clone to")" 0 0 0 --file "${TMP_PATH}/opts" \
    2>${TMP_PATH}/resp
  [ $? -ne 0 ] && return
  RESP=$(cat "${TMP_PATH}/resp")

  if [ -z "${RESP}" ]; then
    DIALOG --title "$(TEXT "Settings")" \
      --msgbox "$(TEXT "No disk selected!")" 0 0
    return
  fi

  SIZE=$(df -m "${RESP}" 2>/dev/null | awk 'NR==2 {print $2}')
  if [ ${SIZE:-0} -lt 1024 ]; then
    DIALOG --title "$(TEXT "Settings")" \
      --msgbox "$(printf "$(TEXT "Disk %s size is less than 1GB and cannot be cloned!")" "${RESP}")" 0 0
    return
  fi

  MSG="$(printf "$(TEXT "Warning:\nDisk %s will be formatted and written to the bootloader. Please confirm that important data has been backed up. \nDo you want to continue?")" "${RESP}")"
  DIALOG --title "$(TEXT "Settings")" \
    --yesno "${MSG}" 0 0
  [ $? -ne 0 ] && return

  (
    rm -f "${LOG_FILE}"
    rm -rf "${PART8_PATH}/dl"
    CLEARCACHE=0

    gzip -dc "${WORK_PATH}/grub.img.gz" | dd of="${RESP}" bs=1M conv=fsync status=progress
    hdparm -z "${RESP}" # reset disk cache
    fdisk -l "${RESP}"
    sleep 1

    NEW_BLDISK_P1="$(lsblk "${RESP}" -pno KNAME,LABEL 2>/dev/null | grep -v 'QTS_BOOT_' | grep 'QTS_BOOT' | awk '{print $1}')"
    NEW_BLDISK_P2="$(lsblk "${RESP}" -pno KNAME,LABEL 2>/dev/null | grep 'QTS_BOOT_PART2' | awk '{print $1}')"
    NEW_BLDISK_P3="$(lsblk "${RESP}" -pno KNAME,LABEL 2>/dev/null | grep 'QTS_BOOT_PART3' | awk '{print $1}')"
    NEW_BLDISK_P5="$(lsblk "${RESP}" -pno KNAME,LABEL 2>/dev/null | grep 'QTS_BOOT_PART5' | awk '{print $1}')"
    NEW_BLDISK_P8="$(lsblk "${RESP}" -pno KNAME,LABEL 2>/dev/null | grep 'QR8_BOOTLOADER' | awk '{print $1}')"
    #SIZEOFDISK=$(cat /sys/block/${RESP/\/dev\//}/size)
    #ENDSECTOR=$(($(fdisk -l ${RESP} | grep "${NEW_BLDISK_P3}" | awk '{print $3}') + 1))

    #if [ ${SIZEOFDISK}0 -ne ${ENDSECTOR}0 ]; then
    #  if [ -f "/mnt/p1/.noresize" ] || [ ${SIZEOFDISK:-0} -gt $((32 * 1024 * 1024 * 2)) ]; then
    #    # Create partition 4 with remaining space
    #    echo -e "\033[1;36mCreating partition 4 with remaining space.\033[0m"
    #    echo -e "n\n\n\n\n\nw" | fdisk "${RESP}" >/dev/null 2>&1
    #    PART4="${RESP}4"
    #    mkfs.ext4 -F "${PART4}" # mkfs.ext4 -F -L "QR8_BOOTLOADER" "${PART4}"
    #  else
    #    echo -e "\033[1;36mResizing ${NEW_BLDISK_P3}\033[0m"
    #    echo -e "d\n\nn\n\n\n\n\nn\nw" | fdisk "${RESP}" >/dev/null 2>&1
    #    resize2fs "${NEW_BLDISK_P3}"
    #    fdisk -l "${RESP}"
    #  fi
    #fi

    function __umountNewBlDisk() {
      umount "${TMP_PATH}/sdX1" 2>/dev/null
      umount "${TMP_PATH}/sdX2" 2>/dev/null
      umount "${TMP_PATH}/sdX3" 2>/dev/null
      umount "${TMP_PATH}/sdX5" 2>/dev/null
      umount "${TMP_PATH}/sdX8" 2>/dev/null
    }

    for i in 1 2 3 5 8; do
      rm -rf "${TMP_PATH}/sdX${i}"
      mkdir -p "${TMP_PATH}/sdX${i}"
      PART_NAME="$(eval "echo \${NEW_BLDISK_P${i}}")"
      mount "${PART_NAME}" "${TMP_PATH}/sdX${i}" || {
        printf "$(TEXT "Can't mount %s.")" "${PART_NAME}" >"${LOG_FILE}"
        __umountNewBlDisk
        break 2
      }
    done

    SIZEOLD1="$(du -sm "${PART1_PATH}" 2>/dev/null | awk '{print $1}')"
    SIZEOLD2="$(du -sm "${PART2_PATH}" 2>/dev/null | awk '{print $1}')"
    SIZEOLD3="$(du -sm "${PART3_PATH}" 2>/dev/null | awk '{print $1}')"
    SIZEOLD5="$(du -sm "${PART5_PATH}" 2>/dev/null | awk '{print $1}')"
    SIZEOLD8="$(du -sm "${PART8_PATH}" 2>/dev/null | awk '{print $1}')"
    SIZENEW1="$(df -m "${NEW_BLDISK_P1}" 2>/dev/null | awk 'NR==2 {print $4}')"
    SIZENEW2="$(df -m "${NEW_BLDISK_P2}" 2>/dev/null | awk 'NR==2 {print $4}')"
    SIZENEW3="$(df -m "${NEW_BLDISK_P3}" 2>/dev/null | awk 'NR==2 {print $4}')"
    SIZENEW5="$(df -m "${NEW_BLDISK_P5}" 2>/dev/null | awk 'NR==2 {print $4}')"
    SIZENEW8="$(df -m "${NEW_BLDISK_P8}" 2>/dev/null | awk 'NR==2 {print $4}')"

    if [ ${SIZEOLD1:-0} -ge ${SIZENEW1:-0} ] || [ ${SIZEOLD2:-0} -ge ${SIZENEW2:-0} ] || [ ${SIZEOLD3:-0} -ge ${SIZENEW3:-0} ] || [ ${SIZEOLD5:-0} -ge ${SIZENEW5:-0} ] || [ ${SIZEOLD8:-0} -ge ${SIZENEW8:-0} ]; then
      MSG="$(TEXT "Cloning failed due to insufficient remaining disk space on the selected hard drive.")"
      echo "${MSG}" >"${LOG_FILE}"
      __umountNewBlDisk
      break
    fi
    for i in 1 2 3 5 8; do
      PART_NAME="$(eval "echo \${PART${i}_PATH}")"
      cp -vrf "${PART_NAME}/". "${TMP_PATH}/sdX${i}/" || {
        PART_NAME="$(eval "echo \${NEW_BLDISK_P${i}}")"
        printf "$(TEXT "Can't copy to %s.")" "${PART_NAME}" >"${LOG_FILE}"
        __umountNewBlDisk
        break 2
      }
    done
    sync
    __umountNewBlDisk
    sleep 3
  ) 2>&1 | DIALOG --title "$(TEXT "Settings")" \
    --progressbox "$(TEXT "Cloning ...")" 20 100

  if [ -f "${LOG_FILE}" ]; then
    DIALOG --title "$(TEXT "Settings")" \
      --msgbox "$(cat ${LOG_FILE})" 0 0
  else
    DIALOG --title "$(TEXT "Settings")" \
      --msgbox "$(printf "$(TEXT "Bootloader has been cloned to disk %s, please remove the current bootloader disk!\nReboot?")" "${RESP}")" 0 0
    rebootTo config
  fi
  return
}

###############################################################################
# System Environment Report
function systemReport() {
  data="$(inxi -c 0 -F 2>/dev/null)"

  DIALOG --title "$(TEXT "Settings")" \
    --yes-label "$(TEXT "Download")" --no-label "$(TEXT "Cancel")" \
    --yesno "${data}" 0 0
  [ $? -ne 0 ] && return

  inxi -c 0 -F >"${TMP_PATH}/system.txt" 2>/dev/null
  if [ -z "${SSH_TTY}" ]; then # web
    mv -f "${TMP_PATH}/system.txt" "/var/www/data/system.txt"
    URL="http://$(getIP)/system.txt"
    MSG="$(printf "$(TEXT "Please via %s to download the system.txt.")" "${URL}")"
    DIALOG --title "$(TEXT "Settings")" \
      --msgbox "${MSG}" 0 0
  else
    sz -be -B 536870912 "${TMP_PATH}/system.txt"
  fi
  return
}

###############################################################################
# Report bugs to the author
function reportBugs() {
  rm -rf "${TMP_PATH}/logs" "${TMP_PATH}/logs.tar.gz"
  MSG=""
  SYSLOG=0
  DSMROOTS="$(findDSMRoot)"
  if [ -n "${DSMROOTS}" ]; then
    mkdir -p "${TMP_PATH}/mdX"
    for I in ${DSMROOTS}; do
      fixDSMRootPart "${I}"
      mount -t ext4 "${I}" "${TMP_PATH}/mdX"
      [ $? -ne 0 ] && continue
      mkdir -p "${TMP_PATH}/logs/md0/log"
      cp -rf ${TMP_PATH}/mdX/.log.junior "${TMP_PATH}/logs/md0" 2>/dev/null
      cp -rf ${TMP_PATH}/mdX/var/log/messages ${TMP_PATH}/mdX/var/log/*.log "${TMP_PATH}/logs/md0/log" 2>/dev/null
      SYSLOG=1
      umount "${TMP_PATH}/mdX"
    done
    rm -rf "${TMP_PATH}/mdX"
  fi
  MSG+=$([ ${SYSLOG} -eq 1 ] && echo "$(TEXT "Find the system logs!\n")" || echo "$(TEXT "Not Find system logs!\n")")

  PSTORE=0
  if [ -n "$(ls /sys/fs/pstore 2>/dev/null)" ]; then
    mkdir -p "${TMP_PATH}/logs/pstore"
    cp -rf /sys/fs/pstore/* "${TMP_PATH}/logs/pstore" 2>/dev/null
    [ -n "$(ls /sys/fs/pstore/*.z 2>/dev/null)" ] && zlib-flate -uncompress </sys/fs/pstore/*.z >"${TMP_PATH}/logs/pstore/ps.log" 2>/dev/null
    PSTORE=1
  fi
  MSG+=$([ ${PSTORE} -eq 1 ] && echo "$(TEXT "Find the pstore logs!\n")" || echo "$(TEXT "Not Find pstore logs!\n")")

  ADDONS=0
  if [ -d "${PART1_PATH}/logs" ]; then
    mkdir -p "${TMP_PATH}/logs/addons"
    cp -rf "${PART1_PATH}/logs"/* "${TMP_PATH}/logs/addons" 2>/dev/null
    ADDONS=1
  fi
  if [ ${ADDONS} -eq 1 ]; then
    MSG+="$(TEXT "Find the addons logs!\n")"
  else
    MSG+="$(TEXT "Not Find addons logs!\n")"
    MSG+="$(TEXT "Please do as follows:\n")"
    MSG+="$(TEXT " 1. Add dbgutils in addons and rebuild.\n")"
    MSG+="$(TEXT " 2. Wait 10 minutes after booting.\n")"
    MSG+="$(TEXT " 3. Reboot into QR and go to this option.\n")"
  fi

  if [ -n "$(ls -A ${TMP_PATH}/logs 2>/dev/null)" ]; then
    cp -f "${USER_CONFIG_FILE}" "${TMP_PATH}/logs/user-config.yml" 2>/dev/null
    sed -i "s/^sn:.*/sn: \"\*\*\*\*\*\*\*\*\*\*\"/g" "${TMP_PATH}/logs/user-config.yml"
    inxi -c 0 -F >"${TMP_PATH}/logs/system.txt" 2>/dev/null
    tar -czf "${TMP_PATH}/logs.tar.gz" -C "${TMP_PATH}" logs
    if [ -z "${SSH_TTY}" ]; then # web
      mv -f "${TMP_PATH}/logs.tar.gz" "/var/www/data/logs.tar.gz"
      URL="http://$(getIP)/logs.tar.gz"
      MSG+="$(printf "$(TEXT "Please via %s to download the logs,\nAnd go to github to create an issue and upload the logs.\n")" "${URL}")"
    else
      sz -be -B 536870912 "${TMP_PATH}/logs.tar.gz"
      MSG+="$(TEXT "Please go to github to create an issue and upload the logs.\n")"
    fi
  fi
  DIALOG --title "$(TEXT "Settings")" \
    --msgbox "${MSG}" 0 0
}

###############################################################################
# Install development tools
function InstallDevTools() {
  DIALOG --title "$(TEXT "Settings")" \
    --yesno "$(TEXT "This option only installs opkg package management, allowing you to install more tools for use and debugging. Do you want to continue?")" 0 0
  [ $? -ne 0 ] && return
  rm -f "${LOG_FILE}"
  while true; do
    wget http://bin.entware.net/x64-k3.2/installer/generic.sh -O "${TMP_PATH}/generic.sh" >"${LOG_FILE}"
    [ $? -ne 0 ] || [ ! -f "${TMP_PATH}/generic.sh" ] && break
    chmod +x "${TMP_PATH}/generic.sh"
    ${TMP_PATH}/generic.sh 2>"${LOG_FILE}"
    [ $? -ne 0 ] && break
    opkg update 2>"${LOG_FILE}"
    [ $? -ne 0 ] && break
    rm -f "${TMP_PATH}/generic.sh" "${LOG_FILE}"
    break
  done 2>&1 | DIALOG --title "$(TEXT "Settings")" \
    --progressbox "$(TEXT "opkg installing ...")" 20 100
  MSG=$([ -f "${LOG_FILE}" ] && printf "%s\n%s:\n%s\n" "$(TEXT "opkg install failed.")" "$(TEXT "Error")" "$(cat "${DTC_ERRLOG}")" || echo "$(TEXT "opkg install complete.")")
  DIALOG --title "$(TEXT "Settings")" \
    --msgbox "${MSG}" 0 0
  return
}

###############################################################################
# Save modifications of '/opt/qr'
function savemodqr() {
  DIALOG --title "$(TEXT "Settings")" \
    --yesno "$(TEXT "Warning:\nDo not terminate midway, otherwise it may cause damage to the QR. Do you want to continue?")" 0 0
  [ $? -ne 0 ] && return

  DIALOG --title "$(TEXT "Settings")" \
    --infobox "$(TEXT "Saving ...\n(It usually takes 5-10 minutes, please be patient and wait.)")" 0 0
  RDXZ_PATH="${TMP_PATH}/rdxz_tmp"
  rm -rf "${RDXZ_PATH}"
  mkdir -p "${RDXZ_PATH}"
  INITRD_FORMAT=$(file -b --mime-type "${QR_RAMDISK_FILE}")

  case "${INITRD_FORMAT}" in
  *'x-cpio'*) (cd "${RDXZ_PATH}" && cpio -idm <"${QR_RAMDISK_FILE}") >/dev/null 2>&1 ;;
  *'x-xz'*) (cd "${RDXZ_PATH}" && xz -dc "${QR_RAMDISK_FILE}" | cpio -idm) >/dev/null 2>&1 ;;
  *'x-lz4'*) (cd "${RDXZ_PATH}" && lz4 -dc "${QR_RAMDISK_FILE}" | cpio -idm) >/dev/null 2>&1 ;;
  *'x-lzma'*) (cd "${RDXZ_PATH}" && lzma -dc "${QR_RAMDISK_FILE}" | cpio -idm) >/dev/null 2>&1 ;;
  *'x-bzip2'*) (cd "${RDXZ_PATH}" && bzip2 -dc "${QR_RAMDISK_FILE}" | cpio -idm) >/dev/null 2>&1 ;;
  *'gzip'*) (cd "${RDXZ_PATH}" && gzip -dc "${QR_RAMDISK_FILE}" | cpio -idm) >/dev/null 2>&1 ;;
  *'zstd'*) (cd "${RDXZ_PATH}" && zstd -dc "${QR_RAMDISK_FILE}" | cpio -idm) >/dev/null 2>&1 ;;
  *) ;;
  esac

  if [ -z "$(ls -A "$RDXZ_PATH")" ]; then
    DIALOG --title "$(TEXT "Settings")" \
      --msgbox "$(TEXT "initrd-qr file format error!")" 0 0
    return
  fi
  rm -rf "${RDXZ_PATH}/opt/qr"
  cp -rpf "$(dirname ${WORK_PATH})" "${RDXZ_PATH}/" 2>/dev/null
  cp -apf "/root/"{.bashrc,.dialogrc} "${RDXZ_PATH}/root/" 2>/dev/null

  RDSIZE=$(du -sb ${RDXZ_PATH} 2>/dev/null | awk '{print $1}')
  case "${INITRD_FORMAT}" in
  *'x-cpio'*) (cd "${RDXZ_PATH}" && find . 2>/dev/null | cpio -o -H newc -R root:root >"${QR_RAMDISK_FILE}") >/dev/null 2>&1 ;;
  *'x-xz'*) (cd "${RDXZ_PATH}" && find . 2>/dev/null | cpio -o -H newc -R root:root | xz -9 -C crc32 -c - >"${QR_RAMDISK_FILE}") >/dev/null 2>&1 ;;
  *'x-lz4'*) (cd "${RDXZ_PATH}" && find . 2>/dev/null | cpio -o -H newc -R root:root | lz4 -9 -l -c - >"${QR_RAMDISK_FILE}") >/dev/null 2>&1 ;;
  *'x-lzma'*) (cd "${RDXZ_PATH}" && find . 2>/dev/null | cpio -o -H newc -R root:root | lzma -9 -c - >"${QR_RAMDISK_FILE}") >/dev/null 2>&1 ;;
  *'x-bzip2'*) (cd "${RDXZ_PATH}" && find . 2>/dev/null | cpio -o -H newc -R root:root | bzip2 -9 -c - >"${QR_RAMDISK_FILE}") >/dev/null 2>&1 ;;
  *'gzip'*) (cd "${RDXZ_PATH}" && find . 2>/dev/null | cpio -o -H newc -R root:root | gzip -9 -c - >"${QR_RAMDISK_FILE}") >/dev/null 2>&1 ;;
  *'zstd'*) (cd "${RDXZ_PATH}" && find . 2>/dev/null | cpio -o -H newc -R root:root | zstd -19 -T0 -f -c - >"${QR_RAMDISK_FILE}") >/dev/null 2>&1 ;;
  *) ;;
  esac

  rm -rf "${RDXZ_PATH}"
  DIALOG --title "$(TEXT "Settings")" \
    --msgbox "$(TEXT "Save is complete.")" 0 0
  return
}

###############################################################################
# Set static IP
function setStaticIP() {
  ETHX=$(ls /sys/class/net/ 2>/dev/null | grep -v lo) || true
  for N in ${ETHX}; do
    MACR="$(cat /sys/class/net/${N}/address 2>/dev/null | sed 's/://g')"
    IPR="$(readConfigKey "network.${MACR}" "${USER_CONFIG_FILE}")"
    IFS='/' read -r -a IPRA <<<"${IPR}"

    MSG="$(printf "$(TEXT "Set to %s: (Delete if empty)")" "${N}(${MACR})")"
    while true; do
      DIALOG --title "$(TEXT "Settings")" \
        --form "${MSG}" 10 60 4 "address" 1 1 "${IPRA[0]}" 1 9 36 16 "netmask" 2 1 "${IPRA[1]}" 2 9 36 16 "gateway" 3 1 "${IPRA[2]}" 3 9 36 16 "dns" 4 1 "${IPRA[3]}" 4 9 36 16 \
        2>"${TMP_PATH}/resp"
      RET=$?
      case ${RET} in
      0)
        # ok-button
        address="$(sed -n '1p' "${TMP_PATH}/resp" 2>/dev/null)"
        netmask="$(sed -n '2p' "${TMP_PATH}/resp" 2>/dev/null)"
        gateway="$(sed -n '3p' "${TMP_PATH}/resp" 2>/dev/null)"
        dnsname="$(sed -n '4p' "${TMP_PATH}/resp" 2>/dev/null)"
        (
          if [ -z "${address}" ]; then
            if [ -n "$(readConfigKey "network.${MACR}" "${USER_CONFIG_FILE}")" ]; then
              if [ "1" = "$(cat /sys/class/net/${N}/carrier 2>/dev/null)" ]; then
                ip addr flush dev ${N}
              fi
              deleteConfigKey "network.${MACR}" "${USER_CONFIG_FILE}"
              IP="$(getIP)"
              sleep 1
            fi
          else
            if [ "1" = "$(cat /sys/class/net/${N}/carrier 2>/dev/null)" ]; then
              ip addr flush dev ${N}
              ip addr add ${address}/${netmask:-"255.255.255.0"} dev ${N}
              if [ -n "${gateway}" ]; then
                ip route add default via ${gateway} dev ${N}
              fi
              if [ -n "${dnsname:-${gateway}}" ]; then
                sed -i "/nameserver ${dnsname:-${gateway}}/d" /etc/resolv.conf
                echo "nameserver ${dnsname:-${gateway}}" >>/etc/resolv.conf
              fi
            fi
            writeConfigKey "network.${MACR}" "${address}/${netmask}/${gateway}/${dnsname}" "${USER_CONFIG_FILE}"
            IP="$(getIP)"
            sleep 1
          fi
          touch ${PART1_PATH}/.build
        ) 2>&1 | DIALOG --title "$(TEXT "Settings")" \
          --progressbox "$(TEXT "Setting ...")" 20 100
        break
        ;;
      1)
        # cancel-button
        break
        ;;
      255)
        # ESC
        break 2
        ;;
      esac
    done
  done
}

###############################################################################
# Set wireless account
function setWirelessAccount() {
  DIALOG --title "$(TEXT "Settings")" \
    --infobox "$(TEXT "Scanning ...")" 0 0
  ITEM=$(iw wlan0 scan 2>/dev/null | grep SSID: | awk '{print $2}')
  MSG=""
  MSG+="$(TEXT "Scanned SSIDs:\n")"
  for I in $(iw wlan0 scan 2>/dev/null | grep SSID: | awk '{print $2}'); do MSG+="${I}\n"; done
  LINENUM=$(($(echo -e "${MSG}" | wc -l) + 8))
  while true; do
    SSID=$(cat ${PART1_PATH}/wpa_supplicant.conf 2>/dev/null | grep -i SSID | cut -d'=' -f2)
    PSK=$(cat ${PART1_PATH}/wpa_supplicant.conf 2>/dev/null | grep -i PSK | cut -d'=' -f2)
    SSID="${SSID//\"/}"
    PSK="${PSK//\"/}"
    DIALOG --title "$(TEXT "Settings")" \
      --form "${MSG}" ${LINENUM:-16} 70 2 "SSID" 1 1 "${SSID}" 1 7 58 0 " PSK" 2 1 "${PSK}" 2 7 58 0 \
      2>"${TMP_PATH}/resp"
    RET=$?
    case ${RET} in
    0)
      # ok-button
      SSID="$(sed -n '1p' "${TMP_PATH}/resp" 2>/dev/null)"
      PSK="$(sed -n '2p' "${TMP_PATH}/resp" 2>/dev/null)"
      (
        ETHX=$(ls /sys/class/net/ 2>/dev/null | grep wlan) || true
        if [ -z "${SSID}" ]; then
          rm -f ${PART1_PATH}/wpa_supplicant.conf
          for N in ${ETHX}; do
            connectwlanif "${N}" 0 && sleep 1
          done
        else
          rm -f ${PART1_PATH}/wpa_supplicant.conf
          echo "ctrl_interface=/var/run/wpa_supplicant" >>${PART1_PATH}/wpa_supplicant.conf
          echo "update_config=1" >>${PART1_PATH}/wpa_supplicant.conf
          echo "network={" >>${PART1_PATH}/wpa_supplicant.conf
          echo "        ssid=\"${SSID}\"" >>${PART1_PATH}/wpa_supplicant.conf
          echo "        psk=\"${PSK}\"" >>${PART1_PATH}/wpa_supplicant.conf
          echo "}" >>${PART1_PATH}/wpa_supplicant.conf

          for N in ${ETHX}; do
            connectwlanif "${N}" 1 && sleep 1
            MACR="$(cat /sys/class/net/${N}/address 2>/dev/null | sed 's/://g')"
            IPR="$(readConfigKey "network.${MACR}" "${USER_CONFIG_FILE}")"
            if [ -n "${IPR}" ]; then
              ip addr add ${IPC}/24 dev ${N}
              sleep 1
            fi
          done
        fi
      ) 2>&1 | DIALOG --title "$(TEXT "Settings")" \
        --progressbox "$(TEXT "Setting ...")" 20 100
      break
      ;;
    1)
      # cancel-button
      break
      ;;
    255)
      # ESC
      break
      ;;
    esac
  done
  return
}

###############################################################################
# Set proxy
# $1 - KEY
function setProxy() {
  local RET=1
  local PROXY=$(readConfigKey "${1}" "${USER_CONFIG_FILE}")
  while true; do
    [ "${1}" = "global_proxy" ] && EG="http://192.168.1.1:7981/" || EG="https://mirror.ghproxy.com/"
    DIALOG --title "$(TEXT "Settings")" \
      --inputbox "$(printf "$(TEXT "Please enter a proxy server url.(e.g., %s)")" "${EG}")" 0 70 "${PROXY}" \
      2>${TMP_PATH}/resp
    RET=$?
    [ ${RET} -ne 0 ] && break
    PROXY=$(cat ${TMP_PATH}/resp)
    if [ -z "${PROXY}" ]; then
      break
    elif echo "${PROXY}" | grep -Eq "^(https?|socks5)://[^\s/$.?#].[^\s]*$"; then
      break
    else
      DIALOG --title "$(TEXT "Settings")" \
        --yesno "$(TEXT "Invalid proxy server url, continue?")" 0 0
      RET=$?
      [ ${RET} -eq 0 ] && break
    fi
  done
  [ ${RET} -ne 0 ] && return

  if [ -z "${PROXY}" ]; then
    deleteConfigKey "${1}" "${USER_CONFIG_FILE}"
    if [ "${1}" = "global_proxy" ]; then
      unset http_proxy
      unset https_proxy
    fi
  else
    writeConfigKey "${1}" "${PROXY}" "${USER_CONFIG_FILE}"
    if [ "${1}" = "global_proxy" ]; then
      export http_proxy="${PROXY}"
      export https_proxy="${PROXY}"
    fi
  fi
  return
}

###############################################################################
# Change root password
function changePassword() {
  DIALOG --title "$(TEXT "Settings")" \
    --inputbox "$(TEXT "New password: (Empty for default value 'qr')")" 0 70 \
    2>${TMP_PATH}/resp
  [ $? -ne 0 ] && return
  DIALOG --title "$(TEXT "Settings")" \
    --infobox "$(TEXT "Setting ...")" 20 100
  local STRPASSWD="$(cat "${TMP_PATH}/resp")"
  # local NEWPASSWD="$(python3 -c "from passlib.hash import sha512_crypt;pw=\"${STRPASSWD:-qr}\";print(sha512_crypt.using(rounds=5000).hash(pw))")"
  # local NEWPASSWD="$(echo "${STRPASSWD:-qr}" | mkpasswd -m sha512)"
  local NEWPASSWD="$(openssl passwd -6 -salt $(openssl rand -hex 8) "${STRPASSWD:-qr}")"
  cp -pf /etc/shadow /etc/shadow-
  sed -i "s|^root:[^:]*|root:${NEWPASSWD}|" /etc/shadow

  local RDXZ_PATH="${TMP_PATH}/rdxz_tmp"
  rm -rf "${RDXZ_PATH}"
  mkdir -p "${RDXZ_PATH}"
  local INITRD_FORMAT
  if [ -f "${QR_RAMUSER_FILE}" ]; then
    INITRD_FORMAT=$(file -b --mime-type "${QR_RAMUSER_FILE}")
    case "${INITRD_FORMAT}" in
    *'x-cpio'*) (cd "${RDXZ_PATH}" && cpio -idm <"${QR_RAMUSER_FILE}") >/dev/null 2>&1 ;;
    *'x-xz'*) (cd "${RDXZ_PATH}" && xz -dc "${QR_RAMUSER_FILE}" | cpio -idm) >/dev/null 2>&1 ;;
    *'x-lz4'*) (cd "${RDXZ_PATH}" && lz4 -dc "${QR_RAMUSER_FILE}" | cpio -idm) >/dev/null 2>&1 ;;
    *'x-lzma'*) (cd "${RDXZ_PATH}" && lzma -dc "${QR_RAMUSER_FILE}" | cpio -idm) >/dev/null 2>&1 ;;
    *'x-bzip2'*) (cd "${RDXZ_PATH}" && bzip2 -dc "${QR_RAMUSER_FILE}" | cpio -idm) >/dev/null 2>&1 ;;
    *'gzip'*) (cd "${RDXZ_PATH}" && gzip -dc "${QR_RAMUSER_FILE}" | cpio -idm) >/dev/null 2>&1 ;;
    *'zstd'*) (cd "${RDXZ_PATH}" && zstd -dc "${QR_RAMUSER_FILE}" | cpio -idm) >/dev/null 2>&1 ;;
    *) ;;
    esac
  else
    INITRD_FORMAT="application/zstd"
  fi

  if [ "${STRPASSWD:-qr}" = "qr" ]; then
    rm -f ${RDXZ_PATH}/etc/shadow* 2>/dev/null
  else
    mkdir -p "${RDXZ_PATH}/etc"
    cp -pf /etc/shadow* ${RDXZ_PATH}/etc && chown root:root ${RDXZ_PATH}/etc/shadow* && chmod 600 ${RDXZ_PATH}/etc/shadow*
  fi

  if [ -n "$(ls -A "${RDXZ_PATH}" 2>/dev/null)" ] && [ -n "$(ls -A "${RDXZ_PATH}/etc" 2>/dev/null)" ]; then
    local RDSIZE=$(du -sb ${RDXZ_PATH} 2>/dev/null | awk '{print $1}')
    case "${INITRD_FORMAT}" in
    *'x-cpio'*) (cd "${RDXZ_PATH}" && find . 2>/dev/null | cpio -o -H newc -R root:root >"${QR_RAMUSER_FILE}") >/dev/null 2>&1 ;;
    *'x-xz'*) (cd "${RDXZ_PATH}" && find . 2>/dev/null | cpio -o -H newc -R root:root | xz -9 -C crc32 -c - >"${QR_RAMUSER_FILE}") >/dev/null 2>&1 ;;
    *'x-lz4'*) (cd "${RDXZ_PATH}" && find . 2>/dev/null | cpio -o -H newc -R root:root | lz4 -9 -l -c - >"${QR_RAMUSER_FILE}") >/dev/null 2>&1 ;;
    *'x-lzma'*) (cd "${RDXZ_PATH}" && find . 2>/dev/null | cpio -o -H newc -R root:root | lzma -9 -c - >"${QR_RAMUSER_FILE}") >/dev/null 2>&1 ;;
    *'x-bzip2'*) (cd "${RDXZ_PATH}" && find . 2>/dev/null | cpio -o -H newc -R root:root | bzip2 -9 -c - >"${QR_RAMUSER_FILE}") >/dev/null 2>&1 ;;
    *'gzip'*) (cd "${RDXZ_PATH}" && find . 2>/dev/null | cpio -o -H newc -R root:root | gzip -9 -c - >"${QR_RAMUSER_FILE}") >/dev/null 2>&1 ;;
    *'zstd'*) (cd "${RDXZ_PATH}" && find . 2>/dev/null | cpio -o -H newc -R root:root | zstd -19 -T0 -f -c - >"${QR_RAMUSER_FILE}") >/dev/null 2>&1 ;;
    *) ;;
    esac
  else
    rm -f "${QR_RAMUSER_FILE}"
  fi
  rm -rf "${RDXZ_PATH}"

  [ "${STRPASSWD:-qr}" = "qr" ] && MSG="$(TEXT "password for root restored.")" || MSG="$(TEXT "password for root changed.")"
  DIALOG --title "$(TEXT "Settings")" \
    --msgbox "${MSG}" 0 0
  return
}

###############################################################################
# Change ports of TTYD/DUFS/HTTP
function changePorts() {
  local MSG="$(TEXT "Please fill in a number between 0-65535: (Empty for default value.)")"
  unset HTTP_PORT DUFS_PORT TTYD_PORT
  [ -f "/etc/rrorg.conf" ] && source "/etc/rrorg.conf" 2>/dev/null
  local HTTP=${HTTP_PORT:-7080}
  local DUFS=${DUFS_PORT:-7304}
  local TTYD=${TTYD_PORT:-7681}

  while true; do
    DIALOG --title "$(TEXT "Settings")" \
      --form "${MSG}" 11 70 3 "HTTP" 1 1 "${HTTP:-7080}" 1 10 55 0 "DUFS" 2 1 "${DUFS:-7304}" 2 10 55 0 "TTYD" 3 1 "${TTYD:-7681}" 3 10 55 0 \
      2>"${TMP_PATH}/resp"
    RET=$?
    case ${RET} in
    0)
      # ok-button
      function check_port() {
        if [ -z "${1}" ]; then
          return 0
        else
          if echo "${1}" | grep -Eq '^[0-9]+$' && [ "${1}" -ge 0 ] && [ "${1}" -le 65535 ]; then
            return 0
          else
            return 1
          fi
        fi
      }
      HTTP=$(sed -n '1p' "${TMP_PATH}/resp" 2>/dev/null)
      DUFS=$(sed -n '2p' "${TMP_PATH}/resp" 2>/dev/null)
      TTYD=$(sed -n '3p' "${TMP_PATH}/resp" 2>/dev/null)
      local EP=""
      for P in "${HTTP}" "${DUFS}" "${TTYD}"; do check_port "${P}" || EP="${EP} ${P}"; done
      if [ -n "${EP}" ]; then
        DIALOG --title "$(TEXT "Settings")" \
          --yesno "$(printf "$(TEXT "Invalid %s port number, retry?")" "${EP}")" 0 0
        [ $? -eq 0 ] && continue || break
      fi
      DIALOG --title "$(TEXT "Settings")" \
        --infobox "$(TEXT "Setting ...")" 20 100
      # save to rrorg.conf
      rm -f "/etc/rrorg.conf"
      [ ! "${HTTP:-7080}" = "7080" ] && echo "HTTP_PORT=${HTTP}" >>"/etc/rrorg.conf"
      [ ! "${DUFS:-7304}" = "7304" ] && echo "DUFS_PORT=${DUFS}" >>"/etc/rrorg.conf"
      [ ! "${TTYD:-7681}" = "7681" ] && echo "TTYD_PORT=${TTYD}" >>"/etc/rrorg.conf"
      # save to qru
      local RDXZ_PATH="${TMP_PATH}/rdxz_tmp"
      rm -rf "${RDXZ_PATH}"
      mkdir -p "${RDXZ_PATH}"
      local INITRD_FORMAT
      if [ -f "${QR_RAMUSER_FILE}" ]; then
        INITRD_FORMAT=$(file -b --mime-type "${QR_RAMUSER_FILE}")
        case "${INITRD_FORMAT}" in
        *'x-cpio'*) (cd "${RDXZ_PATH}" && cpio -idm <"${QR_RAMUSER_FILE}") >/dev/null 2>&1 ;;
        *'x-xz'*) (cd "${RDXZ_PATH}" && xz -dc "${QR_RAMUSER_FILE}" | cpio -idm) >/dev/null 2>&1 ;;
        *'x-lz4'*) (cd "${RDXZ_PATH}" && lz4 -dc "${QR_RAMUSER_FILE}" | cpio -idm) >/dev/null 2>&1 ;;
        *'x-lzma'*) (cd "${RDXZ_PATH}" && lzma -dc "${QR_RAMUSER_FILE}" | cpio -idm) >/dev/null 2>&1 ;;
        *'x-bzip2'*) (cd "${RDXZ_PATH}" && bzip2 -dc "${QR_RAMUSER_FILE}" | cpio -idm) >/dev/null 2>&1 ;;
        *'gzip'*) (cd "${RDXZ_PATH}" && gzip -dc "${QR_RAMUSER_FILE}" | cpio -idm) >/dev/null 2>&1 ;;
        *'zstd'*) (cd "${RDXZ_PATH}" && zstd -dc "${QR_RAMUSER_FILE}" | cpio -idm) >/dev/null 2>&1 ;;
        *) ;;
        esac
      else
        INITRD_FORMAT="application/zstd"
      fi
      if [ ! -f "/etc/rrorg.conf" ]; then
        rm -f "${RDXZ_PATH}/etc/rrorg.conf" 2>/dev/null
      else
        mkdir -p "${RDXZ_PATH}/etc"
        cp -pf /etc/rrorg.conf ${RDXZ_PATH}/etc
      fi
      if [ -n "$(ls -A "${RDXZ_PATH}" 2>/dev/null)" ] && [ -n "$(ls -A "${RDXZ_PATH}/etc" 2>/dev/null)" ]; then
        local RDSIZE=$(du -sb ${RDXZ_PATH} 2>/dev/null | awk '{print $1}')
        case "${INITRD_FORMAT}" in
        *'x-cpio'*) (cd "${RDXZ_PATH}" && find . 2>/dev/null | cpio -o -H newc -R root:root >"${QR_RAMUSER_FILE}") >/dev/null 2>&1 ;;
        *'x-xz'*) (cd "${RDXZ_PATH}" && find . 2>/dev/null | cpio -o -H newc -R root:root | xz -9 -C crc32 -c - >"${QR_RAMUSER_FILE}") >/dev/null 2>&1 ;;
        *'x-lz4'*) (cd "${RDXZ_PATH}" && find . 2>/dev/null | cpio -o -H newc -R root:root | lz4 -9 -l -c - >"${QR_RAMUSER_FILE}") >/dev/null 2>&1 ;;
        *'x-lzma'*) (cd "${RDXZ_PATH}" && find . 2>/dev/null | cpio -o -H newc -R root:root | lzma -9 -c - >"${QR_RAMUSER_FILE}") >/dev/null 2>&1 ;;
        *'x-bzip2'*) (cd "${RDXZ_PATH}" && find . 2>/dev/null | cpio -o -H newc -R root:root | bzip2 -9 -c - >"${QR_RAMUSER_FILE}") >/dev/null 2>&1 ;;
        *'gzip'*) (cd "${RDXZ_PATH}" && find . 2>/dev/null | cpio -o -H newc -R root:root | gzip -9 -c - >"${QR_RAMUSER_FILE}") >/dev/null 2>&1 ;;
        *'zstd'*) (cd "${RDXZ_PATH}" && find . 2>/dev/null | cpio -o -H newc -R root:root | zstd -19 -T0 -f -c - >"${QR_RAMUSER_FILE}") >/dev/null 2>&1 ;;
        *) ;;
        esac
      else
        rm -f "${QR_RAMUSER_FILE}"
      fi
      rm -rf "${RDXZ_PATH}"
      [ ! -f "/etc/rrorg.conf" ] && MSG="$(TEXT "Ports for TTYD/DUFS/HTTP restored.")" || MSG="$(TEXT "Ports for TTYD/DUFS/HTTP changed.")"
      DIALOG --title "$(TEXT "Settings")" \
        --msgbox "${MSG}" 0 0
      rm -f "${TMP_PATH}/restartS.sh"
      {
        [ ! "${HTTP:-7080}" = "${HTTP_PORT:-7080}" ] && echo "/etc/init.d/S90thttpd restart"
        [ ! "${DUFS:-7304}" = "${DUFS_PORT:-7304}" ] && echo "/etc/init.d/S99dufs restart"
        [ ! "${TTYD:-7681}" = "${TTYD_PORT:-7681}" ] && echo "/etc/init.d/S99ttyd restart"
      } >"${TMP_PATH}/restartS.sh"
      chmod +x "${TMP_PATH}/restartS.sh"
      nohup "${TMP_PATH}/restartS.sh" >/dev/null 2>&1
      break
      ;;
    1)
      # cancel-button
      break
      ;;
    255)
      # ESC
      break
      ;;
    esac
  done
  return
}

###############################################################################
# Advanced menu
function advancedMenu() {
  NEXT="s"
  while true; do
    rm -f "${TMP_PATH}/menu"
    {
      echo "w \"$(TEXT "Timeout of boot wait:") \Z4${BOOTWAIT}\Zn\""
      if [ "${DIRECTBOOT}" = "false" ]; then
        echo "i \"$(TEXT "Timeout of get IP in boot:") \Z4${BOOTIPWAIT}\Zn\""
        echo "k \"$(TEXT "Kernel switching method:") \Z4${KERNELWAY}\Zn\""
        # Some GPU have compatibility issues, so this function is temporarily disabled. QR_CMDLINE= ... nomodeset
        # checkCmdline "qr_cmdline" "nomodeset" && POWEROFFDISPLAY="false" || POWEROFFDISPLAY="true"
        # echo "v \"$(TEXT "Power off display after boot:") \Z4${POWEROFFDISPLAY}\Zn\""
      fi
      echo "n \"$(TEXT "Reboot on kernel panic:") \Z4${KERNELPANIC}\Zn\""

      if [ ! "LOCALBUILD" = "${LOADER_DISK}" ]; then
        echo "s \"$(TEXT "Show disks information")\""
        echo "f \"$(TEXT "Format disk(s) # Without loader disk")\""
      fi
      echo "e \"$(TEXT "Exit")\""
    } >"${TMP_PATH}/menu"

    DIALOG --title "$(TEXT "Advanced")" \
      --default-item "${NEXT}" --menu "$(TEXT "Advanced option")" 0 0 0 --file "${TMP_PATH}/menu" \
      2>${TMP_PATH}/resp
    [ $? -ne 0 ] && break
    case $(cat "${TMP_PATH}/resp") in
    w)
      ITEMS="$(echo -e "1 \n5 \n10 \n30 \n60 \n")"
      DIALOG --title "$(TEXT "Advanced")" \
        --default-item "${BOOTWAIT}" --no-items --menu "$(TEXT "Choose a time(seconds)")" 0 0 0 ${ITEMS} \
        2>${TMP_PATH}/resp
      [ $? -ne 0 ] && continue
      resp=$(cat ${TMP_PATH}/resp 2>/dev/null)
      [ -z "${resp}" ] && continue
      BOOTWAIT=${resp}
      writeConfigKey "bootwait" "${BOOTWAIT}" "${USER_CONFIG_FILE}"
      NEXT="w"
      ;;
    i)
      ITEMS="$(echo -e "1 \n5 \n10 \n30 \n60 \n")"
      DIALOG --title "$(TEXT "Advanced")" \
        --default-item "${BOOTIPWAIT}" --no-items --menu "$(TEXT "Choose a time(seconds)")" 0 0 0 ${ITEMS} \
        2>${TMP_PATH}/resp
      [ $? -ne 0 ] && continue
      resp=$(cat ${TMP_PATH}/resp 2>/dev/null)
      [ -z "${resp}" ] && continue
      BOOTIPWAIT=${resp}
      writeConfigKey "bootipwait" "${BOOTIPWAIT}" "${USER_CONFIG_FILE}"
      NEXT="i"
      ;;
    k)
      [ "${KERNELWAY}" = "kexec" ] && KERNELWAY='power' || KERNELWAY='kexec'
      writeConfigKey "kernelway" "${KERNELWAY}" "${USER_CONFIG_FILE}"
      NEXT="k"
      ;;
    # v)
    #   DIALOG --title "$(TEXT "Advanced")" \
    #     --yesno "$(TEXT "Modifying this item requires a reboot, continue?")" 0 0
    #   RET=$?
    #   [ ${RET} -ne 0 ] && continue
    #   checkCmdline "qr_cmdline" "nomodeset" && delCmdline "qr_cmdline" "nomodeset" || addCmdline "qr_cmdline" "nomodeset"
    #   DIALOG --title "$(TEXT "Advanced")" \
    #     --infobox "$(TEXT "Reboot to QR")" 0 0
    #   rebootTo config
    #   exit 0
    #   NEXT="v"
    #   ;;
    n)
      rm -f "${TMP_PATH}/menu"
      {
        echo "5 \"Reboot after 5 seconds\""
        echo "0 \"No reboot\""
        echo "-1 \"Restart immediately\""
      } >"${TMP_PATH}/menu"
      DIALOG --title "$(TEXT "Advanced")" \
        --default-item "${KERNELPANIC}" --menu "$(TEXT "Choose a time(seconds)")" 0 0 0 --file "${TMP_PATH}/menu" \
        2>${TMP_PATH}/resp
      [ $? -ne 0 ] && continue
      resp=$(cat ${TMP_PATH}/resp 2>/dev/null)
      [ -z "${resp}" ] && continue
      KERNELPANIC=${resp}
      writeConfigKey "kernelpanic" "${KERNELPANIC}" "${USER_CONFIG_FILE}"
      NEXT="n"
      ;;
    s)
      showDisksInfo
      NEXT="e"
      ;;
    f)
      formatDisks
      NEXT="e"
      ;;
    e)
      break
      ;;
    esac
  done
}

###############################################################################
# Settings menu
function settingsMenu() {
  NEXT="l"
  while true; do
    rm -f "${TMP_PATH}/menu"
    {
      echo "l \"$(TEXT "Choose a language")\""
      echo "t \"$(TEXT "Choose a timezone")\""
      echo "k \"$(TEXT "Choose a keymap")\""
      echo "o \"$(TEXT "Show QR logo:") \Z4${QNAPLOGO}\Zn\""
      echo "p \"$(TEXT "Custom patch script # Developer")\""
      echo "u \"$(TEXT "Edit user config file manually")\""
      echo "g \"$(TEXT "Edit grub.cfg file manually")\""
      if [ ! "LOCALBUILD" = "${LOADER_DISK}" ]; then
        echo "r \"$(TEXT "Try to recovery a QNAP installed system")\""
        echo "c \"$(TEXT "Clone bootloader disk to another disk")\""
        echo "q \"$(TEXT "System Environment Report")\""
        echo "v \"$(TEXT "Report bugs to the author")\""
        echo "d \"$(TEXT "Install development tools")\""
        echo "s \"$(TEXT "Save modifications of '/opt/qr'")\""
        echo "i \"$(TEXT "Set static IP")\""
        echo "w \"$(TEXT "Set wireless account")\""
      fi
      echo "1 \"$(TEXT "Set global proxy")\""
      echo "2 \"$(TEXT "Set github proxy")\""
      echo "3 \"$(TEXT "Change root password # Only QR")\""
      echo "4 \"$(TEXT "Change ports of TTYD/DUFS/HTTP")\""
      echo "! \"$(TEXT "Vigorously miracle")\""
      echo "e \"$(TEXT "Exit")\""
    } >"${TMP_PATH}/menu"

    DIALOG --title "$(TEXT "Settings")" \
      --default-item "${NEXT}" --menu "$(TEXT "Settings option")" 0 0 0 --file "${TMP_PATH}/menu" \
      2>${TMP_PATH}/resp
    [ $? -ne 0 ] && break
    case $(cat "${TMP_PATH}/resp") in
    l)
      languageMenu
      NEXT="l"
      ;;
    t)
      timezoneMenu
      NEXT="t"
      ;;
    k)
      keymapMenu
      NEXT="k"
      ;;
    o)
      [ "${QNAPLOGO}" = "true" ] && QNAPLOGO='false' || QNAPLOGO='true'
      writeConfigKey "qnaplogo" "${QNAPLOGO}" "${USER_CONFIG_FILE}"
      NEXT="o"
      ;;
    p)
      MSG=""
      MSG+="$(TEXT "This option provides information about custom patch scripts for the ramdisk.\n")"
      MSG+="\n"
      MSG+="$(TEXT "These scripts are executed before the ramdisk is packaged.\n")"
      MSG+="$(TEXT "You can place your custom scripts in the following location:\n")"
      MSG+="$(TEXT "/mnt/p3/scripts/*.sh\n")"
      DIALOG --title "$(TEXT "Settings")" \
        --msgbox "${MSG}" 0 0
      NEXT="e"
      ;;
    u)
      editUserConfig
      NEXT="e"
      ;;
    g)
      editGrubCfg
      NEXT="e"
      ;;
    r)
      tryRecoveryQNAP
      NEXT="e"
      ;;
    c)
      cloneBootloaderDisk
      NEXT="e"
      ;;
    q)
      systemReport
      NEXT="e"
      ;;
    v)
      reportBugs
      NEXT="e"
      ;;
    d)
      InstallDevTools
      NEXT="e"
      ;;
    s)
      savemodqr
      NEXT="e"
      ;;
    i)
      setStaticIP
      NEXT="e"
      ;;
    w)
      setWirelessAccount
      NEXT="e"
      ;;
    1)
      setProxy "global_proxy"
      NEXT="e"
      ;;
    2)
      setProxy "github_proxy"
      NEXT="e"
      ;;
    3)
      changePassword
      NEXT="e"
      ;;
    4)
      changePorts
      NEXT="e"
      ;;
    !)
      MSG=""
      MSG+="                                            \n"
      MSG+=" ██▀███   ██▀███   ▒█████   ██▀███    ▄████ \n"
      MSG+="▓██ ▒ ██▒▓██ ▒ ██▒▒██▒  ██▒▓██ ▒ ██▒ ██▒ ▀█▒\n"
      MSG+="▓██ ░▄█ ▒▓██ ░▄█ ▒▒██░  ██▒▓██ ░▄█ ▒▒██░▄▄▄░\n"
      MSG+="▒██▀▀█▄  ▒██▀▀█▄  ▒██   ██░▒██▀▀█▄  ░▓█  ██▓\n"
      MSG+="░██▓ ▒██▒░██▓ ▒██▒░ ████▓▒░░██▓ ▒██▒░▒▓███▀▒\n"
      MSG+="░ ▒▓ ░▒▓░░ ▒▓ ░▒▓░░ ▒░▒░▒░ ░ ▒▓ ░▒▓░ ░▒   ▒ \n"
      MSG+="  ░▒ ░ ▒░  ░▒ ░ ▒░  ░ ▒ ▒░   ░▒ ░ ▒░  ░   ░ \n"
      MSG+="  ░░   ░   ░░   ░ ░ ░ ░ ▒    ░░   ░ ░ ░   ░ \n"
      MSG+="   ░        ░         ░ ░     ░           ░ \n"
      MSG+="                                            \n"
      DIALOG --title "$(TEXT "Settings")" \
        --msgbox "${MSG}" 0 0
      NEXT="e"
      ;;
    e)
      break
      ;;
    esac
  done
}

###############################################################################
# 1 - ext name
# 2 - current version
# 3 - repo url
# 4 - attachment name
# 5 - silent
function downloadExts() {
  PROXY="$(readConfigKey "github_proxy" "${USER_CONFIG_FILE}")"
  [ -n "${PROXY}" ] && [ "${PROXY: -1}" != "/" ] && PROXY="${PROXY}/"
  T="$(printf "$(TEXT "Update %s")" "${1}")"
  MSG="$(TEXT "Checking last version ...")"
  if [ "${5}" = "-1" ]; then
    echo "${T} - ${MSG}"
  else
    DIALOG --title "${T}" \
      --infobox "${MSG}" 0 0
  fi
  TAG=""
  if [ "${PRERELEASE}" = "true" ]; then
    # TAG="$(curl -skL --connect-timeout 10 "${PROXY}${3}/tags" | pup 'a[class="Link--muted"] attr{href}' | grep ".zip" | head -1)"
    TAG="$(curl -skL --connect-timeout 10 "${PROXY}${3}/tags" | grep "/refs/tags/.*\.zip" | sed -E 's/.*\/refs\/tags\/(.*)\.zip.*$/\1/' | sort -rV | head -1)"
  else
    LATESTURL="$(curl -skL --connect-timeout 10 -w %{url_effective} -o /dev/null "${PROXY}${3}/releases/latest")"
    TAG="${LATESTURL##*/}"
  fi
  [ "${TAG:0:1}" = "v" ] && TAG="${TAG:1}"
  if [ "${TAG:-latest}" = "latest" ]; then
    MSG="$(printf "%s\n%s:\n%s\n" "$(TEXT "Error checking new version.")" "$(TEXT "Error")" "Tag is ${TAG}")"
    if [ "${5}" = "-1" ]; then
      echo "${T} - ${MSG}"
    elif [ "${5}" = "0" ]; then
      DIALOG --title "${T}" \
        --msgbox "${MSG}" 0 0
    else
      DIALOG --title "${T}" \
        --infobox "${MSG}" 0 0
    fi
    return 1
  fi
  if [ "${2}" = "${TAG}" ]; then
    MSG="$(TEXT "No new version.\n")"
    if [ "${5}" = "-1" ]; then
      echo "${T} - ${MSG}"
    elif [ "${5}" = "0" ]; then
      MSG+="$(printf "$(TEXT "Actual version is %s.\nForce update?")" "${2}")"
      DIALOG --title "${T}" \
        --yesno "${MSG}" 0 0
      [ $? -ne 0 ] && return 1
    else
      DIALOG --title "${T}" \
        --infobox "${MSG}" 0 0
      return 1
    fi
  else
    MSG=""
    MSG+="$(printf "$(TEXT "Latest: %s\n")" "${TAG}")"
    MSG+="\n"
    MSG+="$(curl -skL --connect-timeout 10 "${PROXY}${3}/releases/tag/${TAG}" | pup 'div[data-test-selector="body-content"]' | html2text --ignore-links --ignore-images)"
    MSG+="\n"
    MSG+="$(TEXT "Do you want to update?")"
    if [ "${5}" = "-1" ]; then
      echo "${T} - ${MSG}"
    elif [ "${5}" = "0" ]; then
      DIALOG --title "${T}" \
        --yesno "$(echo -e "${MSG}")" 0 0
      [ $? -ne 0 ] && return 1
    else
      DIALOG --title "${T}" \
        --infobox "$(echo -e "${MSG}")" 0 0
    fi
  fi
  function __download() {
    rm -f ${TMP_PATH}/${4}*.zip
    touch "${TMP_PATH}/${4}-${TAG}.zip.downloading"
    STATUS=$(curl -kL --connect-timeout 10 -w "%{http_code}" "${PROXY}${3}/releases/download/${TAG}/${4}-${TAG}.zip" -o "${TMP_PATH}/${4}-${TAG}.zip")
    RET=$?
    rm -f "${TMP_PATH}/${4}-${TAG}.zip.downloading"
    if [ ${RET} -ne 0 ] || [ ${STATUS:-0} -ne 200 ]; then
      rm -f "${TMP_PATH}/${4}-${TAG}.zip"
      MSG="$(printf "%s\n%s: %d:%d\n%s\n" "$(TEXT "Error downloading new version.")" "$(TEXT "Error")" "${RET}" "${STATUS}" "$(TEXT "(Please via https://curl.se/libcurl/c/libcurl-errors.html check error description.)")")"
      echo -e "${MSG}" >"${LOG_FILE}"
    fi
    return 0
  }
  rm -f "${LOG_FILE}"
  if [ "${5}" = "-1" ]; then
    __download $@ 2>&1
  else
    __download $@ 2>&1 | DIALOG --title "${T}" \
      --progressbox "$(TEXT "Downloading ...")" 20 100
  fi
  if [ -f "${LOG_FILE}" ]; then
    if [ "${5}" = "-1" ]; then
      echo "${T} - $(cat "${LOG_FILE}")"
    elif [ "${5}" = "0" ]; then
      DIALOG --title "${T}" \
        --msgbox "$(cat "${LOG_FILE}")" 0 0
    else
      DIALOG --title "${T}" \
        --infobox "$(cat "${LOG_FILE}")" 0 0
    fi
    return 1
  fi
  return 0
}

###############################################################################
# 1 - update file
# 2 - silent
function updateQR() {
  T="$(printf "$(TEXT "Update %s")" "$(TEXT "QR")")"
  MSG="$(TEXT "Extracting update file ...")"
  if [ "${2}" = "-1" ]; then
    echo "${T} - ${MSG}"
  else
    DIALOG --title "${T}" \
      --infobox "${MSG}" 0 0
  fi
  rm -rf "${TMP_PATH}/update"
  mkdir -p "${TMP_PATH}/update"
  unzip -oq "${1}" -d "${TMP_PATH}/update" >"${LOG_FILE}" 2>&1
  if [ $? -ne 0 ]; then
    MSG="$(printf "%s\n%s:\n%s\n" "$(TEXT "Error extracting update file.")" "$(TEXT "Error")" "$(cat "${LOG_FILE}")")"
    if [ "${2}" = "-1" ]; then
      echo "${T} - ${MSG}"
    else
      DIALOG --title "${T}" \
        --msgbox "${MSG}" 0 0
    fi
    return 1
  fi
  # Check checksums
  (cd "${TMP_PATH}/update" && sha256sum --status -c sha256sum)
  if [ $? -ne 0 ]; then
    MSG="$(TEXT "Checksum do not match!")"
    if [ "${2}" = "-1" ]; then
      echo "${T} - ${MSG}"
    else
      DIALOG --title "${T}" \
        --msgbox "${MSG}" 0 0
    fi
    return 1
  fi
  # Check conditions
  if [ -f "${TMP_PATH}/update/update-check.sh" ]; then
    cat "${TMP_PATH}/update/update-check.sh" | bash
    if [ $? -ne 0 ]; then
      MSG="$(TEXT "The current version does not support upgrading to the latest update.zip. Please remake the bootloader disk!")"
      if [ "${2}" = "-1" ]; then
        echo "${T} - ${MSG}"
      else
        DIALOG --title "${T}" \
          --msgbox "${MSG}" 0 0
      fi
      return 1
    fi
  fi

  SIZENEW=0
  SIZEOLD=0
  while IFS=': ' read -r KEY VALUE; do
    if [ "${KEY: -1}" = "/" ]; then
      rm -Rf "${TMP_PATH}/update/${VALUE}"
      mkdir -p "${TMP_PATH}/update/${VALUE}"
      tar -zxf "${TMP_PATH}/update/$(basename "${KEY}").tgz" -C "${TMP_PATH}/update/${VALUE}" >"${LOG_FILE}" 2>&1
      if [ $? -ne 0 ]; then
        MSG="$(printf "%s\n%s:\n%s\n" "$(TEXT "Error extracting update file.")" "$(TEXT "Error")" "$(cat "${LOG_FILE}")")"
        if [ "${2}" = "-1" ]; then
          echo "${T} - ${MSG}"
        else
          DIALOG --title "${T}" \
            --msgbox "${MSG}" 0 0
        fi
        return 1
      fi
      rm "${TMP_PATH}/update/$(basename "${KEY}").tgz"
    else
      mkdir -p "${TMP_PATH}/update/$(dirname "${VALUE}")"
      mv -f "${TMP_PATH}/update/$(basename "${KEY}")" "${TMP_PATH}/update/${VALUE}"
    fi
    FSNEW=$(du -sm "${TMP_PATH}/update/${VALUE}" 2>/dev/null | awk '{print $1}')
    FSOLD=$(du -sm "${VALUE}" 2>/dev/null | awk '{print $1}')
    SIZENEW=$((${SIZENEW} + ${FSNEW:-0}))
    SIZEOLD=$((${SIZEOLD} + ${FSOLD:-0}))
  done <<<$(readConfigMap "replace" "${TMP_PATH}/update/update-list.yml")

  SIZESPL=$(df -m "${PART8_PATH}" 2>/dev/null | awk 'NR==2 {print $4}')
  if [ ${SIZENEW:-0} -ge $((${SIZEOLD:-0} + ${SIZESPL:-0})) ]; then
    MSG="$(printf "$(TEXT "Failed to install due to insufficient remaining disk space on local hard drive, consider reallocate your disk %s with at least %sM.")" "${PART3_PATH}" "$((${SIZENEW:-0} - ${SIZEOLD:-0} - ${SIZESPL:-0}))")"
    if [ "${2}" = "-1" ]; then
      echo "${T} - ${MSG}"
    else
      DIALOG --title "${T}" \
        --msgbox "${MSG}" 0 0
    fi
    return 1
  fi

  MSG="$(TEXT "Installing new files ...")"
  if [ "${2}" = "-1" ]; then
    echo "${T} - ${MSG}"
  else
    DIALOG --title "${T}" \
      --infobox "${MSG}" 0 0
  fi
  # Process update-list.yml
  while read -r F; do
    [ -f "${F}" ] && rm -f "${F}"
    [ -d "${F}" ] && rm -Rf "${F}"
  done <<<$(readConfigArray "remove" "${TMP_PATH}/update/update-list.yml")
  while IFS=': ' read -r KEY VALUE; do
    if [ "${KEY: -1}" = "/" ]; then
      rm -rf "${VALUE}"/*
      mkdir -p "${VALUE}"
      cp -rf "${TMP_PATH}/update/${VALUE}"/* "${VALUE}"
      if [ "$(realpath "${VALUE}")" = "$(realpath "${MODULES_PATH}")" ]; then
        if [ -n "${MODELID}" ] && [ -n "${VERSION}" ]; then
          ARCH="$(_getKernelArch)"
          KVER="$(_getKernelVer)"
          if [ -n "${ARCH}" ] && [ -n "${KVER}" ]; then
            writeConfigKey "modules" "{}" "${USER_CONFIG_FILE}"
            mergeConfigModules "$(getAllModules "${ARCH}" "${KVER}") | awk '{print $1}')" "${USER_CONFIG_FILE}"
          fi
        fi
      fi
    else
      mkdir -p "$(dirname "${VALUE}")"
      cp -f "${TMP_PATH}/update/${VALUE}" "${VALUE}"
    fi
  done <<<$(readConfigMap "replace" "${TMP_PATH}/update/update-list.yml")
  rm -rf "${TMP_PATH}/update"
  touch ${PART1_PATH}/.build
  sync
  MSG="$(printf "$(TEXT "%s updated with success!\n")$(TEXT "Reboot?")" "$(TEXT "QR")")"
  if [ "${2}" = "-1" ]; then
    echo "${T} - ${MSG}"
  else
    DIALOG --title "${T}" \
      --msgbox "${MSG}" 0 0
    DIALOG --title "${T}" \
      --infobox "$(TEXT "Reboot to QR")" 0 0
    rebootTo config
    exit 0
  fi
}

###############################################################################
# 1 - update file
# 2 - silent
function updateAddons() {
  T="$(printf "$(TEXT "Update %s")" "$(TEXT "Addons")")"
  MSG="$(TEXT "Extracting update file ...")"
  if [ "${2}" = "-1" ]; then
    echo "${T} - ${MSG}"
  else
    DIALOG --title "${T}" \
      --infobox "${MSG}" 0 0
  fi
  rm -rf "${TMP_PATH}/update"
  mkdir -p "${TMP_PATH}/update"
  unzip -oq "${1}" -d "${TMP_PATH}/update" >"${LOG_FILE}" 2>&1
  if [ $? -ne 0 ]; then
    MSG="$(printf "%s\n%s:\n%s\n" "$(TEXT "Error extracting update file.")" "$(TEXT "Error")" "$(cat "${LOG_FILE}")")"
    if [ "${2}" = "-1" ]; then
      echo "${T} - ${MSG}"
    else
      DIALOG --title "${T}" \
        --msgbox "${MSG}" 0 0
    fi
    return 1
  fi

  for PKG in $(ls ${TMP_PATH}/update/*.addon 2>/dev/null); do
    ADDON=$(basename ${PKG} .addon)
    rm -rf "${TMP_PATH}/update/${ADDON}"
    mkdir -p "${TMP_PATH}/update/${ADDON}"
    tar -xaf "${PKG}" -C "${TMP_PATH}/update/${ADDON}" >/dev/null 2>&1
    rm -f "${PKG}"
  done

  SIZENEW="$(du -sm "${TMP_PATH}/update" 2>/dev/null | awk '{print $1}')"
  SIZEOLD="$(du -sm "${ADDONS_PATH}" 2>/dev/null | awk '{print $1}')"
  SIZESPL=$(df -m "${ADDONS_PATH}" 2>/dev/null | awk 'NR==2 {print $4}')
  if [ ${SIZENEW:-0} -ge $((${SIZEOLD:-0} + ${SIZESPL:-0})) ]; then
    MSG="$(printf "$(TEXT "Failed to install due to insufficient remaining disk space on local hard drive, consider reallocate your disk %s with at least %sM.")" "$(dirname "${ADDONS_PATH}")" "$((${SIZENEW:-0} - ${SIZEOLD:-0} - ${SIZESPL:-0}))")"
    if [ "${2}" = "-1" ]; then
      echo "${T} - ${MSG}"
    else
      DIALOG --title "${T}" \
        --msgbox "${MSG}" 0 0
    fi
    return 1
  fi

  rm -Rf "${ADDONS_PATH}/"*
  cp -rf "${TMP_PATH}/update/"* "${ADDONS_PATH}/"
  rm -rf "${TMP_PATH}/update"
  touch ${PART1_PATH}/.build
  sync
  MSG="$(printf "$(TEXT "%s updated with success!\n")" "$(TEXT "Addons")")"
  if [ "${2}" = "-1" ]; then
    echo "${T} - ${MSG}"
  elif [ "${2}" = "0" ]; then
    DIALOG --title "${T}" \
      --msgbox "${MSG}" 0 0
  else
    DIALOG --title "${T}" \
      --infobox "${MSG}" 0 0
  fi
}

###############################################################################
# 1 - update file
# 2 - silent
function updateModules() {
  T="$(printf "$(TEXT "Update %s")" "$(TEXT "Modules")")"
  MSG="$(TEXT "Extracting update file ...")"
  if [ "${2}" = "-1" ]; then
    echo "${T} - ${MSG}"
  else
    DIALOG --title "${T}" \
      --infobox "${MSG}" 0 0
  fi
  rm -rf "${TMP_PATH}/update"
  mkdir -p "${TMP_PATH}/update"
  unzip -oq "${1}" -d "${TMP_PATH}/update" >"${LOG_FILE}" 2>&1
  if [ $? -ne 0 ]; then
    MSG="$(printf "%s\n%s:\n%s\n" "$(TEXT "Error extracting update file.")" "$(TEXT "Error")" "$(cat "${LOG_FILE}")")"
    if [ "${2}" = "-1" ]; then
      echo "${T} - ${MSG}"
    else
      DIALOG --title "${T}" \
        --msgbox "${MSG}" 0 0
    fi
    return 1
  fi

  SIZENEW="$(du -sm "${TMP_PATH}/update" 2>/dev/null | awk '{print $1}')"
  SIZEOLD="$(du -sm "${MODULES_PATH}" 2>/dev/null | awk '{print $1}')"
  SIZESPL=$(df -m "${MODULES_PATH}" 2>/dev/null | awk 'NR==2 {print $4}')
  if [ ${SIZENEW:-0} -ge $((${SIZEOLD:-0} + ${SIZESPL:-0})) ]; then
    MSG="$(printf "$(TEXT "Failed to install due to insufficient remaining disk space on local hard drive, consider reallocate your disk %s with at least %sM.")" "$(dirname "${MODULES_PATH}")" "$((${SIZENEW:-0} - ${SIZEOLD:-0} - ${SIZESPL:-0}))")"
    if [ "${2}" = "-1" ]; then
      echo "${T} - ${MSG}"
    else
      DIALOG --title "${T}" \
        --msgbox "${MSG}" 0 0
    fi
    return 1
  fi

  rm -rf "${MODULES_PATH}/"*
  cp -rf "${TMP_PATH}/update/"* "${MODULES_PATH}/"
  if [ -n "${MODELID}" ] && [ -n "${VERSION}" ]; then
    ARCH="$(_getKernelArch)"
    KVER="$(_getKernelVer)"
    if [ -n "${ARCH}" ] && [ -n "${KVER}" ]; then
      writeConfigKey "modules" "{}" "${USER_CONFIG_FILE}"
      mergeConfigModules "$(getAllModules "${ARCH}" "${KVER}" | awk '{print $1}')" "${USER_CONFIG_FILE}"
    fi
  fi
  rm -rf "${TMP_PATH}/update"
  touch ${PART1_PATH}/.build
  sync
  MSG="$(printf "$(TEXT "%s updated with success!\n")" "$(TEXT "Modules")")"
  if [ "${2}" = "-1" ]; then
    echo "${T} - ${MSG}"
  elif [ "${2}" = "0" ]; then
    DIALOG --title "${T}" \
      --msgbox "${MSG}" 0 0
  else
    DIALOG --title "${T}" \
      --infobox "${MSG}" 0 0
  fi
}

###############################################################################
function updateMenu() {
  while true; do
    CUR_QR_VER="${QR_VERSION:-0}"
    CUR_ADDONS_VER="$(cat "${ADDONS_PATH}/VERSION" 2>/dev/null)"
    CUR_MODULES_VER="$(cat "${MODULES_PATH}/VERSION" 2>/dev/null)"
    rm -f "${TMP_PATH}/menu"
    {
      echo "a \"$(TEXT "Update") $(TEXT "All")\""
      echo "r \"$(TEXT "Update") $(TEXT "QR") (${CUR_QR_VER:-None})\""
      echo "d \"$(TEXT "Update") $(TEXT "Addons") (${CUR_ADDONS_VER:-None})\""
      echo "m \"$(TEXT "Update") $(TEXT "Modules") (${CUR_MODULES_VER:-None})\""
      echo "u \"$(TEXT "Local upload")\""
      echo "b \"$(TEXT "Pre Release:") \Z4${PRERELEASE}\Zn\""
      echo "e \"$(TEXT "Exit")\""
    } >"${TMP_PATH}/menu"
    if [ -z "${1}" ]; then
      SILENT="0"
      MSG="$(TEXT "Manually uploading update*.zip,addons*.zip,modules*.zip to /tmp/ will skip the download.\n")"
      DIALOG --title "$(TEXT "Update")" \
        --menu "${MSG}" 0 0 0 --file "${TMP_PATH}/menu" \
        2>${TMP_PATH}/resp
      [ $? -ne 0 ] && return
    else
      SILENT="-1"
      echo "${1}" >"${TMP_PATH}/resp"
    fi
    case "$(cat ${TMP_PATH}/resp)" in
    a)
      F="$(ls ${PART3_PATH}/updateall*.zip ${TMP_PATH}/updateall*.zip 2>/dev/null | sort -V | tail -n 1)"
      [ -n "${F}" ] && [ -f "${F}.downloading" ] && rm -f "${F}" && rm -f "${F}.downloading" && F=""
      [ -z "${F}" ] && downloadExts "$(TEXT "All")" "${CUR_QR_VER:-None}" "https://github.com/RROrg/qr" "updateall" "${SILENT}"
      F="$(ls ${TMP_PATH}/updateall*.zip 2>/dev/null | sort -V | tail -n 1)"
      [ -n "${F}" ] && updateQR "${F}" "${SILENT}" && rm -f ${TMP_PATH}/updateall*.zip
      ;;
    r)
      F="$(ls ${PART3_PATH}/update*.zip ${TMP_PATH}/update*.zip 2>/dev/null | sort -V | tail -n 1)"
      [ -n "${F}" ] && [ -f "${F}.downloading" ] && rm -f "${F}" && rm -f "${F}.downloading" && F=""
      [ -z "${F}" ] && downloadExts "$(TEXT "QR")" "${CUR_QR_VER:-None}" "https://github.com/RROrg/qr" "update" "${SILENT}"
      F="$(ls ${TMP_PATH}/update*.zip 2>/dev/null | sort -V | tail -n 1)"
      [ -n "${F}" ] && updateQR "${F}" "${SILENT}" && rm -f ${TMP_PATH}/update*.zip
      ;;
    d)
      if [ -z "${DEBUG}" ]; then
        DIALOG --title "$(TEXT "Update")" \
          --msgbox "$(printf "$(TEXT "No longer supports update %s separately. Please choose to update All/QR")" "$(TEXT "Addons")")" 0 0
        continue
      fi
      F="$(ls ${PART3_PATH}/addons*.zip ${TMP_PATH}/addons*.zip 2>/dev/null | sort -V | tail -n 1)"
      [ -n "${F}" ] && [ -f "${F}.downloading" ] && rm -f "${F}" && rm -f "${F}.downloading" && F=""
      [ -z "${F}" ] && downloadExts "$(TEXT "Addons")" "${CUR_ADDONS_VER:-None}" "https://github.com/RROrg/qr-addons" "addons" "${SILENT}"
      F="$(ls ${TMP_PATH}/addons*.zip 2>/dev/null | sort -V | tail -n 1)"
      [ -n "${F}" ] && updateAddons "${F}" "${SILENT}" && rm -f ${TMP_PATH}/addons*.zip
      ;;
    m)
      if [ -z "${DEBUG}" ]; then
        DIALOG --title "$(TEXT "Update")" \
          --msgbox "$(printf "$(TEXT "No longer supports update %s separately. Please choose to update All/QR")" "$(TEXT "Modules")")" 0 0
        continue
      fi
      F="$(ls ${PART3_PATH}/modules*.zip ${TMP_PATH}/modules*.zip 2>/dev/null | sort -V | tail -n 1)"
      [ -n "${F}" ] && [ -f "${F}.downloading" ] && rm -f "${F}" && rm -f "${F}.downloading" && F=""
      [ -z "${F}" ] && downloadExts "$(TEXT "Modules")" "${CUR_MODULES_VER:-None}" "https://github.com/RROrg/qr-modules" "modules" "${SILENT}"
      F="$(ls ${TMP_PATH}/modules*.zip 2>/dev/null | sort -V | tail -n 1)"
      [ -n "${F}" ] && updateModules "${F}" "${SILENT}" && rm -f ${TMP_PATH}/modules*.zip
      ;;
    u)
      if ! tty 2>/dev/null | grep -q "/dev/pts" || [ -z "${SSH_TTY}" ]; then
        MSG=""
        MSG+="$(TEXT "This feature is only available when accessed via ssh (Requires a terminal that supports ZModem protocol).\n")"
        MSG+="$(TEXT "Manually uploading update*.zip, addons*.zip, modules*.zip to /tmp/ will skip the download.")"
        DIALOG --title "$(TEXT "Update")" \
          --msgbox "${MSG}" 0 0
        return
      fi
      MSG=""
      MSG+="$(TEXT "Please keep the attachment name consistent with the attachment name on Github.\n")"
      MSG+="$(TEXT "Upload update*.zip will update QR.\n")"
      MSG+="$(TEXT "Upload addons*.zip will update Addons.\n")"
      MSG+="$(TEXT "Upload modules*.zip will update Modules.\n")"
      DIALOG --title "$(TEXT "Update")" \
        --msgbox "${MSG}" 0 0
      EXTS=(update*.zip addons*.zip modules*.zip)
      TMP_UP_PATH="${TMP_PATH}/users"
      USER_FILE=""
      rm -rf "${TMP_UP_PATH}"
      mkdir -p "${TMP_UP_PATH}"
      pushd "${TMP_UP_PATH}"
      rz -be
      for F in $(ls -A 2>/dev/null); do
        for I in ${EXTS[@]}; do
          [ "${F}" = "${I}" ] && USER_FILE="${F}"
        done
        break
      done
      popd
      if [ -z "${USER_FILE}" ]; then
        DIALOG --title "$(TEXT "Update")" \
          --msgbox "$(TEXT "Not a valid file, please try again!")" 0 0
      else
        case "${USER_FILE}" in
        update*.zip)
          rm -f ${TMP_PATH}/update*.zip
          updateQR "${TMP_UP_PATH}/${USER_FILE}" "${SILENT}"
          ;;
        addons*.zip)
          rm -f ${TMP_PATH}/addons*.zip
          updateAddons "${TMP_UP_PATH}/${USER_FILE}" "${SILENT}"
          ;;
        modules*.zip)
          rm -f ${TMP_PATH}/modules*.zip
          updateModules "${TMP_UP_PATH}/${USER_FILE}" "${SILENT}"
          ;;
        *)
          DIALOG --title "$(TEXT "Update")" \
            --msgbox "$(TEXT "Not a valid file, please try again!")" 0 0
          ;;
        esac
        rm -f "${TMP_UP_PATH}/${USER_FILE}"
      fi
      ;;
    b)
      [ "${PRERELEASE}" = "false" ] && PRERELEASE='true' || PRERELEASE='false'
      writeConfigKey "prerelease" "${PRERELEASE}" "${USER_CONFIG_FILE}"
      NEXT="e"
      ;;
    e)
      return
      ;;
    esac
    [ -z "${1}" ] || return
  done
}

###############################################################################
function cleanCache() {
  if [ ! "${1}" = "-1" ]; then
    rm -rfv "${PART8_PATH}/dl/"* 2>&1 | DIALOG --title "$(TEXT "Main menu")" \
      --progressbox "$(TEXT "Cleaning cache ...")" 20 100
  else
    rm -rfv "${PART8_PATH}/dl/"*
  fi
  return 0
}

###############################################################################
function notepadMenu() {
  [ -d "${USER_UP_PATH}" ] || mkdir -p "${USER_UP_PATH}"
  [ -f "${USER_UP_PATH}/notepad" ] || echo "$(TEXT "This person is very lazy and hasn't written anything.")" >"${USER_UP_PATH}/notepad"
  DIALOG --title "$(TEXT "Edit with caution")" \
    --editbox "${USER_UP_PATH}/notepad" 0 0 2>"${TMP_PATH}/notepad"
  [ $? -ne 0 ] && return
  mv -f "${TMP_PATH}/notepad" "${USER_UP_PATH}/notepad"
  dos2unix "${USER_UP_PATH}/notepad"
}

###############################################################################
###############################################################################
if [ $# -ge 1 ]; then
  $@
else
  if [ -z "${MODEL}" ] && [ -z "${PRODUCTVER}" ] && [ -n "$(findQNAPRoot)" ]; then
    DIALOG --title "$(TEXT "Main menu")" \
      --yesno "$(TEXT "An installed QNAP system is detected on the hard disk. Do you want to try to restore it first?")" 0 0
    [ $? -eq 0 ] && tryRecoveryDSM
  fi
  # Main loop
  NEXT="m"
  [ -n "$(ls ${TMP_PATH}/pats/*.pat 2>/dev/null)" ] && NEXT="u"
  [ -f "${PART1_PATH}/.build" ] && NEXT="d"
  [ -n "${MODELID}" ] && NEXT="v"
  while true; do
    rm -f "${TMP_PATH}/menu"
    {
      echo "m \"$(TEXT "Choose a model")\""
      if [ -n "${MODELID}" ]; then
        echo "n \"$(TEXT "Choose a version")\""
      fi
      echo "u \"$(TEXT "Parse img")\""
      if [ -n "${VERSION}" ]; then
        echo "a \"$(TEXT "Addons menu")\""
        echo "o \"$(TEXT "Modules menu")\""
        echo "x \"$(TEXT "Cmdline menu")\""
      fi
      echo "v \"$(TEXT "Advanced menu")\""
      if [ -n "${MODELID}" ]; then
        if [ -n "${VERSION}" ]; then
          echo "d \"$(TEXT "Build the loader")\""
        fi
      fi
      if loaderIsConfigured; then
        echo "i \"$(TEXT "Edit model.conf")\""
        echo "q \"$(TEXT "Direct boot:") \Z4${DIRECTBOOT}\Zn\""
        echo "b \"$(TEXT "Boot the loader")\""
      fi
      echo "h \"$(TEXT "Settings menu")\""
      if [ 0$(du -m ${PART8_PATH}/dl 2>/dev/null | awk '{printf $1}') -gt 1 ]; then
        echo "c \"$(TEXT "Clean disk cache")\""
      fi
      echo "p \"$(TEXT "Update menu")\""
      echo "t \"$(TEXT "Notepad")\""
      echo "e \"$(TEXT "Exit")\""
    } >"${TMP_PATH}/menu"
    DIALOG --title "$(TEXT "Main menu")" \
      --default-item ${NEXT} --menu "$(TEXT "Choose a option")" 0 0 0 --file "${TMP_PATH}/menu" \
      2>${TMP_PATH}/resp
    [ $? -ne 0 ] && break
    case $(cat "${TMP_PATH}/resp") in
    m)
      modelMenu
      NEXT="n"
      ;;
    n)
      versionMenu
      NEXT="d"
      ;;
    u)
      ParseImg
      NEXT="d"
      ;;
    a)
      addonMenu
      NEXT="d"
      ;;
    o)
      moduleMenu
      NEXT="d"
      ;;
    x)
      cmdlineMenu
      NEXT="d"
      ;;
    v)
      advancedMenu
      NEXT="d"
      ;;
    d)
      make
      NEXT="b"
      ;;
    i)
      editModelConf
      NEXT="b"
      ;;
    q)
      DIRECTBOOT="$([ "${DIRECTBOOT}" = "false" ] && echo "true" || echo "false")"
      writeConfigKey "directboot" "${DIRECTBOOT}" "${USER_CONFIG_FILE}"
      NEXT="q"
      ;;
    b)
      boot && exit 0 || sleep 5
      ;;
    h)
      settingsMenu
      NEXT="m"
      ;;
    c)
      cleanCache
      NEXT="d"
      ;;
    p)
      updateMenu
      NEXT="d"
      ;;
    t)
      notepadMenu
      NEXT="d"
      ;;
    e)
      NEXT="e"
      while true; do
        rm -f "${TMP_PATH}/menu"
        {
          echo "p \"$(TEXT "Power off")\""
          echo "r \"$(TEXT "Reboot")\""
          echo "x \"$(TEXT "Reboot to QR")\""
          echo "y \"$(TEXT "Reboot to Recovery")\""
          #if efibootmgr | grep -q "^Boot0000"; then
          echo "b \"$(TEXT "Reboot to BIOS")\""
          #fi
          echo "s \"$(TEXT "Back to shell")\""
          echo "e \"$(TEXT "Exit")\""
        } >"${TMP_PATH}/menu"
        DIALOG --title "$(TEXT "Main menu")" \
          --default-item ${NEXT} --menu "$(TEXT "Choose a action")" 0 0 0 --file "${TMP_PATH}/menu" \
          2>${TMP_PATH}/resp
        [ $? -ne 0 ] && break
        case "$(cat ${TMP_PATH}/resp)" in
        p)
          DIALOG --title "$(TEXT "Main menu")" \
            --infobox "$(TEXT "Power off")" 0 0
          poweroff
          exit 0
          ;;
        r)
          DIALOG --title "$(TEXT "Main menu")" \
            --infobox "$(TEXT "Reboot")" 0 0
          reboot
          exit 0
          ;;
        x)
          DIALOG --title "$(TEXT "Main menu")" \
            --infobox "$(TEXT "Reboot to QR")" 0 0
          rebootTo config
          exit 0
          ;;
        y)
          DIALOG --title "$(TEXT "Main menu")" \
            --infobox "$(TEXT "Reboot to Recovery")" 0 0
          rebootTo recovery
          exit 0
          ;;
        b)
          DIALOG --title "$(TEXT "Main menu")" \
            --infobox "$(TEXT "Reboot to BIOS")" 0 0
          #efibootmgr -n 0000 >/dev/null 2>&1
          #reboot
          rebootTo bios
          exit 0
          ;;
        s)
          break 2
          ;;
        e)
          break
          ;;
        esac
      done
      ;;
    esac
  done
  clear
  echo -e "$(TEXT "Call \033[1;32mmenu.sh\033[0m to return to menu")"
  ${WORK_PATH}/init.sh
fi
