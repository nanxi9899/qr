#!/usr/bin/env bash

[ -z "${WORK_PATH}" -o ! -d "${WORK_PATH}/include" ] && WORK_PATH="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"

. ${WORK_PATH}/include/functions.sh
. ${WORK_PATH}/include/addons.sh
. ${WORK_PATH}/include/modules.sh

[ -z "${LOADER_DISK}" ] && die "$(TEXT "Loader is not init!")"

alias DIALOG='dialog --backtitle "$(backtitle)" --colors --aspect 50'

# Check partition 8 space, if < 2GiB is necessary clean cache folder
SPACELEFT=$(df -m ${PART8_PATH} 2>/dev/null | awk 'NR==2 {print $4}')
CLEARCACHE=0
if [ ${SPACELEFT:-0} -lt 430 ]; then
  CLEARCACHE=1
fi

# Get actual IP
IP="$(getIP)"
[[ "${IP}" =~ ^169\.254\..* ]] && IP=""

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
  if [ -z "${DATA}" -o ! "$(echo "${DATA}" | jq -r '.success' 2>/dev/null)" = "true" ]; then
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
    grep -qw "^${1} " "${TMP_PATH}/menu" || return 1
    resp="${1}"
  fi
  # If user change model, clean build* and pat* and SN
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

function _getKernelArch() {
  echo "x86_64"
}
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
  if [ -z "${DATA}" -o ! "$(echo "${DATA}" | jq -r '.success' 2>/dev/null)" = "true" ]; then
    MSG="$(TEXT "Network error, please check the network connection and try again.")"
    DIALOG --title "$(TEXT "Version")" \
      --msgbox "${MSG}" 0 0
    return 1
  fi
  echo "${DATA}" | jq '.downloads.firmware[] | select(.category == "QTS" and (.name == "QTS" or .name == "QuTS hero")) | .version' >"${TMP_PATH}/menu"
  if [ ! -s "${TMP_PATH}/menu" ]; then
    MSG="$(TEXT "No available versions to choose, please rechoose another model.")"
    DIALOG --title "$(TEXT "Version")" \
      --msgbox "${MSG}" 0 0
    return 1
  fi
  if [ -z "${1}" ]; then
    DIALOG --title "$(TEXT "Version")" \
      --no-items --menu "$(TEXT "Choose a version")" 0 0 0 --file "${TMP_PATH}/menu" \
      2>${TMP_PATH}/resp
    [ $? -ne 0 ] && return 1
    resp=$(cat ${TMP_PATH}/resp)
    [ -z "${resp}" ] && return
  else
    if ! grep -q "${1}" "${TMP_PATH}/menu"; then return 1; fi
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
  # Loop menu
  while true; do
    # Read addons from user config
    unset ADDONS
    declare -A ADDONS
    while IFS=': ' read KEY VALUE; do
      [ -n "${KEY}" ] && ADDONS["${KEY}"]="${VALUE}"
    done <<<$(readConfigMap "addons" "${USER_CONFIG_FILE}")

    DIALOG --title "$(TEXT "Addons")" \
      --default-item ${NEXT} --menu "$(TEXT "Choose a option")" 0 0 0 \
      a "$(TEXT "Add an addon")" \
      d "$(TEXT "Delete addons")" \
      s "$(TEXT "Show all addons")" \
      u "$(TEXT "Upload a external addon")" \
      e "$(TEXT "Exit")" \
      2>${TMP_PATH}/resp
    [ $? -ne 0 ] && return
    case "$(cat ${TMP_PATH}/resp)" in
    a)
      rm -f "${TMP_PATH}/menu"
      while read ADDON DESC; do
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
        --menu "$(TEXT "Select an addon")" 0 0 0 --file "${TMP_PATH}/menu" \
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
      MSG=""
      MSG+="$(TEXT "Name with color \"\Z4blue\Zn\" have been added, with color \"black\" are not added.\n\n")"
      while read MODULE DESC; do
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
        MSG=""
        MSG+="$(TEXT "This feature is only available when accessed via ssh (Requires a terminal that supports ZModem protocol).\n")"
        DIALOG --title "$(TEXT "Addons")" \
          --msgbox "${MSG}" 0 0
        continue
      fi
      DIALOG --title "$(TEXT "Addons")" \
        --msgbox "$(TEXT "Please upload the *.addons file.")" 0 0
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
        if [ -d "${ADDONS_PATH}/$(basename ${USER_FILE} .addons)" ]; then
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
    DIALOG --title "$(TEXT "Modules")" \
      --default-item ${NEXT} --menu "$(TEXT "Choose a option")" 0 0 0 \
      s "$(TEXT "Show/Select modules")" \
      l "$(TEXT "Select loaded modules")" \
      u "$(TEXT "Upload a external module")" \
      p "$(TEXT "Priority use of official drivers:") \Z4${ODP}\Zn" \
      f "$(TEXT "Edit modules that need to be copied to QNAP")" \
      b "$(TEXT "modprobe blacklist")" \
      e "$(TEXT "Exit")" \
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
        while IFS=': ' read KEY VALUE; do
          [ -n "${KEY}" ] && USERMODULES["${KEY}"]="${VALUE}"
        done <<<$(readConfigMap "modules" "${USER_CONFIG_FILE}")
        rm -f "${TMP_PATH}/opts"
        while read ID DESC; do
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
        0) # ok-button
          resp=$(cat ${TMP_PATH}/resp)
          writeConfigKey "modules" "{}" "${USER_CONFIG_FILE}"
          for ID in ${resp}; do
            writeConfigKey "modules.\"${ID}\"" "" "${USER_CONFIG_FILE}"
          done
          touch ${PART1_PATH}/.build
          break
          ;;
        3) # extra-button
          writeConfigKey "modules" "{}" "${USER_CONFIG_FILE}"
          while read ID DESC; do
            writeConfigKey "modules.\"${ID}\"" "" "${USER_CONFIG_FILE}"
          done <<<${ALLMODULES}
          touch ${PART1_PATH}/.build
          ;;
        2) # help-button
          writeConfigKey "modules" "{}" "${USER_CONFIG_FILE}"
          touch ${PART1_PATH}/.build
          ;;
        1) # cancel-button
          break
          ;;
        255) # ESC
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
        MSG+="$(TEXT "This feature is only available when accessed via ssh (Requires a terminal that supports ZModem protocol).\n")"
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
      if [ -n "${USER_FILE}" -a "${USER_FILE##*.}" = "ko" ]; then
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
        if [[ ${VALUE} = *" "* ]]; then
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
    echo "a \"$(TEXT "Add/Edit a cmdline item")\"" >"${TMP_PATH}/menu"
    echo "d \"$(TEXT "Show/Delete cmdline items")\"" >>"${TMP_PATH}/menu"
    if [ -n "${MODEL}" ]; then
      echo "s \"$(TEXT "Define SN")\"" >>"${TMP_PATH}/menu"
    fi
    echo "e \"$(TEXT "Exit")\"" >>"${TMP_PATH}/menu"
    DIALOG --title "$(TEXT "Cmdline")" \
      --menu "$(TEXT "Choose a option")" 0 0 0 --file "${TMP_PATH}/menu" \
      2>${TMP_PATH}/resp
    [ $? -ne 0 ] && return
    case "$(cat ${TMP_PATH}/resp)" in
    a)
      MSG=""
      MSG+="$(TEXT "Commonly used cmdlines:\n")"
      MSG+="$(TEXT " * \Z4init_debug=yes\Zn\n    enter init debug mode.\n")"
      MSG+="$(TEXT " * \Z4disable_mtrr_trim=\Zn\n    disables kernel trim any uncacheable memory out.\n")"
      MSG+="$(TEXT " * \Z4intel_idle.max_cstate=1\Zn\n    Set the maximum C-state depth allowed by the intel_idle driver.\n")"
      MSG+="$(TEXT " * \Z4pcie_port_pm=off\Zn\n    Turn off the power management of the PCIe port.\n")"
      MSG+="$(TEXT " * \Z4libata.force=noncq\Zn\n    Disable NCQ for all SATA ports.\n")"
      MSG+="$(TEXT " * \Z4i915.enable_guc=2\Zn\n    Enable the GuC firmware on Intel graphics hardware.(value: 1,2 or 3)\n")"
      MSG+="$(TEXT " * \Z4i915.max_vfs=7\Zn\n    Set the maximum number of virtual functions (VFs) that can be created for Intel graphics hardware.\n")"
      MSG+="$(TEXT " * \Z4i915.modeset=0\Zn\n    Disable the kernel mode setting (KMS) feature of the i915 driver.\n")"
      MSG+="$(TEXT " * \Z4apparmor.mode=complain\Zn\n    Set the AppArmor security module to complain mode.\n")"
      MSG+="$(TEXT " * \Z4pci=nommconf\Zn\n    Disable the use of Memory-Mapped Configuration for PCI devices(use this parameter cautiously).\n")"
      MSG+="$(TEXT " * \Z4consoleblank=300\Zn\n    Set the console to auto turnoff display 300 seconds after no activity (measured in seconds).\n")"
      MSG+="$(TEXT "Please enter the parameter key and value you need to add.\n")"

      LINENUM=0
      while read -r line; do LINENUM=$((LINENUM + 1 + ${#line} / 96)); done <<<"$(printf "${MSG}")" # When the width is 100, each line displays 96 characters.
      LINENUM=$((${LINENUM:-0} + 9))                                                                # When there are 2 parameters, 9 is the minimum value to include 1 line of MSG.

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
        0) # ok-button
          NAME="$(cat "${TMP_PATH}/resp" | sed -n '1p')"
          VALUE="$(cat "${TMP_PATH}/resp" | sed -n '2p')"
          [[ "${NAME}" = *= ]] && NAME="${NAME%?}"
          [[ "${VALUE}" = =* ]] && VALUE="${VALUE#*=}"
          if [ -z "${NAME//\"/}" ]; then
            DIALOG --title "$(TEXT "Cmdline")" \
              --yesno "$(TEXT "Invalid parameter name, retry?")" 0 0
            [ $? -eq 0 ] && continue || break
          fi
          writeConfigKey "cmdline.\"${NAME//\"/}\"" "${VALUE}" "${USER_CONFIG_FILE}"
          break
          ;;
        1) # cancel-button
          break
          ;;
        255) # ESC
          break
          ;;
        esac
      done
      ;;
    d)
      # Read cmdline from user config
      unset CMDLINE
      declare -A CMDLINE
      while IFS=': ' read KEY VALUE; do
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
        0) # ok-button
          sn="$(cat "${TMP_PATH}/resp" | sed -n '1p' | sed 's/.*/\U&/')"
          if [ -z "${sn}" ]; then
            DIALOG --title "$(TEXT "Cmdline")" \
              --yesno "$(TEXT "Invalid SN, retry?")" 0 0
            [ $? -eq 0 ] && break
          fi
          SN="${sn}"
          writeConfigKey "sn" "${SN}" "${USER_CONFIG_FILE}"
          break
          ;;
        3) # extra-button
          sn=$(generateSerial)
          ;;
        1) # cancel-button
          break
          ;;
        255) # ESC
          break
          ;;
        esac
      done
      ;;
    e) return ;;
    esac
  done
}

###############################################################################
# Extract linux and ramdisk files from the QNAP .pat
function extractQnapFiles() {
  IMGURL="$(readConfigKey "imgurl" "${USER_CONFIG_FILE}")"
  IMGSUM="$(readConfigKey "imgsum" "${USER_CONFIG_FILE}")"

  ZIPFILE="${IMGURL##*\/}"
  ZIPPATH="${PART8_PATH}/dl/${ZIPFILE}"
  IMGNAME="${ZIPFILE%.zip}"

  if [ -f "${ZIPPATH}" ]; then
    echo "$(printf "$(TEXT "%s cached.")" "${ZIPFILE}")"
  else
    # If we have little disk space, clean cache folder
    if [ ${CLEARCACHE} -eq 1 ]; then
      echo "$(TEXT "Cleaning cache ...")"
      rm -rf "${PART8_PATH}/dl"
      CLEARCACHE=0
    fi
    mkdir -p "${PART8_PATH}/dl"

    echo "$(printf "$(TEXT "Downloading %s ...")" "${ZIPFILE}")"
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
    if [ ${RET} -ne 0 -o ${STATUS:-0} -ne 200 ]; then
      rm -f "${ZIPPATH}"
      MSG="$(printf "$(TEXT "Check internet or cache disk space.\nError: %d:%d\n(Please via https://curl.se/libcurl/c/libcurl-errors.html check error description.)")" "${RET}" "${STATUS}")"
      echo -e "${MSG}" >"${LOG_FILE}"
      return 1
    fi
  fi

  echo -n "$(printf "$(TEXT "Checking hash of %s: ")" "${ZIPFILE}")"
  if [ "$(md5sum ${ZIPPATH} | awk '{print $1}')" != "${IMGSUM}" ]; then
    rm -f ${ZIPPATH}
    echo -e "$(TEXT "md5 hash of zip not match, Please reget zip data from the version menu and try again!")" >"${LOG_FILE}"
    return 1
  fi
  echo "$(TEXT "OK")"

  echo -n "$(TEXT "Extracting zip ...")"
  rm -f "${TMP_PATH}/${IMGNAME}.img"
  unzip "${ZIPPATH}" -d "${TMP_PATH}" >"${LOG_FILE}" 2>&1
  if [ $? -ne 0 -o ! -f "${TMP_PATH}/${IMGNAME}.img" ]; then
    return 1
  fi
  echo "$(TEXT "OK")"
  echo -n "$(TEXT "Encrypting img ...")"
  rm -f "${TMP_PATH}/${IMGNAME}.tar.gz"
  ${WORK_PATH}/qnaptool/PC1 d QNAPNASVERSION4 "${TMP_PATH}/${IMGNAME}.img" "${TMP_PATH}/${IMGNAME}.tar.gz" >"${LOG_FILE}" 2>&1
  if [ $? -ne 0 -o ! -f "${TMP_PATH}/${IMGNAME}.tar.gz" ]; then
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
  if [ $? -ne 0 -o ! -f "${UNTAR_IMG_PATH}/initrd.boot" ]; then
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
function make() {
  ARCH="$(_getKernelArch)"
  KVER="$(_getKernelVer)"

  function __make() {
    if [ ! -f "${ORI_ZIMAGE_FILE}" -o ! -f "${ORI_INITRD_FILE}" ]; then
      extractQnapFiles
      [ $? -ne 0 ] && return 1
    fi

    while true; do
      SIZE=256 # initrd-dsm + zImage-dsm ≈ 210M
      SPACELEFT=$(df -m ${PART8_PATH} 2>/dev/null | awk 'NR==2 {print $4}')
      ZIMAGESIZE=$(du -m ${MOD_ZIMAGE_FILE} 2>/dev/null | awk '{print $1}')
      RDGZSIZE=$(du -m ${MOD_INITRD_FILE} 2>/dev/null | awk '{print $1}')
      SPACEALL=$((${SPACELEFT:-0} + ${ZIMAGESIZE:-0} + ${RDGZSIZE:-0}))
      [ ${SPACEALL:-0} -ge ${SIZE} ] && break
      echo -e "$(TEXT "No disk space left, please clean the cache and try again!")" >"${LOG_FILE}"
      return 1
    done

    ${WORK_PATH}/patch.sh
    if [ $? -ne 0 ]; then
      echo -e "$(TEXT "Do not patched,\nPlease upgrade the bootloader version and try again.\nPatch error:\n")$(cat "${LOG_FILE}")"
      return 1
    fi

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
    DIALOG --title "$(TEXT "Edit with caution")" \
      --msgbox "${ERRORS}" 0 0
  done
  OLDMODEL=${MODEL}
  OLDPRODUCTVER=${PRODUCTVER}
  OLDBUILDNUM=${BUILDNUM}
  MODEL="$(readConfigKey "model" "${USER_CONFIG_FILE}")"
  PRODUCTVER="$(readConfigKey "productver" "${USER_CONFIG_FILE}")"
  BUILDNUM="$(readConfigKey "buildnum" "${USER_CONFIG_FILE}")"
  SN="$(readConfigKey "sn" "${USER_CONFIG_FILE}")"

  if [ "${MODEL}" != "${OLDMODEL}" -o "${PRODUCTVER}" != "${OLDPRODUCTVER}" -o "${BUILDNUM}" != "${OLDBUILDNUM}" ]; then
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
# Set static IP
function setStaticIP() {
  ETHX=$(ls /sys/class/net/ 2>/dev/null | grep -v lo)
  for ETH in ${ETHX}; do
    MACR="$(cat /sys/class/net/${ETH}/address 2>/dev/null | sed 's/://g')"
    IPR="$(readConfigKey "network.${MACR}" "${USER_CONFIG_FILE}")"
    IFS='/' read -r -a IPRA <<<"${IPR}"

    MSG="$(printf "$(TEXT "Set to %s: (Delete if empty)")" "${ETH}(${MACR})")"
    while true; do
      DIALOG --title "$(TEXT "Advanced")" \
        --form "${MSG}" 10 60 4 "address" 1 1 "${IPRA[0]}" 1 9 36 16 "netmask" 2 1 "${IPRA[1]}" 2 9 36 16 "gateway" 3 1 "${IPRA[2]}" 3 9 36 16 "dns" 4 1 "${IPRA[3]}" 4 9 36 16 \
        2>"${TMP_PATH}/resp"
      RET=$?
      case ${RET} in
      0) # ok-button
        DIALOG --title "$(TEXT "Advanced")" \
          --infobox "$(TEXT "Setting IP ...")" 0 0
        address="$(cat "${TMP_PATH}/resp" | sed -n '1p')"
        netmask="$(cat "${TMP_PATH}/resp" | sed -n '2p')"
        gateway="$(cat "${TMP_PATH}/resp" | sed -n '3p')"
        dnsname="$(cat "${TMP_PATH}/resp" | sed -n '4p')"
        if [ -z "${address}" ]; then
          deleteConfigKey "network.${MACR}" "${USER_CONFIG_FILE}"
        else
          ip addr flush dev ${ETH}
          ip addr add ${address}/${netmask:-"255.255.255.0"} dev ${ETH}
          if [ -n "${gateway}" ]; then
            ip route add default via ${gateway} dev ${ETH}
          fi
          if [ -n "${dnsname:-${gateway}}" ]; then
            sed -i "/nameserver ${dnsname:-${gateway}}/d" /etc/resolv.conf
            echo "nameserver ${dnsname:-${gateway}}" >>/etc/resolv.conf
          fi
          writeConfigKey "network.${MACR}" "${address}/${netmask}/${gateway}/${dnsname}" "${USER_CONFIG_FILE}"
          IP="$(getIP)"
          sleep 1
        fi
        touch ${PART1_PATH}/.build
        break
        ;;
      1) # cancel-button
        break
        ;;
      255) # ESC
        break 2
        ;;
      esac
    done
  done
}

###############################################################################
# Set wireless account
function setWirelessAccount() {
  DIALOG --title "$(TEXT "Advanced")" \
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
    DIALOG --title "$(TEXT "Advanced")" \
      --form "${MSG}" ${LINENUM:-16} 70 2 "SSID" 1 1 "${SSID}" 1 7 58 0 " PSK" 2 1 "${PSK}" 2 7 58 0 \
      2>"${TMP_PATH}/resp"
    RET=$?
    case ${RET} in
    0) # ok-button
      SSID="$(cat "${TMP_PATH}/resp" | sed -n '1p')"
      PSK="$(cat "${TMP_PATH}/resp" | sed -n '2p')"
      if [ -z "${SSID}" -o -z "${PSK}" ]; then
        DIALOG --title "$(TEXT "Advanced")" \
          --yesno "$(TEXT "Invalid SSID/PSK, retry?")" 0 0
        [ $? -eq 0 ] && continue || break
      fi
      (
        rm -f ${PART1_PATH}/wpa_supplicant.conf
        echo "ctrl_interface=/var/run/wpa_supplicant" >>${PART1_PATH}/wpa_supplicant.conf
        echo "update_config=1" >>${PART1_PATH}/wpa_supplicant.conf
        echo "network={" >>${PART1_PATH}/wpa_supplicant.conf
        echo "        ssid=\"${SSID}\"" >>${PART1_PATH}/wpa_supplicant.conf
        echo "        psk=\"${PSK}\"" >>${PART1_PATH}/wpa_supplicant.conf
        echo "}" >>${PART1_PATH}/wpa_supplicant.conf

        for ETH in $(ls /sys/class/net/ 2>/dev/null | grep wlan); do
          connectwlanif "${ETH}" && sleep 1
          MACR="$(cat /sys/class/net/${ETH}/address 2>/dev/null | sed 's/://g')"
          IPR="$(readConfigKey "network.${MACR}" "${USER_CONFIG_FILE}")"
          if [ -n "${IPR}" ]; then
            ip addr add ${IPC}/24 dev ${ETH}
            sleep 1
          fi
        done
      ) 2>&1 | DIALOG --title "$(TEXT "Advanced")" \
        --progressbox "$(TEXT "Setting ...")" 20 100
      break
      ;;
    1) # cancel-button
      break
      ;;
    255) # ESC
      break
      ;;
    esac
  done
  return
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
      if lsscsi -b 2>/dev/null | grep -v - | grep -q "\[${P}:"; then
        DUMMY="$([ "$(cat /sys/class/scsi_host/host${P}/ahci_port_cmd 2>/dev/null)" = "0" ] && echo 1 || echo 2)"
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
    PORTNUM=$(lsscsi -b 2>/dev/null | grep -v - | grep "\[${PORT}:" | wc -l)
    MSG+="\Zb${NAME}\Zn\nNumber: ${PORTNUM}\n"
    NUMPORTS=$((${NUMPORTS} + ${PORTNUM}))
  done
  [ $(lspci -d ::107 2>/dev/null | wc -l) -gt 0 ] && MSG+="\nSerial Attached SCSI:\n"
  for PCI in $(lspci -d ::107 2>/dev/null | awk '{print $1}'); do
    NAME=$(lspci -s "${PCI}" 2>/dev/null | sed "s/\ .*://")
    PORT=$(ls -l /sys/class/scsi_host 2>/dev/null | grep "${PCI}" | awk -F'/' '{print $NF}' | sed 's/host//' | sort -n)
    PORTNUM=$(lsscsi -b 2>/dev/null | grep -v - | grep "\[${PORT}:" | wc -l)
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
    PORTNUM=$(lsscsi -b 2>/dev/null | grep -v - | grep "\[${PORT}:" | wc -l)
    [ ${PORTNUM} -eq 0 ] && continue
    MSG+="\Zb${NAME}\Zn\nNumber: ${PORTNUM}\n"
    NUMPORTS=$((${NUMPORTS} + ${PORTNUM}))
  done
  [ $(ls -l /sys/class/mmc_host 2>/dev/null | grep mmc_host | wc -l) -gt 0 ] && MSG+="\nMMC:\n"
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
    PORTNUM=$(lsscsi -b 2>/dev/null | grep -v - | grep "\[N:${PORT}:" | wc -l)
    MSG+="\Zb${NAME}\Zn\nNumber: ${PORTNUM}\n"
    NUMPORTS=$((${NUMPORTS} + ${PORTNUM}))
  done
  if [ $(lsblk -dpno KNAME,SUBSYSTEMS 2>/dev/null | grep 'vmbus:acpi' | wc -l) -gt 0 ]; then
    MSG+="\nVMBUS:\n"
    NAME="vmbus:acpi"
    PORTNUM=$(lsblk -dpno KNAME,SUBSYSTEMS 2>/dev/null | grep 'vmbus:acpi' | wc -l)
    MSG+="\Zb${NAME}\Zn\nNumber: ${PORTNUM}\n"
    NUMPORTS=$((${NUMPORTS} + ${PORTNUM}))
  fi
  MSG+="\n"
  MSG+="$(printf "$(TEXT "\nTotal of ports: %s\n")" "${NUMPORTS}")"
  MSG+="$(TEXT "\nPorts with color \Z1red\Zn as DUMMY, color \Z2\Zbgreen\Zn has drive connected.")"
  [ ${NUMPORTS} -eq 0 ] && MSG="\n$(TEXT "No disk found!")"
  DIALOG --title "$(TEXT "Advanced")" \
    --msgbox "${MSG}" 0 0
  return
}

###############################################################################
# Format disk
function formatDisks() {
  rm -f "${TMP_PATH}/opts"
  while read KNAME ID SIZE TYPE PKNAME; do
    [ "${KNAME}" = "N/A" ] && continue
    [[ "${KNAME}" = /dev/md* ]] && continue
    [ "${KNAME}" = "${LOADER_DISK}" -o "${PKNAME}" = "${LOADER_DISK}" ] && continue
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
    if [[ "${I}" = /dev/mmc* ]]; then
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
  while read KNAME ID SIZE PKNAME; do
    [ "${KNAME}" = "N/A" ] && continue
    [ "${KNAME}" = "${LOADER_DISK}" -o "${PKNAME}" = "${LOADER_DISK}" ] && continue
    printf "\"%s\" \"%-6s %s\" \"off\"\n" "${KNAME}" "${SIZE}" "${ID}" >>"${TMP_PATH}/opts"
  done <<<$(lsblk -Jpno KNAME,ID,SIZE,PKNAME 2>/dev/null | sed 's|null|"N/A"|g' | jq -r '.blockdevices[] | "\(.kname) \(.id) \(.size) \(.pkname)"' 2>/dev/null)
  if [ ! -f "${TMP_PATH}/opts" ]; then
    DIALOG --title "$(TEXT "Advanced")" \
      --msgbox "$(TEXT "No disk found!")" 0 0
    return
  fi
  DIALOG --title "$(TEXT "Advanced")" \
    --radiolist "$(TEXT "Choose a disk to clone to")" 0 0 0 --file "${TMP_PATH}/opts" \
    2>${TMP_PATH}/resp
  [ $? -ne 0 ] && return
  RESP=$(cat "${TMP_PATH}/resp")
  if [ -z "${RESP}" ]; then
    DIALOG --title "$(TEXT "Advanced")" \
      --msgbox "$(TEXT "No disk selected!")" 0 0
    return
  else
    SIZE=$(df -m ${RESP} 2>/dev/null | awk 'NR==2 {print $2}')
    if [ ${SIZE:-0} -lt 1792 ]; then
      DIALOG --title "$(TEXT "Advanced")" \
        --msgbox "$(printf "$(TEXT "Disk %s size is less than 2GB and cannot be cloned!")" "${RESP}")" 0 0
      return
    fi
    MSG=""
    MSG+="$(printf "$(TEXT "Warning:\nDisk %s will be formatted and written to the bootloader. Please confirm that important data has been backed up. \nDo you want to continue?")" "${RESP}")"
    DIALOG --title "$(TEXT "Advanced")" \
      --yesno "${MSG}" 0 0
    [ $? -ne 0 ] && return
  fi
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
    # SIZEOFDISK=$(cat /sys/block/${RESP/\/dev\//}/size)
    # ENDSECTOR=$(($(fdisk -l ${RESP} | grep "${NEW_BLDISK_P8}" | awk '{print $3}') + 1))
    # if [ ${SIZEOFDISK}0 -ne ${ENDSECTOR}0 ]; then
    #   echo -e "\033[1;36mResizing ${NEW_BLDISK_P8}\033[0m"
    #   echo -e "d\n\nn\n\n\n\n\nn\nw" | fdisk "${RESP}" >/dev/null 2>&1
    #   resize2fs "${NEW_BLDISK_P8}"
    #   fdisk -l "${RESP}"
    #   sleep 1
    # fi
    function __umountNewBlDisk() {
      umount "${TMP_PATH}/sdX1" 2>/dev/null
      umount "${TMP_PATH}/sdX2" 2>/dev/null
      umount "${TMP_PATH}/sdX3" 2>/dev/null
      umount "${TMP_PATH}/sdX5" 2>/dev/null
      umount "${TMP_PATH}/sdX8" 2>/dev/null
    }
    mkdir -p "${TMP_PATH}/sdX1"
    mkdir -p "${TMP_PATH}/sdX2"
    mkdir -p "${TMP_PATH}/sdX3"
    mkdir -p "${TMP_PATH}/sdX5"
    mkdir -p "${TMP_PATH}/sdX8"
    mount "${NEW_BLDISK_P1}" "${TMP_PATH}/sdX1" || (
      echo "$(printf "$(TEXT "Can't mount %s.")" "${NEW_BLDISK_P1}")" >"${LOG_FILE}"
      __umountNewBlDisk
      break
    )
    mount "${NEW_BLDISK_P2}" "${TMP_PATH}/sdX2" || (
      echo "$(printf "$(TEXT "Can't mount %s.")" "${NEW_BLDISK_P2}")" >"${LOG_FILE}"
      __umountNewBlDisk
      break
    )
    mount "${NEW_BLDISK_P3}" "${TMP_PATH}/sdX3" || (
      echo "$(printf "$(TEXT "Can't mount %s.")" "${NEW_BLDISK_P3}")" >"${LOG_FILE}"
      __umountNewBlDisk
      break
    )
    mount "${NEW_BLDISK_P5}" "${TMP_PATH}/sdX5" || (
      echo "$(printf "$(TEXT "Can't mount %s.")" "${NEW_BLDISK_P5}")" >"${LOG_FILE}"
      __umountNewBlDisk
      break
    )
    mount "${NEW_BLDISK_P8}" "${TMP_PATH}/sdX8" || (
      echo "$(printf "$(TEXT "Can't mount %s.")" "${NEW_BLDISK_P8}")" >"${LOG_FILE}"
      __umountNewBlDisk
      break
    )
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

    cp -vRf "${PART1_PATH}/". "${TMP_PATH}/sdX1/" || (
      echo "$(printf "$(TEXT "Can't copy to %s.")" "${NEW_BLDISK_P1}")" >"${LOG_FILE}"
      __umountNewBlDisk
      break
    )
    cp -vRf "${PART2_PATH}/". "${TMP_PATH}/sdX2/" || (
      echo "$(printf "$(TEXT "Can't copy to %s.")" "${NEW_BLDISK_P2}")" >"${LOG_FILE}"
      __umountNewBlDisk
      break
    )
    cp -vRf "${PART3_PATH}/". "${TMP_PATH}/sdX3/" || (
      echo "$(printf "$(TEXT "Can't copy to %s.")" "${NEW_BLDISK_P3}")" >"${LOG_FILE}"
      __umountNewBlDisk
      break
    )
    cp -vRf "${PART5_PATH}/". "${TMP_PATH}/sdX5/" || (
      echo "$(printf "$(TEXT "Can't copy to %s.")" "${NEW_BLDISK_P5}")" >"${LOG_FILE}"
      __umountNewBlDisk
      break
    )
    cp -vRf "${PART8_PATH}/". "${TMP_PATH}/sdX8/" || (
      echo "$(printf "$(TEXT "Can't copy to %s.")" "${NEW_BLDISK_P8}")" >"${LOG_FILE}"
      __umountNewBlDisk
      break
    )
    sync
    __umountNewBlDisk
    sleep 3
  ) 2>&1 | DIALOG --title "$(TEXT "Advanced")" \
    --progressbox "$(TEXT "Cloning ...")" 20 100
  if [ -f "${LOG_FILE}" ]; then
    DIALOG --title "$(TEXT "Advanced")" \
      --msgbox "$(cat ${LOG_FILE})" 0 0
  else
    DIALOG --title "$(TEXT "Advanced")" \
      --msgbox "$(printf "$(TEXT "Bootloader has been cloned to disk %s, please remove the current bootloader disk!\nReboot?")" "${RESP}")" 0 0
    rebootTo config
  fi
  return
}

function reportBugs() {
  rm -rf "${TMP_PATH}/logs" "${TMP_PATH}/logs.tar.gz"
  MSG=""
  SYSLOG=0
  DSMROOTS="$(findDSMRoot)"
  if [ -n "${DSMROOTS}" ]; then
    mkdir -p "${TMP_PATH}/mdX"
    for I in ${DSMROOTS}; do
      mount -t ext4 "${I}" "${TMP_PATH}/mdX"
      [ $? -ne 0 ] && continue
      mkdir -p "${TMP_PATH}/logs/md0/log"
      cp -rf ${TMP_PATH}/mdX/.log.junior "${TMP_PATH}/logs/md0"
      cp -rf ${TMP_PATH}/mdX/var/log/messages ${TMP_PATH}/mdX/var/log/*.log "${TMP_PATH}/logs/md0/log"
      SYSLOG=1
      umount "${TMP_PATH}/mdX"
    done
    rm -rf "${TMP_PATH}/mdX"
  fi
  if [ ${SYSLOG} -eq 1 ]; then
    MSG+="$(TEXT "Find the system logs!\n")"
  else
    MSG+="$(TEXT "Not Find system logs!\n")"
  fi

  PSTORE=0
  if [ -n "$(ls /sys/fs/pstore 2>/dev/null)" ]; then
    mkdir -p "${TMP_PATH}/logs/pstore"
    cp -rf /sys/fs/pstore/* "${TMP_PATH}/logs/pstore"
    [ -n "$(ls /sys/fs/pstore/*.z 2>/dev/null)" ] && zlib-flate -uncompress </sys/fs/pstore/*.z >"${TMP_PATH}/logs/pstore/ps.log" 2>/dev/null
    PSTORE=1
  fi
  if [ ${PSTORE} -eq 1 ]; then
    MSG+="$(TEXT "Find the pstore logs!\n")"
  else
    MSG+="$(TEXT "Not Find pstore logs!\n")"
  fi

  ADDONS=0
  if [ -d "${PART1_PATH}/logs" ]; then
    mkdir -p "${TMP_PATH}/logs/addons"
    cp -rf "${PART1_PATH}/logs"/* "${TMP_PATH}/logs/addons"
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
    tar -czf "${TMP_PATH}/logs.tar.gz" -C "${TMP_PATH}" logs
    if [ -z "${SSH_TTY}" ]; then # web
      mv -f "${TMP_PATH}/logs.tar.gz" "/var/www/data/logs.tar.gz"
      URL="http://$(getIP)/logs.tar.gz"
      MSG+="$(printf "$(TEXT "Please via %s to download the logs,\nAnd go to github to create an issue and upload the logs.")" "${URL}")"
    else
      sz -be -B 536870912 "${TMP_PATH}/logs.tar.gz"
      MSG+="$(TEXT "Please go to github to create an issue and upload the logs.")"
    fi
  fi
  DIALOG --title "$(TEXT "Advanced")" \
    --msgbox "${MSG}" 0 0
}

###############################################################################
# Set proxy
# $1 - KEY
function setProxy() {
  RET=1
  PROXY=$(readConfigKey "${1}" "${USER_CONFIG_FILE}")
  while true; do
    [ "${1}" = "global_proxy" ] && EG="http://192.168.1.1:7981/" || EG="https://mirror.ghproxy.com/"
    DIALOG --title "$(TEXT "Advanced")" \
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
      DIALOG --title "$(TEXT "Advanced")" \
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
# Advanced menu
function advancedMenu() {
  NEXT="q"
  while true; do
    rm -f "${TMP_PATH}/menu"
    if [ "${DIRECTBOOT}" = "false" ]; then
      echo "i \"$(TEXT "Timeout of get ip in boot:") \Z4${BOOTIPWAIT}\Zn\"" >>"${TMP_PATH}/menu"
      echo "w \"$(TEXT "Timeout of boot wait:") \Z4${BOOTWAIT}\Zn\"" >>"${TMP_PATH}/menu"
      echo "k \"$(TEXT "kernel switching method:") \Z4${KERNELWAY}\Zn\"" >>"${TMP_PATH}/menu"
    fi
    echo "n \"$(TEXT "Reboot on kernel panic:") \Z4${KERNELPANIC}\Zn\"" >>"${TMP_PATH}/menu"
    echo "0 \"$(TEXT "Custom patch script # Developer")\"" >>"${TMP_PATH}/menu"
    echo "u \"$(TEXT "Edit user config file manually")\"" >>"${TMP_PATH}/menu"
    echo "h \"$(TEXT "Edit grub.cfg file manually")\"" >>"${TMP_PATH}/menu"
    if [ ! "LOCALBUILD" = "${LOADER_DISK}" ]; then
      echo "m \"$(TEXT "Set static IP")\"" >>"${TMP_PATH}/menu"
      echo "3 \"$(TEXT "Set wireless account")\"" >>"${TMP_PATH}/menu"
      echo "s \"$(TEXT "Show disks information")\"" >>"${TMP_PATH}/menu"
      echo "f \"$(TEXT "Format disk(s) # Without loader disk")\"" >>"${TMP_PATH}/menu"
      echo "t \"$(TEXT "Try to recovery a QNAP installed system")\"" >>"${TMP_PATH}/menu"
      echo "r \"$(TEXT "Clone bootloader disk to another disk")\"" >>"${TMP_PATH}/menu"
      echo "v \"$(TEXT "Report bugs to the author")\"" >>"${TMP_PATH}/menu"
      echo "o \"$(TEXT "Install development tools")\"" >>"${TMP_PATH}/menu"
      echo "p \"$(TEXT "Save modifications of '/opt/qr'")\"" >>"${TMP_PATH}/menu"
    fi
    echo "g \"$(TEXT "Show QR logo:") \Z4${QNAPLOGO}\Zn\"" >>"${TMP_PATH}/menu"
    echo "1 \"$(TEXT "Set global proxy")\"" >>"${TMP_PATH}/menu"
    echo "2 \"$(TEXT "Set github proxy")\"" >>"${TMP_PATH}/menu"
    echo "! \"$(TEXT "Vigorously miracle")\"" >>"${TMP_PATH}/menu"
    echo "e \"$(TEXT "Exit")\"" >>"${TMP_PATH}/menu"

    DIALOG --title "$(TEXT "Advanced")" \
      --default-item "${NEXT}" --menu "$(TEXT "Advanced option")" 0 0 0 --file "${TMP_PATH}/menu" \
      2>${TMP_PATH}/resp
    [ $? -ne 0 ] && break
    case $(cat "${TMP_PATH}/resp") in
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
    k)
      [ "${KERNELWAY}" = "kexec" ] && KERNELWAY='power' || KERNELWAY='kexec'
      writeConfigKey "kernelway" "${KERNELWAY}" "${USER_CONFIG_FILE}"
      NEXT="k"
      ;;
    n)
      rm -f "${TMP_PATH}/opts"
      echo "5 \"Reboot after 5 seconds\"" >>"${TMP_PATH}/opts"
      echo "0 \"No reboot\"" >>"${TMP_PATH}/opts"
      echo "-1 \"Restart immediately\"" >>"${TMP_PATH}/opts"
      DIALOG --title "$(TEXT "Advanced")" \
        --default-item "${KERNELPANIC}" --menu "$(TEXT "Choose a time(seconds)")" 0 0 0 --file "${TMP_PATH}/opts" \
        2>${TMP_PATH}/resp
      [ $? -ne 0 ] && continue
      resp=$(cat ${TMP_PATH}/resp 2>/dev/null)
      [ -z "${resp}" ] && continue
      KERNELPANIC=${resp}
      writeConfigKey "kernelpanic" "${KERNELPANIC}" "${USER_CONFIG_FILE}"
      NEXT="n"
      ;;

    0)
      MSG=""
      MSG+="$(TEXT "This option is only informative.\n\n")"
      MSG+="$(TEXT "This program reserves an interface for ramdisk custom patch scripts.\n")"
      MSG+="$(TEXT "Call timing: called before ramdisk packaging.\n")"
      MSG+="$(TEXT "Location: /mnt/p3/scripts/*.sh\n")"
      DIALOG --title "$(TEXT "Advanced")" \
        --msgbox "${MSG}" 0 0
      NEXT="e"
      ;;
    u)
      editUserConfig
      NEXT="e"
      ;;
    h)
      editGrubCfg
      NEXT="e"
      ;;
    m)
      setStaticIP
      NEXT="e"
      ;;
    3)
      setWirelessAccount
      NEXT="e"
      ;;
    s)
      showDisksInfo
      NEXT="e"
      ;;
    f)
      formatDisks
      NEXT="e"
      ;;
    t)
      tryRecoveryQNAP
      NEXT="e"
      ;;
    r)
      cloneBootloaderDisk
      NEXT="e"
      ;;
    v)
      reportBugs
      NEXT="e"
      ;;
    o)
      DIALOG --title "$(TEXT "Advanced")" \
        --yesno "$(TEXT "This option only installs opkg package management, allowing you to install more tools for use and debugging. Do you want to continue?")" 0 0
      [ $? -ne 0 ] && continue
      rm -f "${LOG_FILE}"
      while true; do
        wget http://bin.entware.net/x64-k3.2/installer/generic.sh -O "generic.sh" >"${LOG_FILE}"
        [ $? -ne 0 -o ! -f "generic.sh" ] && break
        chmod +x "generic.sh"
        ./generic.sh 2>"${LOG_FILE}"
        [ $? -ne 0 ] && break
        opkg update 2>"${LOG_FILE}"
        [ $? -ne 0 ] && break
        rm -f "generic.sh" "${LOG_FILE}"
        break
      done 2>&1 | DIALOG --title "$(TEXT "Advanced")" \
        --progressbox "$(TEXT "opkg installing ...")" 20 100
      if [ -f "${LOG_FILE}" ]; then
        MSG="$(TEXT "opkg install failed.")\n$(cat "${LOG_FILE}"))"
      else
        MSG="$(TEXT "opkg install complete.")"
      fi
      DIALOG --title "$(TEXT "Advanced")" \
        --msgbox "${MSG}" 0 0
      NEXT="e"
      ;;
    p)
      DIALOG --title "$(TEXT "Advanced")" \
        --yesno "$(TEXT "Warning:\nDo not terminate midway, otherwise it may cause damage to the QR. Do you want to continue?")" 0 0
      [ $? -ne 0 ] && continue
      DIALOG --title "$(TEXT "Advanced")" \
        --infobox "$(TEXT "Saving ...\n(It usually takes 5-10 minutes, please be patient and wait.)")" 0 0
      RDXZ_PATH="${TMP_PATH}/rdxz_tmp"
      rm -rf "${RDXZ_PATH}"
      mkdir -p "${RDXZ_PATH}"
      (
        cd "${RDXZ_PATH}"
        xz -dc <"${QR_RAMDISK_FILE}" | cpio -idm
      ) >/dev/null 2>&1 || true
      rm -rf "${RDXZ_PATH}/opt/qr"
      cp -Rf "$(dirname ${WORK_PATH})" "${RDXZ_PATH}/"
      (
        cd "${RDXZ_PATH}"
        RDSIZE=$(du -sb ${RDXZ_PATH} 2>/dev/null | awk '{print $1}')
        find . 2>/dev/null | cpio -o -H newc -R root:root | pv -n -s ${RDSIZE:-1} | xz -9 --check=crc32 >"${QR_RAMDISK_FILE}"
      ) 2>&1 | DIALOG --title "$(TEXT "Advanced")" \
        --gauge "$(TEXT "Saving ...\n(It usually takes 5-10 minutes, please be patient and wait.)")" 8 100
      rm -rf "${RDXZ_PATH}"
      DIALOG --title "$(TEXT "Advanced")" \
        --msgbox ""$(TEXT "Save is complete.")"" 0 0
      NEXT="e"
      ;;
    g)
      [ "${QNAPLOGO}" = "true" ] && QNAPLOGO='false' || QNAPLOGO='true'
      writeConfigKey "qnaplogo" "${QNAPLOGO}" "${USER_CONFIG_FILE}"
      NEXT="g"
      ;;
    1)
      setProxy "global_proxy"
      NEXT="e"
      ;;
    2)
      setProxy "github_proxy"
      NEXT="e"
      ;;
    !)
      MSG=""
      MSG+="菩提本无树, 明镜亦非台.\n"
      MSG+="本来无一物, 何处惹尘埃.\n"
      DIALOG --title "$(TEXT "Advanced")" \
        --msgbox "${MSG}" 0 0
      NEXT="e"
      ;;
    e) break ;;
    esac
  done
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
# Shows language to user choose one
function languageMenu() {
  rm -f "${TMP_PATH}/menu"
  while read L; do
    A="$(echo "$(strings "${WORK_PATH}/lang/${L}/LC_MESSAGES/qr.mo" 2>/dev/null | grep "Last-Translator" | sed "s/Last-Translator://")")"
    echo "${L} \"${A:-"anonymous"}\"" >>"${TMP_PATH}/menu"
  done <<<$(ls ${WORK_PATH}/lang/*/LC_MESSAGES/qr.mo 2>/dev/null | sort | sed -r 's/.*\/lang\/(.*)\/LC_MESSAGES\/qr\.mo$/\1/')

  DIALOG \
    --default-item "${LAYOUT}" --menu "$(TEXT "Choose a language")" 0 0 0 --file "${TMP_PATH}/menu" \
    2>${TMP_PATH}/resp
  [ $? -ne 0 ] && return
  resp=$(cat ${TMP_PATH}/resp 2>/dev/null)
  [ -z "${resp}" ] && return
  LANGUAGE=${resp}
  echo "${LANGUAGE}.UTF-8" >${PART1_PATH}/.locale
  export LC_ALL="${LANGUAGE}.UTF-8"
}

# Shows language to user choose one
function timezoneMenu() {
  OPTIONS="$(find /usr/share/zoneinfo/right -type f | cut -d '/' -f 6- | sort | uniq | xargs)"
  DIALOG \
    --default-item "${LAYOUT}" --no-items --menu "$(TEXT "Choose a timezone")" 0 0 0 ${OPTIONS} \
    2>${TMP_PATH}/resp
  [ $? -ne 0 ] && return
  resp=$(cat ${TMP_PATH}/resp 2>/dev/null)
  [ -z "${resp}" ] && return
  TIMEZONE=${resp}
  echo "${TIMEZONE}" >${PART1_PATH}/.timezone
  ln -sf "/usr/share/zoneinfo/right/${TIMEZONE}" /etc/localtime
}

###############################################################################
# Shows available keymaps to user choose one
function keymapMenu() {
  OPTIONS="$(ls /usr/share/keymaps/i386 2>/dev/null | grep -v include)"
  DIALOG \
    --default-item "${LAYOUT}" --no-items --menu "$(TEXT "Choose a layout")" 0 0 0 ${OPTIONS} \
    2>${TMP_PATH}/resp
  [ $? -ne 0 ] && return
  LAYOUT="$(cat ${TMP_PATH}/resp)"
  OPTIONS=""
  while read KM; do
    OPTIONS+="${KM::-7} "
  done <<<$(
    cd /usr/share/keymaps/i386/${LAYOUT}
    ls *.map.gz 2>/dev/null
  )
  DIALOG \
    --default-item "${KEYMAP}" --no-items --menu "$(TEXT "Choice a keymap")" 0 0 0 ${OPTIONS} \
    2>${TMP_PATH}/resp
  [ $? -ne 0 ] && return
  resp=$(cat ${TMP_PATH}/resp 2>/dev/null)
  [ -z "${resp}" ] && return
  KEYMAP=${resp}
  writeConfigKey "layout" "${LAYOUT}" "${USER_CONFIG_FILE}"
  writeConfigKey "keymap" "${KEYMAP}" "${USER_CONFIG_FILE}"
  loadkeys /usr/share/keymaps/i386/${LAYOUT}/${KEYMAP}.map.gz
}

# 1 - ext name
# 2 - current version
# 3 - repo url
# 4 - attachment name
# 5 - silent
function downloadExts() {
  PROXY="$(readConfigKey "github_proxy" "${USER_CONFIG_FILE}")"
  [ -n "${PROXY}" ] && [[ "${PROXY: -1}" != "/" ]] && PROXY="${PROXY}/"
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
    TAG="$(curl -skL --connect-timeout 10 "${PROXY}${3}/tags" | grep /refs/tags/.*\.zip | sed -r 's/.*\/refs\/tags\/(.*)\.zip.*$/\1/' | sort -rV | head -1)"
  else
    LATESTURL="$(curl -skL --connect-timeout 10 -w %{url_effective} -o /dev/null "${PROXY}${3}/releases/latest")"
    TAG="${LATESTURL##*/}"
  fi
  [ "${TAG:0:1}" = "v" ] && TAG="${TAG:1}"
  if [ -z "${TAG}" -o "${TAG}" = "latest" ]; then
    MSG="$(printf "$(TEXT "Error checking new version.\nError: TAG is %s")" "${TAG}")"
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
    MSG="$(TEXT "No new version.")\n"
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
    MSG+="Latest: ${TAG}\n\n"
    MSG+="$(curl -skL --connect-timeout 10 "${PROXY}${3}/releases/tag/${TAG}" | pup 'div[data-test-selector="body-content"]' | html2text --ignore-links --ignore-images)\n\n"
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
    if [ ${RET} -ne 0 -o ${STATUS:-0} -ne 200 ]; then
      rm -f "${TMP_PATH}/${4}-${TAG}.zip"
      MSG="$(printf "$(TEXT "Error downloading new version.\nError: %d:%d\n(Please via https://curl.se/libcurl/c/libcurl-errors.html check error description.)")" "${RET}" "${STATUS}")"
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
    MSG="$(TEXT "Error extracting update file.")\n$(cat "${LOG_FILE}")"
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
  while IFS=': ' read KEY VALUE; do
    if [ "${KEY: -1}" = "/" ]; then
      rm -Rf "${TMP_PATH}/update/${VALUE}"
      mkdir -p "${TMP_PATH}/update/${VALUE}"
      tar -zxf "${TMP_PATH}/update/$(basename "${KEY}").tgz" -C "${TMP_PATH}/update/${VALUE}" >"${LOG_FILE}" 2>&1
      if [ $? -ne 0 ]; then
        MSG="$(TEXT "Error extracting update file.")\n$(cat "${LOG_FILE}")"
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
    MSG="$(printf "$(TEXT "Failed to install due to insufficient remaning disk space on local hard drive, consider reallocate your disk %s with at least %sM.")" "${PART3_PATH}" "$((${SIZENEW:-0} - ${SIZEOLD:-0} - ${SIZESPL:-0}))")"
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
  while read F; do
    [ -f "${F}" ] && rm -f "${F}"
    [ -d "${F}" ] && rm -Rf "${F}"
  done <<<$(readConfigArray "remove" "${TMP_PATH}/update/update-list.yml")
  while IFS=': ' read KEY VALUE; do
    if [ "${KEY: -1}" = "/" ]; then
      rm -Rf "${VALUE}"/*
      mkdir -p "${VALUE}"
      cp -Rf "${TMP_PATH}/update/${VALUE}"/* "${VALUE}"
      if [ "$(realpath "${VALUE}")" = "$(realpath "${MODULES_PATH}")" ]; then
        if [ -n "${MODELID}" -a -n "${VERSION}" ]; then
          ARCH="$(_getKernelArch)"
          KVER="$(_getKernelVer)"
          if [ -n "${ARCH}" -a -n "${KVER}" ]; then
            writeConfigKey "modules" "{}" "${USER_CONFIG_FILE}"
            while read ID DESC; do
              writeConfigKey "modules.\"${ID}\"" "" "${USER_CONFIG_FILE}"
            done <<<$(getAllModules "${ARCH}" "${KVER}}")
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
  MSG="$(printf "$(TEXT "%s updated with success!")" "$(TEXT "QR")")\n$(TEXT "Reboot?")"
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
    MSG="$(TEXT "Error extracting update file.")\n$(cat "${LOG_FILE}")"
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
    MSG="$(printf "$(TEXT "Failed to install due to insufficient remaning disk space on local hard drive, consider reallocate your disk %s with at least %sM.")" "$(dirname "${ADDONS_PATH}")" "$((${SIZENEW:-0} - ${SIZEOLD:-0} - ${SIZESPL:-0}))")"
    if [ "${2}" = "-1" ]; then
      echo "${T} - ${MSG}"
    else
      DIALOG --title "${T}" \
        --msgbox "${MSG}" 0 0
    fi
    return 1
  fi

  rm -Rf "${ADDONS_PATH}/"*
  cp -Rf "${TMP_PATH}/update/"* "${ADDONS_PATH}/"
  rm -rf "${TMP_PATH}/update"
  touch ${PART1_PATH}/.build
  sync
  MSG="$(printf "$(TEXT "%s updated with success!")" "$(TEXT "Addons")")"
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
    MSG="$(TEXT "Error extracting update file.")\n$(cat "${LOG_FILE}")"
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
    MSG="$(printf "$(TEXT "Failed to install due to insufficient remaning disk space on local hard drive, consider reallocate your disk %s with at least %sM.")" "$(dirname "${MODULES_PATH}")" "$((${SIZENEW:-0} - ${SIZEOLD:-0} - ${SIZESPL:-0}))")"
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
  if [ -n "${MODELID}" -a -n "${VERSION}" ]; then
    ARCH="$(_getKernelArch)"
    KVER="$(_getKernelVer)"
    if [ -n "${ARCH}" -a -n "${KVER}" ]; then
      writeConfigKey "modules" "{}" "${USER_CONFIG_FILE}"
      while read ID DESC; do
        writeConfigKey "modules.\"${ID}\"" "" "${USER_CONFIG_FILE}"
      done <<<$(getAllModules "${ARCH}" "${KVER}}")
    fi
  fi
  rm -rf "${TMP_PATH}/update"
  touch ${PART1_PATH}/.build
  sync
  MSG="$(printf "$(TEXT "%s updated with success!")" "$(TEXT "Modules")")"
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
    echo "a \"$(TEXT "Update") $(TEXT "All")\"" >>"${TMP_PATH}/menu"
    echo "r \"$(TEXT "Update") $(TEXT "QR")(${CUR_QR_VER:-None})\"" >>"${TMP_PATH}/menu"
    echo "d \"$(TEXT "Update") $(TEXT "Addons")(${CUR_ADDONS_VER:-None})\"" >>"${TMP_PATH}/menu"
    echo "m \"$(TEXT "Update") $(TEXT "Modules")(${CUR_MODULES_VER:-None})\"" >>"${TMP_PATH}/menu"
    echo "u \"$(TEXT "Local upload")\"" >>"${TMP_PATH}/menu"
    echo "b \"$(TEXT "Pre Release:") \Z4${PRERELEASE}\Zn\"" >>"${TMP_PATH}/menu"
    echo "e \"$(TEXT "Exit")\"" >>"${TMP_PATH}/menu"
    if [ -z "${1}" ]; then
      SILENT="0"
      DIALOG --title "$(TEXT "Update")" \
        --menu "$(TEXT "Manually uploading update*.zip,addons*.zip,modules*.zip to /tmp/ will skip the download.")" 0 0 0 --file "${TMP_PATH}/menu" \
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
          [[ "${F}" = ${I} ]] && USER_FILE="${F}"
        done
        break
      done
      popd
      if [ -z "${USER_FILE}" ]; then
        DIALOG --title "$(TEXT "Update")" \
          --msgbox "$(TEXT "Not a valid file, please try again!")" 0 0
      else
        if [[ "${USER_FILE}" = update*.zip ]]; then
          rm -f ${TMP_PATH}/update*.zip
          updateQR "${TMP_UP_PATH}/${USER_FILE}" "${SILENT}"
        elif [[ "${USER_FILE}" = addons*.zip ]]; then
          rm -f ${TMP_PATH}/addons*.zip
          updateAddons "${TMP_UP_PATH}/${USER_FILE}" "${SILENT}"
        elif [[ "${USER_FILE}" = modules*.zip ]]; then
          rm -f ${TMP_PATH}/modules*.zip
          updateModules "${TMP_UP_PATH}/${USER_FILE}" "${SILENT}"
        else
          DIALOG --title "$(TEXT "Update")" \
            --msgbox "$(TEXT "Not a valid file, please try again!")" 0 0
        fi
        rm -f "${TMP_UP_PATH}/${USER_FILE}"
      fi
      ;;
    b)
      [ "${PRERELEASE}" = "false" ] && PRERELEASE='true' || PRERELEASE='false'
      writeConfigKey "prerelease" "${PRERELEASE}" "${USER_CONFIG_FILE}"
      NEXT="e"
      ;;
    e) return ;;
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
  DIALOG \
    --editbox "${USER_UP_PATH}/notepad" 0 0 2>"${TMP_PATH}/notepad"
  [ $? -ne 0 ] && return
  mv -f "${TMP_PATH}/notepad" "${USER_UP_PATH}/notepad"
  dos2unix "${USER_UP_PATH}/notepad"
}

###############################################################################
###############################################################################
if false && [ $(ps -ef | grep -v grep | grep -c "menu.sh") -gt 1 ]; then
  echo "$(TEXT "Another instance of the menu.sh is running.")"
  exit 1
fi
if [ $# -ge 1 ]; then
  $@
else
  # Main loop
  NEXT="m"
  [ -n "$(ls ${TMP_PATH}/pats/*.pat 2>/dev/null)" ] && NEXT="u"
  [ -f "${PART1_PATH}/.build" ] && NEXT="d"
  [ -n "${MODELID}" ] && NEXT="v"
  while true; do
    echo -n "" >"${TMP_PATH}/menu"
    echo "m \"$(TEXT "Choose a model")\"" >>"${TMP_PATH}/menu"
    if [ -n "${MODELID}" ]; then
      echo "n \"$(TEXT "Choose a version")\"" >>"${TMP_PATH}/menu"
      echo "u \"$(TEXT "Parse img")\"" >>"${TMP_PATH}/menu"
      if [ -n "${VERSION}" ]; then
        echo "a \"$(TEXT "Addons menu")\"" >>"${TMP_PATH}/menu"
        echo "o \"$(TEXT "Modules menu")\"" >>"${TMP_PATH}/menu"
        echo "x \"$(TEXT "Cmdline menu")\"" >>"${TMP_PATH}/menu"
      fi
    fi
    echo "v \"$(TEXT "Advanced menu")\"" >>"${TMP_PATH}/menu"
    if [ -n "${MODELID}" ]; then
      if [ -n "${VERSION}" ]; then
        echo "d \"$(TEXT "Build the loader")\"" >>"${TMP_PATH}/menu"
      fi
    fi
    if loaderIsConfigured; then
      echo "h \"$(TEXT "Edit model.conf")\"" >>"${TMP_PATH}/menu"
      echo "q \"$(TEXT "Direct boot:") \Z4${DIRECTBOOT}\Zn\"" >>"${TMP_PATH}/menu"
      echo "b \"$(TEXT "Boot the loader")\"" >>"${TMP_PATH}/menu"
    fi
    echo "l \"$(TEXT "Choose a language")\"" >>"${TMP_PATH}/menu"
    echo "z \"$(TEXT "Choose a timezone")\"" >>"${TMP_PATH}/menu"
    echo "k \"$(TEXT "Choose a keymap")\"" >>"${TMP_PATH}/menu"
    if [ 0$(du -m ${PART8_PATH}/dl 2>/dev/null | awk '{printf $1}') -gt 1 ]; then
      echo "c \"$(TEXT "Clean disk cache")\"" >>"${TMP_PATH}/menu"
    fi
    echo "p \"$(TEXT "Update menu")\"" >>"${TMP_PATH}/menu"
    echo "t \"$(TEXT "Notepad")\"" >>"${TMP_PATH}/menu"
    echo "e \"$(TEXT "Exit")\"" >>"${TMP_PATH}/menu"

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
    h)
      editModelConf
      NEXT="b"
      ;;
    q)
      [ "${DIRECTBOOT}" = "false" ] && DIRECTBOOT='true' || DIRECTBOOT='false'
      writeConfigKey "directboot" "${DIRECTBOOT}" "${USER_CONFIG_FILE}"
      NEXT="q"
      ;;
    b)
      boot && exit 0 || sleep 5
      ;;
    l)
      languageMenu
      NEXT="m"
      ;;
    z)
      timezoneMenu
      NEXT="m"
      ;;
    k)
      keymapMenu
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
        echo -n "" >"${TMP_PATH}/menu"
        echo "p \"$(TEXT "Power off")\"" >>"${TMP_PATH}/menu"
        echo "r \"$(TEXT "Reboot")\"" >>"${TMP_PATH}/menu"
        echo "x \"$(TEXT "Reboot to QR")\"" >>"${TMP_PATH}/menu"
        echo "y \"$(TEXT "Reboot to Recovery")\"" >>"${TMP_PATH}/menu"
        #if efibootmgr | grep -q "^Boot0000"; then
        echo "b \"$(TEXT "Reboot to BIOS")\"" >>"${TMP_PATH}/menu"
        #fi
        echo "s \"$(TEXT "Back to shell")\"" >>"${TMP_PATH}/menu"
        echo "e \"$(TEXT "Exit")\"" >>"${TMP_PATH}/menu"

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
