#!/usr/bin/env bash

[ -z "${WORK_PATH}" -o ! -d "${WORK_PATH}/include" ] && WORK_PATH="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"

. ${WORK_PATH}/include/functions.sh
. ${WORK_PATH}/include/addons.sh
. ${WORK_PATH}/include/modules.sh

[ -z "${LOADER_DISK}" ] && die "$(TEXT "Loader is not init!")"

alias DIALOG='dialog --backtitle "$(backtitle)" --colors --aspect 50'

# Check partition 3 space, if < 2GiB is necessary clean cache folder
CLEARCACHE=0
if [ $(cat "/sys/block/${LOADER_DISK/\/dev\//}/${LOADER_DISK_PART3/\/dev\//}/size") -lt 4194304 ]; then
  CLEARCACHE=1
fi

# Get actual IP
IP="$(getIP)"

# Debug flag
# DEBUG=0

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
  BACKTITLE="${QR_TITLE}"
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
  local DATA=$(curl -skL "https://www.qnap.com.cn/api/v1/download/models?locale_set=en-us")
  if [ -z "${DATA}" ]; then
    echo "error"
  fi
  if [ -z "${1}" ]; then
    DIALOG --title "$(TEXT "Model")" \
      --infobox "$(TEXT "Getting models")" 0 0
    while true; do
      echo "" >"${TMP_PATH}/menu"
      while IFS=':' read MODELID NAME TYPE; do
        BAY="$(echo $DATA | jq -r --arg type "$TYPE" '.bayTypeList[] | select(.bayType == $type) | .bayName')"
        echo "${MODELID} \"\Z1${NAME}\Zn \Z2${BAY}\Zn\"" >>"${TMP_PATH}/menu"
      done < <(echo $DATA | jq -r '.modelList[] | select(.product_line_id == 1 and (.category_id == "1" or .category_id == "2")) | .modelID + ":" + .name + ":" + .type')
      DIALOG \
        --menu "$(TEXT "Choose the model")" 0 0 0 --file "${TMP_PATH}/menu" \
        2>${TMP_PATH}/resp
      [ $? -ne 0 ] && return
      resp=$(<${TMP_PATH}/resp)
      [ -z "${resp}" ] && return
      break
    done
  else
    resp="${1}"
  fi
  # If user change model, clean build* and pat* and SN
  if [ "${MODELID}" != "${resp}" ]; then
    MODELID="${resp}"
    MODELNAME="$(echo $DATA | jq -r --arg modelID "$MODELID" '.modelList[] | select(.modelID == $modelID) | .name')"
    BAYTYPE="$(echo $DATA | jq -r --arg modelID "$MODELID" '.modelList[] | select(.modelID == $modelID) | .type')"
    MODELBAY="$(echo $DATA | jq -r --arg bayType "$BAYTYPE" '.bayTypeList[] | select(.bayType == $bayType) | .hdd_count')"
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
# Shows available buildnumbers from a model to user choose one
function versionMenu() {
  local DATA=$(curl -skL "https://www.qnap.com.cn/api/v1/download/files?locale_set=en-us&model_id=${MODELID}")
  if [ -z "${DATA}" ]; then
    echo "error"
  fi
  if [ -z "${1}" ]; then
    DIALOG --title "$(TEXT "Model")" \
      --infobox "$(TEXT "Getting versions")" 0 0
    echo $DATA | jq '.downloads.firmware[] | select(.category == "QTS" and (.name == "QTS" or .name == "QuTS hero")) | .version' >"${TMP_PATH}/menu"
    DIALOG \
      --no-items --menu "$(TEXT "Choose a version")" 0 0 0 --file "${TMP_PATH}/menu" \
      2>${TMP_PATH}/resp
    [ $? -ne 0 ] && return
    resp=$(<${TMP_PATH}/resp)
    [ -z "${resp}" ] && return
  else
    if ! arrayExistItem "${1}" ${ITEMS}; then return; fi
    resp="${1}"
  fi
  if [ "${PRODUCTVER}" = "${resp}" ]; then
    DIALOG --title "$(TEXT "Product Version")" \
      --yesno "$(printf "$(TEXT "The current version has been set to %s. Do you want to reset the version?")" "${PRODUCTVER}")" 0 0
    [ $? -ne 0 ] && return
  fi

  VERSION="${resp}"
  IMGURL="https:$(echo $DATA | jq -r --arg version "$VERSION" '.downloads.firmware[] | select(.version == $version) | .links.global')"
  IMGSUM="$(echo $DATA | jq -r --arg version "$VERSION" '.downloads.firmware[] | select(.version == $version) | .md5')"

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
# Manage addons
function addonMenu() {
  ARCH="x86_64"
  VER=$(echo "${VERSION}" | sed 's/^h//')
  if [ "${VER:0:3}" = "5.1" ]; then
    KVER="5.10.60"
  elif [ "${VER:0:3}" = "5.0" ]; then
    KVER="5.10.60"
  elif [ "${VER:0:3}" = "4.5" ]; then
    KVER="4.14.24"
  else
    KVER=""
  fi
  NEXT="a"
  # Loop menu
  while true; do
    # Read addons from user config
    unset ADDONS
    declare -A ADDONS
    while IFS=': ' read KEY VALUE; do
      [ -n "${KEY}" ] && ADDONS["${KEY}"]="${VALUE}"
    done < <(readConfigMap "addons" "${USER_CONFIG_FILE}")

    DIALOG --title "$(TEXT "Addons")" \
      --default-item ${NEXT} --menu "$(TEXT "Choose a option")" 0 0 0 \
      a "$(TEXT "Add an addon")" \
      d "$(TEXT "Delete addons")" \
      s "$(TEXT "Show all addons")" \
      u "$(TEXT "Upload a external addon")" \
      e "$(TEXT "Exit")" \
      2>${TMP_PATH}/resp
    [ $? -ne 0 ] && return
    case "$(<${TMP_PATH}/resp)" in
    a)
      rm -f "${TMP_PATH}/menu"
      while read ADDON DESC; do
        arrayExistItem "${ADDON}" "${!ADDONS[@]}" && continue # Check if addon has already been added
        echo "${ADDON} \"${DESC}\"" >>"${TMP_PATH}/menu"
      done < <(availableAddons "${ARCH}" "${KVER}")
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
      ADDON="$(<"${TMP_PATH}/resp")"
      [ -z "${ADDON}" ] && continue
      DIALOG --title "$(TEXT "Addons")" \
        --inputbox "$(TEXT "Type a optional params to addon")" 0 70 \
        2>${TMP_PATH}/resp
      [ $? -ne 0 ] && continue
      VALUE="$(<"${TMP_PATH}/resp")"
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
      ADDON="$(<"${TMP_PATH}/resp")"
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
      done < <(availableAddons "${ARCH}" "${KVER}")
      DIALOG --title "$(TEXT "Addons")" \
        --msgbox "${MSG}" 0 0
      ;;
    u)
      if ! tty | grep -q "/dev/pts"; then #if ! tty | grep -q "/dev/pts" || [ -z "${SSH_TTY}" ]; then
        MSG=""
        MSG+="$(TEXT "This feature is only available when accessed via ssh (Requires a terminal that supports ZModem protocol).\n")"
        DIALOG --title "$(TEXT "Addons")" \
          --msgbox "${MSG}" 0 0
        return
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
          [ ${RET} -eq 0 ] && return
        fi
        ADDON="$(untarAddon "${TMP_UP_PATH}/${USER_FILE}")"
        if [ -n "${ADDON}" ]; then
          [ -f "${PART3_PATH}/addons/VERSION" ] && rm -f "${PART3_PATH}/addons/VERSION"
          DIALOG --title "$(TEXT "Addons")" \
            --msgbox "$(printf "$(TEXT "Addon '%s' added to loader, Please enable it in 'Add an addon' menu.")" "${ADDON}")" 0 0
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
  ARCH="x86_64"
  VER=$(echo "${VERSION}" | sed 's/^h//')
  if [ "${VER:0:3}" = "5.1" ]; then
    KVER="5.10.60"
  elif [ "${VER:0:3}" = "5.0" ]; then
    KVER="5.10.60"
  elif [ "${VER:0:3}" = "4.5" ]; then
    KVER="4.14.24"
  else
    KVER=""
  fi
  NEXT="c"
  # loop menu
  while true; do
    DIALOG --title "$(TEXT "Modules")" \
      --default-item ${NEXT} --menu "$(TEXT "Choose a option")" 0 0 0 \
      s "$(TEXT "Show/Select modules")" \
      l "$(TEXT "Select loaded modules")" \
      u "$(TEXT "Upload a external module")" \
      p "$(TEXT "Priority use of official drivers:") \Z4${ODP}\Zn" \
      f "$(TEXT "Edit modules that need to be copied to DSM")" \
      e "$(TEXT "Exit")" \
      2>${TMP_PATH}/resp
    [ $? -ne 0 ] && break
    case "$(<${TMP_PATH}/resp)" in
    s)
      while true; do
        DIALOG --title "$(TEXT "Modules")" \
          --infobox "$(TEXT "Reading modules ...")" 0 0
        ALLMODULES=$(getAllModules "${ARCH}" "${KVER}")
        unset USERMODULES
        declare -A USERMODULES
        while IFS=': ' read KEY VALUE; do
          [ -n "${KEY}" ] && USERMODULES["${KEY}"]="${VALUE}"
        done < <(readConfigMap "modules" "${USER_CONFIG_FILE}")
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
          resp=$(<${TMP_PATH}/resp)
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
      for I in $(lsmod | awk -F' ' '{print $1}' | grep -v 'Module'); do
        KOLIST+="$(getdepends "${PLATFORM}" "$([ -n "${KPRE}" ] && echo "${KPRE}-")${KVER}" "${I}") ${I} "
      done
      KOLIST=($(echo ${KOLIST} | tr ' ' '\n' | sort -u))
      writeConfigKey "modules" "{}" "${USER_CONFIG_FILE}"
      for ID in ${KOLIST[@]}; do
        writeConfigKey "modules.\"${ID}\"" "" "${USER_CONFIG_FILE}"
      done
      touch ${PART1_PATH}/.build
      ;;
    u)
      if ! tty | grep -q "/dev/pts"; then #if ! tty | grep -q "/dev/pts" || [ -z "${SSH_TTY}" ]; then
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
      [ $? -ne 0 ] && return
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
        addToModules ${PLATFORM} "$([ -n "${KPRE}" ] && echo "${KPRE}-")${KVER}" "${TMP_UP_PATH}/${USER_FILE}"
        [ -f "${PART3_PATH}/modules/VERSION" ] && rm -f "${PART3_PATH}/modules/VERSION"
        DIALOG --title "$(TEXT "Modules")" \
          --msgbox "$(printf "$(TEXT "Module '%s' added to %s-%s")" "${USER_FILE}" "${PLATFORM}" "$([ -n "${KPRE}" ] && echo "${KPRE}-")${KVER}")" 0 0
        rm -f "${TMP_UP_PATH}/${USER_FILE}"
      else
        DIALOG --title "$(TEXT "Modules")" \
          --msgbox "$(TEXT "Not a valid file, please try again!")" 0 0
      fi
      ;;
    p)
      [ "${ODP}" = "false" ] && ODP='true' || ODP='false'
      writeConfigKey "odp" "${ODP}" "${USER_CONFIG_FILE}"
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
        [ $? -ne 0 ] && return
        [ ! -d "${USER_UP_PATH}" ] && mkdir -p "${USER_UP_PATH}"
        mv -f "${TMP_PATH}/modulelist.user" "${USER_UP_PATH}/modulelist"
        dos2unix "${USER_UP_PATH}/modulelist"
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
    case "$(<${TMP_PATH}/resp)" in
    a)
      MSG=""
      MSG+="$(TEXT "Commonly used cmdlines:\n")"
      MSG+="$(TEXT " * \Z4init_debug=yes\Zn\n    enter init debug mode.\n")"
      usb_recovery=yes
      MSG+="$(TEXT " * \Z4disable_mtrr_trim=\Zn\n    disables kernel trim any uncacheable memory out.\n")"
      MSG+="$(TEXT " * \Z4intel_idle.max_cstate=1\Zn\n    Set the maximum C-state depth allowed by the intel_idle driver.\n")"
      MSG+="$(TEXT " * \Z4pcie_port_pm=off\Zn\n    Turn off the power management of the PCIe port.\n")"
      MSG+="$(TEXT " * \Z4libata.force=noncq\Zn\n    Disable NCQ for all SATA ports.\n")"
      MSG+="$(TEXT " * \Z4i915.enable_guc=2\Zn\n    Enable the GuC firmware on Intel graphics hardware.(value: 1,2 or 3)\n")"
      MSG+="$(TEXT " * \Z4i915.max_vfs=7\Zn\n     Set the maximum number of virtual functions (VFs) that can be created for Intel graphics hardware.\n")"
      MSG+="$(TEXT "\nEnter the parameter name and value you need to add.\n")"
      LINENUM=$(($(echo -e "${MSG}" | wc -l) + 10))
      while true; do
        DIALOG --title "$(TEXT "Cmdline")" \
          --form "${MSG}" ${LINENUM:-16} 70 2 "Name:" 1 1 "" 1 10 55 0 "Value:" 2 1 "" 2 10 55 0 \
          2>"${TMP_PATH}/resp"
        RET=$?
        case ${RET} in
        0) # ok-button
          NAME="$(cat "${TMP_PATH}/resp" | sed -n '1p')"
          VALUE="$(cat "${TMP_PATH}/resp" | sed -n '2p')"
          if [ -z "${NAME//\"/}" ]; then
            DIALOG --title "$(TEXT "Cmdline")" \
              --yesno "$(TEXT "Invalid parameter name, retry?")" 0 0
            [ $? -eq 0 ] && break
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
      done < <(readConfigMap "cmdline" "${USER_CONFIG_FILE}")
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
      RESP=$(<"${TMP_PATH}/resp")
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
          sn="$(cat "${TMP_PATH}/resp" | sed -n '1p')"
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
  MKERR_FILE="${1:-"${TMP_PATH}/makeerror.log"}"
  IMGURL="$(readConfigKey "imgurl" "${USER_CONFIG_FILE}")"
  IMGSUM="$(readConfigKey "imgsum" "${USER_CONFIG_FILE}")"

  # Check disk space left
  SPACELEFT=$(df --block-size=1 | grep ${LOADER_DISK_PART8} | awk '{print $4}')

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
    # Discover remote file size
    FILESIZE=$(curl -k -sLI "${IMGURL}" | grep -i Content-Length | awk '{print$2}')
    if [ 0${FILESIZE} -ge 0${SPACELEFT} ]; then
      # No disk space to download, change it to RAMDISK
      ZIPPATH="${TMP_PATH}/${ZIPFILE}"
    fi
    STATUS=$(curl -k -w "%{http_code}" -L "${IMGURL}" -o "${ZIPPATH}")
    RET=$?
    if [ ${RET} -ne 0 -o ${STATUS} -ne 200 ]; then
      rm -f "${ZIPPATH}"
      MSG="$(printf "$(TEXT "Check internet or cache disk space.\nError: %d:%d")" "${RET}" "${STATUS}")"
      echo -e "${MSG}" >"${MKERR_FILE}"
      return 1
    fi
  fi

  echo -n "$(printf "$(TEXT "Checking hash of %s: ")" "${ZIPFILE}")"
  if [ "$(md5sum ${ZIPPATH} | awk '{print $1}')" != "${IMGSUM}" ]; then
    rm -f ${ZIPPATH}
    echo -e "$(TEXT "md5 hash of zip not match, Please reget zip data from the version menu and try again!")" >"${MKERR_FILE}"
    return 1
  fi
  echo "$(TEXT "OK")"

  SPACELEFT=$(df --block-size=1 | awk '/'${LOADER_DEVICE_NAME}'8/{print$4}') # Check disk space left

  echo "$(TEXT "Extracting zip ...")"
  rm -f "${TMP_PATH}/${IMGNAME}.img"
  unzip "${ZIPPATH}" -d "${TMP_PATH}" >"${LOG_FILE}" 2>&1
  if [ $? -ne 0 -o ! -f "${TMP_PATH}/${IMGNAME}.img" ]; then
    cat "${LOG_FILE}" >"${MKERR_FILE}"
    return 1
  fi
  echo "$(TEXT "OK")"
  echo -n "$(TEXT "Encrypting img ...")"
  rm -rf "${TMP_PATH}/${IMGNAME}.tar.gz"
  ${WORK_PATH}/qnaptool/PC1 d QNAPNASVERSION4 "${TMP_PATH}/${IMGNAME}.img" "${TMP_PATH}/${IMGNAME}.tar.gz" >"${LOG_FILE}" 2>&1
  if [ $? -ne 0 -o ! -f "${TMP_PATH}/${IMGNAME}.tar.gz" ]; then
    cat "${LOG_FILE}" >"${MKERR_FILE}"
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
    cat "${LOG_FILE}" >"${MKERR_FILE}"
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
  cp -rf "${UNTAR_IMG_PATH}" "${PART2_PATH}"
  cp -rf "${UNTAR_IMG_PATH}" "${PART3_PATH}"
  # clear
  rm -rf "${TMP_PATH}/${IMGNAME}"/*
  rm -rf "${UNTAR_IMG_PATH}"
  echo "$(TEXT "OK")"
}

###############################################################################
# Where the magic happens!
function make() {
  ARCH="x86_64"
  VER=$(echo "${VERSION}" | sed 's/^h//')
  if [ "${VER:0:3}" = "5.1" ]; then
    KVER="5.10.60"
  elif [ "${VER:0:3}" = "5.0" ]; then
    KVER="5.10.60"
  elif [ "${VER:0:3}" = "4.5" ]; then
    KVER="4.14.24"
  else
    KVER=""
  fi
  MKERR_FILE="${TMP_PATH}/makeerror.log"
  rm -f "${MKERR_FILE}"
  while true; do
    # Check if all addon exists
    while IFS=': ' read ADDON PARAM; do
      [ -z "${ADDON}" ] && continue
      if ! checkAddonExist "${ADDON}" "${ARCH}" "${KVER}"; then
        echo -e "$(printf "$(TEXT "Addon %s not found!")" "${ADDON}")" >"${MKERR_FILE}"
        break 2
      fi
    done < <(readConfigMap "addons" "${USER_CONFIG_FILE}")

    if [ ! -f "${ORI_ZIMAGE_FILE}" -o ! -f "${ORI_INITRD_FILE}" ]; then
      extractQnapFiles
      [ $? -ne 0 ] && break
    fi

    # Check disk space left
    SPACELEFT=$(df --block-size=1 | grep ${LOADER_DISK_PART8} | awk '{print $4}')
    [ ${SPACELEFT} -le 268435456 ] && rm -rf "${PART8_PATH}/dl"

    ${WORK_PATH}/patch.sh
    if [ $? -ne 0 ]; then
      echo -e "$(TEXT "Do not patched,\nPlease upgrade the bootloader version and try again.\nPatch error:\n")$(<"${LOG_FILE}")" >"${MKERR_FILE}"
      break
    fi

    rm -f ${PART1_PATH}/.build
    echo "$(TEXT "Ready!")"
    sleep 3
    break
  done 2>&1 | DIALOG --title "$(TEXT "Main menu")" --cr-wrap --no-collapse \
    --progressbox "$(TEXT "Making ...")" 20 100
  if [ -f "${MKERR_FILE}" ]; then
    DIALOG --title "$(TEXT "Error")" \
      --msgbox "$(cat ${MKERR_FILE})" 0 0
    return 1
  else
    return 0
  fi
}

###############################################################################
# Permits user edit the grub.cfg
function editModelConf() {
  mkdir -p "${UNTAR_INITRD_PATH}"
  (
    cd "${UNTAR_INITRD_PATH}"
    cat "${MOD_INITRD_FILE}" | cpio -idm >/dev/null
  )
  MODEL_CONF="${UNTAR_INITRD_PATH}/etc/model.conf"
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
      cd "${UNTAR_INITRD_PATH}"
      find . | cpio -o -H newc >"${MOD_INITRD_FILE}"
    ) >"${LOG_FILE}" 2>&1 || dieLog
    break
  done
  rm -rf "${UNTAR_INITRD_PATH}"
}

###############################################################################
# Advanced menu
function advancedMenu() {
  NEXT="l"
  while true; do
    rm -f "${TMP_PATH}/menu"
    if loaderIsConfigured; then
      echo "q \"$(TEXT "Switch direct boot:") \Z4${DIRECTBOOT}\Zn\"" >>"${TMP_PATH}/menu"
      if [ "${DIRECTBOOT}" = "false" ]; then
        echo "i \"$(TEXT "Timeout of get ip in boot:") \Z4${BOOTIPWAIT}\Zn\"" >>"${TMP_PATH}/menu"
        echo "w \"$(TEXT "Timeout of boot wait:") \Z4${BOOTWAIT}\Zn\"" >>"${TMP_PATH}/menu"
        echo "k \"$(TEXT "kernel switching method:") \Z4${KERNELWAY}\Zn\"" >>"${TMP_PATH}/menu"
      fi
      echo "n \"$(TEXT "Reboot on kernel panic:") \Z4${KERNELPANIC}\Zn\"" >>"${TMP_PATH}/menu"
    fi
    echo "m \"$(TEXT "Set static IP")\"" >>"${TMP_PATH}/menu"
    echo "y \"$(TEXT "Set wireless account")\"" >>"${TMP_PATH}/menu"
    echo "u \"$(TEXT "Edit user config file manually")\"" >>"${TMP_PATH}/menu"
    echo "h \"$(TEXT "Edit grub.cfg file manually")\"" >>"${TMP_PATH}/menu"
    echo "t \"$(TEXT "Try to recovery a QNAP installed system")\"" >>"${TMP_PATH}/menu"
    echo "s \"$(TEXT "Show disks information")\"" >>"${TMP_PATH}/menu"
    echo "f \"$(TEXT "Format disk(s) # Without loader disk")\"" >>"${TMP_PATH}/menu"
    echo "p \"$(TEXT "Save modifications of '/opt/qr'")\"" >>"${TMP_PATH}/menu"
    # echo "b \"$(TEXT "Backup bootloader disk # test")\"" >>"${TMP_PATH}/menu"
    echo "r \"$(TEXT "Clone bootloader disk to another disk")\"" >>"${TMP_PATH}/menu"
    echo "v \"$(TEXT "Report bugs to the author")\"" >>"${TMP_PATH}/menu"
    echo "o \"$(TEXT "Install development tools")\"" >>"${TMP_PATH}/menu"
    echo "g \"$(TEXT "Show QR logo:") \Z4${QNAPLOGO}\Zn\"" >>"${TMP_PATH}/menu"
    echo "1 \"$(TEXT "Set global proxy")\"" >>"${TMP_PATH}/menu"
    echo "2 \"$(TEXT "Set github proxy")\"" >>"${TMP_PATH}/menu"
    echo "! \"$(TEXT "Vigorously miracle")\"" >>"${TMP_PATH}/menu"
    echo "e \"$(TEXT "Exit")\"" >>"${TMP_PATH}/menu"

    DIALOG --title "$(TEXT "Advanced")" \
      --default-item "${NEXT}" --menu "$(TEXT "Advanced option")" 0 0 0 --file "${TMP_PATH}/menu" \
      2>${TMP_PATH}/resp
    [ $? -ne 0 ] && break
    case $(<"${TMP_PATH}/resp") in
    q)
      [ "${DIRECTBOOT}" = "false" ] && DIRECTBOOT='true' || DIRECTBOOT='false'
      writeConfigKey "directboot" "${DIRECTBOOT}" "${USER_CONFIG_FILE}"
      NEXT="q"
      ;;
    i)
      ITEMS="$(echo -e "1 \n5 \n10 \n30 \n60 \n")"
      DIALOG --title "$(TEXT "Advanced")" \
        --default-item "${BOOTIPWAIT}" --no-items --menu "$(TEXT "Choose a time(seconds)")" 0 0 0 ${ITEMS} \
        2>${TMP_PATH}/resp
      [ $? -ne 0 ] && return
      resp=$(cat ${TMP_PATH}/resp 2>/dev/null)
      [ -z "${resp}" ] && return
      BOOTIPWAIT=${resp}
      writeConfigKey "bootipwait" "${BOOTIPWAIT}" "${USER_CONFIG_FILE}"
      NEXT="i"
      ;;
    w)
      ITEMS="$(echo -e "1 \n5 \n10 \n30 \n60 \n")"
      DIALOG --title "$(TEXT "Advanced")" \
        --default-item "${BOOTWAIT}" --no-items --menu "$(TEXT "Choose a time(seconds)")" 0 0 0 ${ITEMS} \
        2>${TMP_PATH}/resp
      [ $? -ne 0 ] && return
      resp=$(cat ${TMP_PATH}/resp 2>/dev/null)
      [ -z "${resp}" ] && return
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
      [ $? -ne 0 ] && return
      resp=$(cat ${TMP_PATH}/resp 2>/dev/null)
      [ -z "${resp}" ] && return
      KERNELPANIC=${resp}
      writeConfigKey "kernelpanic" "${KERNELPANIC}" "${USER_CONFIG_FILE}"
      NEXT="n"
      ;;
    m)
      MSG="$(TEXT "Temporary IP: (UI will not refresh)")"
      ITEMS=""
      IDX=0
      ETHX=$(ls /sys/class/net/ 2>/dev/null | grep -v lo)
      for ETH in ${ETHX}; do
        [ ${IDX} -gt 7 ] && break # Currently, only up to 8 are supported.  (<==> boot.sh L96, <==> lkm: MAX_NET_IFACES)
        IDX=$((${IDX} + 1))
        MACR="$(cat /sys/class/net/${ETH}/address | sed 's/://g')"
        IPR="$(readConfigKey "network.${MACR}" "${USER_CONFIG_FILE}")"
        ITEMS+="${ETH}(${MACR}) ${IDX} 1 ${IPR:-\"\"} ${IDX} 22 20 16 "
      done
      echo ${ITEMS} >"${TMP_PATH}/opts"
      DIALOG --title "$(TEXT "Advanced")" \
        --form "${MSG}" 10 44 ${IDX} --file "${TMP_PATH}/opts" \
        2>"${TMP_PATH}/resp"
      [ $? -ne 0 ] && continue
      (
        IDX=1
        for ETH in ${ETHX}; do
          MACR="$(cat /sys/class/net/${ETH}/address | sed 's/://g')"
          IPR="$(readConfigKey "network.${MACR}" "${USER_CONFIG_FILE}")"
          IPC="$(cat "${TMP_PATH}/resp" | sed -n "${IDX}p")"
          if [ -n "${IPC}" -a "${IPR}" != "${IPC}" ]; then
            if ! echo "${IPC}" | grep -q "/"; then
              IPC="${IPC}/24"
            fi
            ip addr add ${IPC} dev ${ETH}
            writeConfigKey "network.${MACR}" "${IPC}" "${USER_CONFIG_FILE}"
            sleep 1
          elif [ -z "${IPC}" ]; then
            deleteConfigKey "network.${MACR}" "${USER_CONFIG_FILE}"
          fi
          IDX=$((${IDX} + 1))
        done
        sleep 1
        IP="$(getIP)"
      ) 2>&1 | DIALOG --title "$(TEXT "Advanced")" \
        --progressbox "$(TEXT "Setting IP ...")" 20 100
      NEXT="e"
      ;;
    y)
      DIALOG --title "$(TEXT "Advanced")" \
        --infobox "$(TEXT "Scanning ...")" 0 0
      ITEM=$(iw wlan0 scan | grep SSID: | awk '{print $2}')
      MSG=""
      MSG+="$(TEXT "Scanned SSIDs:\n")"
      for I in $(iw wlan0 scan | grep SSID: | awk '{print $2}'); do MSG+="${I}\n"; done
      LINENUM=$(($(echo -e "${MSG}" | wc -l) + 8))
      while true; do
        SSID=$(cat ${PART1_PATH}/wpa_supplicant.conf 2>/dev/null | grep -i SSID | cut -d'=' -f2)
        PSK=$(cat ${PART1_PATH}/wpa_supplicant.conf 2>/dev/null | grep -i PSK | cut -d'=' -f2)
        SSID="${SSID//\"/}"
        PSK="${PSK//\"/}"
        DIALOG --title "$(TEXT "Advanced")" \
          --form "${MSG}" ${LINENUM:-16} 62 2 "SSID" 1 1 "${SSID}" 1 7 50 0 " PSK" 2 1 "${PSK}" 2 7 50 0 \
          2>"${TMP_PATH}/resp"
        RET=$?
        case ${RET} in
        0) # ok-button
          SSID="$(cat "${TMP_PATH}/resp" | sed -n '1p')"
          PSK="$(cat "${TMP_PATH}/resp" | sed -n '2p')"
          if [ -z "${SSID}" -o -z "${PSK}" ]; then
            DIALOG --title "$(TEXT "Advanced")" \
              --yesno "$(TEXT "Invalid SSID/PSK, retry?")" 0 0
            [ $? -eq 0 ] && break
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
              MACR="$(cat /sys/class/net/${ETH}/address | sed 's/://g')"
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
    t)
      tryRecoveryQNAP
      NEXT="e"
      ;;
    s)
      MSG=""
      NUMPORTS=0
      [ $(lspci -d ::106 | wc -l) -gt 0 ] && MSG+="\nATA:\n"
      for PCI in $(lspci -d ::106 | awk '{print $1}'); do
        NAME=$(lspci -s "${PCI}" | sed "s/\ .*://")
        MSG+="\Zb${NAME}\Zn\nPorts: "
        PORTS=$(ls -l /sys/class/scsi_host 2>/dev/null | grep "${PCI}" | awk -F'/' '{print $NF}' | sed 's/host//' | sort -n)
        for P in ${PORTS}; do
          if lsscsi -b | grep -v - | grep -q "\[${P}:"; then
            DUMMY="$([ "$(cat /sys/class/scsi_host/host${P}/ahci_port_cmd)" = "0" ] && echo 1 || echo 2)"
            if [ "$(cat /sys/class/scsi_host/host${P}/ahci_port_cmd)" = "0" ]; then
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
      [ $(lspci -d ::104 | wc -l) -gt 0 ] && MSG+="\nRAID:\n"
      for PCI in $(lspci -d ::104 | awk '{print $1}'); do
        NAME=$(lspci -s "${PCI}" | sed "s/\ .*://")
        PORT=$(ls -l /sys/class/scsi_host 2>/dev/null | grep "${PCI}" | awk -F'/' '{print $NF}' | sed 's/host//' | sort -n)
        PORTNUM=$(lsscsi -b | grep -v - | grep "\[${PORT}:" | wc -l)
        MSG+="\Zb${NAME}\Zn\nNumber: ${PORTNUM}\n"
        NUMPORTS=$((${NUMPORTS} + ${PORTNUM}))
      done
      [ $(lspci -d ::107 | wc -l) -gt 0 ] && MSG+="\nSerial Attached SCSI:\n"
      for PCI in $(lspci -d ::107 | awk '{print $1}'); do
        NAME=$(lspci -s "${PCI}" | sed "s/\ .*://")
        PORT=$(ls -l /sys/class/scsi_host 2>/dev/null | grep "${PCI}" | awk -F'/' '{print $NF}' | sed 's/host//' | sort -n)
        PORTNUM=$(lsscsi -b | grep -v - | grep "\[${PORT}:" | wc -l)
        MSG+="\Zb${NAME}\Zn\nNumber: ${PORTNUM}\n"
        NUMPORTS=$((${NUMPORTS} + ${PORTNUM}))
      done
      [ $(lspci -d ::100 | wc -l) -gt 0 ] && MSG+="\nSCSI:\n"
      for PCI in $(lspci -d ::100 | awk '{print $1}'); do
        NAME=$(lspci -s "${PCI}" | sed "s/\ .*://")
        PORTNUM=$(ls -l /sys/block/* 2>/dev/null | grep "${PCI}" | wc -l)
        [ ${PORTNUM} -eq 0 ] && continue
        MSG+="\Zb${NAME}\Zn\nNumber: ${PORTNUM}\n"
        NUMPORTS=$((${NUMPORTS} + ${PORTNUM}))
      done
      [ $(ls -l /sys/class/scsi_host 2>/dev/null | grep usb | wc -l) -gt 0 ] && MSG+="\nUSB:\n"
      for PCI in $(lspci -d ::c03 | awk '{print $1}'); do
        NAME=$(lspci -s "${PCI}" | sed "s/\ .*://")
        PORT=$(ls -l /sys/class/scsi_host 2>/dev/null | grep "${PCI}" | awk -F'/' '{print $NF}' | sed 's/host//' | sort -n)
        PORTNUM=$(lsscsi -b | grep -v - | grep "\[${PORT}:" | wc -l)
        [ ${PORTNUM} -eq 0 ] && continue
        MSG+="\Zb${NAME}\Zn\nNumber: ${PORTNUM}\n"
        NUMPORTS=$((${NUMPORTS} + ${PORTNUM}))
      done
      [ $(ls -l /sys/class/mmc_host 2>/dev/null | grep mmc_host | wc -l) -gt 0 ] && MSG+="\nMMC:\n"
      for PCI in $(lspci -d ::805 | awk '{print $1}'); do
        NAME=$(lspci -s "${PCI}" | sed "s/\ .*://")
        PORTNUM=$(ls -l /sys/block/mmc* 2>/dev/null | grep "${PCI}" | wc -l)
        [ ${PORTNUM} -eq 0 ] && continue
        MSG+="\Zb${NAME}\Zn\nNumber: ${PORTNUM}\n"
        NUMPORTS=$((${NUMPORTS} + ${PORTNUM}))
      done
      [ $(lspci -d ::108 | wc -l) -gt 0 ] && MSG+="\nNVME:\n"
      for PCI in $(lspci -d ::108 | awk '{print $1}'); do
        NAME=$(lspci -s "${PCI}" | sed "s/\ .*://")
        PORT=$(ls -l /sys/class/nvme 2>/dev/null | grep "${PCI}" | awk -F'/' '{print $NF}' | sed 's/nvme//' | sort -n)
        PORTNUM=$(lsscsi -b | grep -v - | grep "\[N:${PORT}:" | wc -l)
        MSG+="\Zb${NAME}\Zn\nNumber: ${PORTNUM}\n"
        NUMPORTS=$((${NUMPORTS} + ${PORTNUM}))
      done
      MSG+="\n"
      MSG+="$(printf "$(TEXT "\nTotal of ports: %s\n")" "${NUMPORTS}")"
      MSG+="$(TEXT "\nPorts with color \Z1red\Zn as DUMMY, color \Z2\Zbgreen\Zn has drive connected.")"
      DIALOG --title "$(TEXT "Advanced")" \
        --msgbox "${MSG}" 0 0
      ;;
    f)
      rm -f "${TMP_PATH}/opts"
      while read KNAME ID; do
        [ -z "${KNAME}" ] && continue
        [[ "${KNAME}" = /dev/md* ]] && continue
        [ -z "${ID}" ] && ID="Unknown"
        echo "${KNAME}" | grep -q "${LOADER_DISK}" && continue
        echo "\"${KNAME}\" \"${ID}\" \"off\"" >>"${TMP_PATH}/opts"
      done < <(lsblk -pno KNAME,ID)
      if [ ! -f "${TMP_PATH}/opts" ]; then
        DIALOG --title "$(TEXT "Advanced")" \
          --msgbox "$(TEXT "No disk found!")" 0 0
        return
      fi
      DIALOG --title "$(TEXT "Advanced")" \
        --checklist "$(TEXT "Advanced")" 0 0 0 --file "${TMP_PATH}/opts" \
        2>${TMP_PATH}/resp
      [ $? -ne 0 ] && return
      RESP=$(<"${TMP_PATH}/resp")
      [ -z "${RESP}" ] && return
      DIALOG --title "$(TEXT "Advanced")" \
        --yesno "$(TEXT "Warning:\nThis operation is irreversible. Please backup important data. Do you want to continue?")" 0 0
      [ $? -ne 0 ] && return
      if [ $(ls /dev/md* 2>/dev/null | wc -l) -gt 0 ]; then
        DIALOG --title "$(TEXT "Advanced")" \
          --yesno "$(TEXT "Warning:\nThe current hds is in raid, do you still want to format them?")" 0 0
        [ $? -ne 0 ] && return
        for I in $(ls /dev/md* 2>/dev/null); do
          mdadm -S "${I}"
        done
      fi
      (
        for I in ${RESP}; do
          if [[ "${I}" = /dev/mmc* ]]; then
            echo y | mkdosfs -F32 "${I}"
          else
            echo y | mkfs.ext4 -T largefile4 "${I}"
          fi
        done
      ) 2>&1 | DIALOG --title "$(TEXT "Advanced")" \
        --progressbox "$(TEXT "Formatting ...")" 20 100
      DIALOG --title "$(TEXT "Advanced")" \
        --msgbox "$(TEXT "Formatting is complete.")" 0 0
      ;;
    p)
      DIALOG --title "$(TEXT "Advanced")" \
        --yesno "$(TEXT "Warning:\nDo not terminate midway, otherwise it may cause damage to the QR. Do you want to continue?")" 0 0
      [ $? -ne 0 ] && return
      DIALOG --title "$(TEXT "Advanced")" \
        --infobox "$(TEXT "Saving ...\n(It usually takes 5-10 minutes, please be patient and wait.)")" 0 0
      RDXZ_PATH="${TMP_PATH}/rdxz_tmp"
      mkdir -p "${RDXZ_PATH}"
      (
        cd "${RDXZ_PATH}"
        xz -dc <"${QR_RAMDISK_FILE}" | cpio -idm
      ) >/dev/null 2>&1 || true
      rm -rf "${RDXZ_PATH}/opt/qr"
      cp -Rf "/opt" "${RDXZ_PATH}/"
      (
        cd "${RDXZ_PATH}"
        find . 2>/dev/null | cpio -o -H newc -R root:root | xz --check=crc32 >"${QR_RAMDISK_FILE}"
      ) || true
      rm -rf "${RDXZ_PATH}"
      DIALOG --title "$(TEXT "Advanced")" \
        --msgbox ""$(TEXT "Save is complete.")"" 0 0
      ;;
    # b)
    #   ;;
    r)
      rm -f "${TMP_PATH}/opts"
      while read KNAME ID; do
        [ -z "${KNAME}" -o -z "${ID}" ] && continue
        echo "${KNAME}" | grep -q "${LOADER_DISK}" && continue
        echo "\"${KNAME}\" \"${ID}\" \"off\"" >>"${TMP_PATH}/opts"
      done < <(lsblk -dpno KNAME,ID)
      if [ ! -f "${TMP_PATH}/opts" ]; then
        DIALOG --title "$(TEXT "Advanced")" \
          --msgbox "$(TEXT "No disk found!")" 0 0
        return
      fi
      DIALOG --title "$(TEXT "Advanced")" \
        --radiolist "$(TEXT "Choose a disk to clone to")" 0 0 0 --file "${TMP_PATH}/opts" \
        2>${TMP_PATH}/resp
      [ $? -ne 0 ] && return
      RESP=$(<"${TMP_PATH}/resp")
      if [ -z "${RESP}" ]; then
        DIALOG --title "$(TEXT "Advanced")" \
          --msgbox "$(TEXT "No disk selected!")" 0 0
        return
      else
        SIZE=$(df -m ${RESP} | awk 'NR==2{print $2}')
        if [ ${SIZE:-0} -lt 1024 ]; then
          DIALOG --title "$(TEXT "Advanced")" \
            --msgbox "$(TEXT "Disk %s size is less than 1GB and cannot be cloned!")" 0 0
          return
        fi
        MSG=""
        MSG+="$(printf "$(TEXT "Warning:\nDisk %s will be formatted and written to the bootloader. Please confirm that important data has been backed up. \nDo you want to continue?")" "${RESP}")"
        DIALOG --title "$(TEXT "Advanced")" \
          --yesno "${MSG}" 0 0
        [ $? -ne 0 ] && return
      fi
      (
        rm -rf "${PART8_PATH}/dl"
        CLEARCACHE=0

        gzip -dc "${WORK_PATH}/grub.img.gz" | dd of="${RESP}" bs=1M conv=fsync status=progress
        hdparm -z "${RESP}" # reset disk cache
        fdisk -l "${RESP}"
        sleep 3

        mkdir -p "${TMP_PATH}/sdX1"
        mount "$(lsblk "${RESP}" -pno KNAME,LABEL | grep -v QTS_BOOT_ | grep QTS_BOOT | awk '{print $1}')" "${TMP_PATH}/sdX1"
        cp -vRf "${PART1_PATH}/". "${TMP_PATH}/sdX1/"
        sync
        umount "${TMP_PATH}/sdX1"

        mkdir -p "${TMP_PATH}/sdX2"
        mount "$(lsblk "${RESP}" -pno KNAME,LABEL | grep QTS_BOOT_PART2 | awk '{print $1}')" "${TMP_PATH}/sdX2"
        cp -vRf "${PART2_PATH}/". "${TMP_PATH}/sdX2/"
        sync
        umount "${TMP_PATH}/sdX2"

        mkdir -p "${TMP_PATH}/sdX3"
        mount "$(lsblk "${RESP}" -pno KNAME,LABEL | grep QTS_BOOT_PART3 | awk '{print $1}')" "${TMP_PATH}/sdX3"
        cp -vRf "${PART3_PATH}/". "${TMP_PATH}/sdX3/"
        sync
        umount "${TMP_PATH}/sdX3"
        sleep 3

        mkdir -p "${TMP_PATH}/sdX8"
        mount "$(lsblk "${RESP}" -pno KNAME,LABEL | grep QR8_BOOTLOADER | awk '{print $1}')" "${TMP_PATH}/sdX8"
        cp -vRf "${PART8_PATH}/". "${TMP_PATH}/sdX8/"
        sync
        umount "${TMP_PATH}/sdX8"
        sleep 3
      ) 2>&1 | DIALOG --title "$(TEXT "Advanced")" \
        --progressbox "$(TEXT "Cloning ...")" 20 100
      DIALOG --title "${T}" \
        --msgbox "$(printf "$(TEXT "Bootloader has been cloned to disk %s, please remove the current bootloader disk!\nReboot?")" "${RESP}")" 0 0
      rebootTo config
      ;;
    v)
      if [ -d "${PART1_PATH}/logs" ]; then
        rm -f "${TMP_PATH}/logs.tar.gz"
        tar -czf "${TMP_PATH}/logs.tar.gz" -C "${PART1_PATH}" logs
        if [ -z "${SSH_TTY}" ]; then # web
          mv -f "${TMP_PATH}/logs.tar.gz" "/var/www/data/logs.tar.gz"
          URL="http://$(getIP)/logs.tar.gz"
          DIALOG --title "$(TEXT "Advanced")" \
            --msgbox "$(printf "$(TEXT "Please via %s to download the logs,\nAnd go to github to create an issue and upload the logs.")" "${URL}")" 0 0
        else
          sz -be -B 536870912 "${TMP_PATH}/logs.tar.gz"
          DIALOG --title "$(TEXT "Advanced")" \
            --msgbox "$(TEXT "Please go to github to create an issue and upload the logs.")" 0 0
        fi
      else
        MSG=""
        MSG+="$(TEXT "\Z1No logs found!\Zn\n\n")"
        MSG+="$(TEXT "Please do as follows:\n")"
        MSG+="$(TEXT " 1. Add dbgutils in addons and rebuild.\n")"
        MSG+="$(TEXT " 2. Wait 10 minutes after booting.\n")"
        MSG+="$(TEXT " 3. Reboot into QR and go to this option.\n")"
        DIALOG --title "$(TEXT "Advanced")" \
          --msgbox "${MSG}" 0 0
      fi
      ;;
    o)
      DIALOG --title "$(TEXT "Advanced")" \
        --yesno "$(TEXT "This option only installs opkg package management, allowing you to install more tools for use and debugging. Do you want to continue?")" 0 0
      [ $? -ne 0 ] && return
      (
        wget -O - http://bin.entware.net/x64-k3.2/installer/generic.sh | /bin/sh
        opkg update
        #opkg install python3 python3-pip
      ) 2>&1 | DIALOG --title "$(TEXT "Advanced")" \
        --progressbox "$(TEXT "opkg installing ...")" 20 100
      DIALOG --title "$(TEXT "Advanced")" \
        --msgbox "$(TEXT "opkg install is complete. Please reconnect to ssh/web, or execute 'source ~/.bashrc'")" 0 0
      ;;
    g)
      [ "${QNAPLOGO}" = "true" ] && QNAPLOGO='false' || QNAPLOGO='true'
      writeConfigKey "qnaplogo" "${QNAPLOGO}" "${USER_CONFIG_FILE}"
      NEXT="e"
      ;;
    1)
      RET=1
      PROXY=$(readConfigKey "global_proxy" "${USER_CONFIG_FILE}")
      while true; do
        DIALOG --title "$(TEXT "Advanced")" \
          --inputbox "$(TEXT "Please enter a proxy server url.(e.g., http://192.168.1.1:7981/)")" 0 70 "${PROXY}" \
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
        deleteConfigKey "global_proxy" "${USER_CONFIG_FILE}"
        unset http_proxy
        unset https_proxy
      else
        writeConfigKey "global_proxy" "${PROXY}" "${USER_CONFIG_FILE}"
        export http_proxy="${PROXY}"
        export https_proxy="${PROXY}"
      fi
      ;;
    2)
      RET=1
      PROXY=$(readConfigKey "github_proxy" "${USER_CONFIG_FILE}")
      while true; do
        DIALOG --title "$(TEXT "Advanced")" \
          --inputbox "$(TEXT "Please enter a proxy server url.(e.g., https://mirror.ghproxy.com/)")" 0 70 "${PROXY}" \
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
        deleteConfigKey "github_proxy" "${USER_CONFIG_FILE}"
      else
        writeConfigKey "github_proxy" "${PROXY}" "${USER_CONFIG_FILE}"
      fi
      ;;
    !)
      MSG=""
      MSG+="$(TEXT "It is expected that all restrictions on QNAP will be lifted,\n")"
      MSG+="$(TEXT "But since upgrading is not supported, I don not want to implement it for the time being.\n")"
      DIALOG --title "$(TEXT "Advanced")" \
        --msgbox "${MSG}" 0 0
      ;;
    e) break ;;
    esac
  done
}

###############################################################################
# Try to recovery a QNAP already installed
function tryRecoveryQNAP() {
  return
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
    ERRORS=$(yq eval "${USER_CONFIG_FILE}" 2>&1)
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
      --editbox "${GRUB_PATH}/grub.cfg" 0 0 2>"${TMP_PATH}/usergrub.cfg"
    [ $? -ne 0 ] && return
    mv -f "${TMP_PATH}/usergrub.cfg" "${GRUB_PATH}/grub.cfg"
    dos2unix "${GRUB_PATH}/grub.cfg"
    break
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
    A="$(echo "$(strings "${WORK_PATH}/lang/${L}.mo" 2>/dev/null | grep "Last-Translator" | sed "s/Last-Translator://")")"
    echo "${L} \"${A:-"anonymous"}\"" >>"${TMP_PATH}/menu"
  done < <(ls ${WORK_PATH}/lang/*.mo 2>/dev/null | sort | sed -r 's/.*\/(.*)\.mo$/\1/')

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

###############################################################################
# Shows available keymaps to user choose one
function keymapMenu() {
  OPTIONS="$(ls /usr/share/keymaps/i386 2>/dev/null | grep -v include)"
  DIALOG \
    --default-item "${LAYOUT}" --no-items --menu "$(TEXT "Choose a layout")" 0 0 0 ${OPTIONS} \
    2>${TMP_PATH}/resp
  [ $? -ne 0 ] && return
  LAYOUT="$(<${TMP_PATH}/resp)"
  OPTIONS=""
  while read KM; do
    OPTIONS+="${KM::-7} "
  done < <(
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

  DIALOG --title "${T}" \
    --infobox "$(TEXT "Checking last version ...")" 0 0
  if [ "${PRERELEASE}" = "true" ]; then
    TAG="$(curl -skL "${PROXY}${3}/tags" | grep /refs/tags/.*\.zip | head -1 | sed -r 's/.*\/refs\/tags\/(.*)\.zip.*$/\1/')"
  else
    LATESTURL="$(curl -skL -w %{url_effective} -o /dev/null "${PROXY}${3}/releases/latest")"
    TAG="${LATESTURL##*/}"
  fi
  [ "${TAG:0:1}" = "v" ] && TAG="${TAG:1}"
  if [ -z "${TAG}" -o "${TAG}" = "latest" ]; then
    if [ ! "${5}" = "0" ]; then
      DIALOG --title "${T}" \
        --infobox "$(printf "$(TEXT "Error checking new version.\nError: TAG is %s")" "${TAG}")" 0 0
    else
      DIALOG --title "${T}" \
        --msgbox "$(printf "$(TEXT "Error checking new version.\nError: TAG is %s")" "${TAG}")" 0 0
    fi
    return 1
  fi
  if [ "${2}" = "${TAG}" ]; then
    if [ ! "${5}" = "0" ]; then
      DIALOG --title "${T}" \
        --infobox "$(TEXT "No new version.")" 0 0
      return 1
    else
      DIALOG --title "${T}" \
        --yesno "$(printf "$(TEXT "No new version. Actual version is %s\nForce update?")" "${2}")" 0 0
      [ $? -ne 0 ] && return 1
    fi
  fi
  (
    rm -f "${TMP_PATH}/${4}.zip"
    STATUS=$(curl -kL -w "%{http_code}" "${PROXY}${3}/releases/download/${TAG}/${4}.zip" -o "${TMP_PATH}/${4}.zip")
    RET=$?
  ) 2>&1 | DIALOG --title "${T}" \
    --progressbox "$(TEXT "Downloading ...")" 20 100
  if [ ${RET} -ne 0 -o ${STATUS} -ne 200 ]; then
    if [ ! "${5}" = "0" ]; then
      DIALOG --title "${T}" \
        --infobox "$(printf "$(TEXT "Error downloading new version.\nError: %d:%d")" "${RET}" "${STATUS}")" 0 0
    else
      DIALOG --title "${T}" \
        --msgbox "$(printf "$(TEXT "Error downloading new version.\nError: %d:%d")" "${RET}" "${STATUS}")" 0 0
    fi
    return 1
  fi
  return 0
}

# 1 - ext name
function updateQR() {
  T="$(printf "$(TEXT "Update %s")" "${1}")"
  DIALOG --title "${T}" \
    --infobox "$(TEXT "Extracting last version")" 0 0
  unzip -oq "${TMP_PATH}/update.zip" -d "${TMP_PATH}/"
  if [ $? -ne 0 ]; then
    DIALOG --title "${T}" \
      --msgbox "$(TEXT "Error extracting update file")" 0 0
    return 1
  fi
  # Check checksums
  (cd /tmp && sha256sum --status -c sha256sum)
  if [ $? -ne 0 ]; then
    DIALOG --title "${T}" \
      --msgbox "$(TEXT "Checksum do not match!")" 0 0
    return 1
  fi
  # Check conditions
  if [ -f "${TMP_PATH}/update-check.sh" ]; then
    chmod +x "${TMP_PATH}/update-check.sh"
    ${TMP_PATH}/update-check.sh
    if [ $? -ne 0 ]; then
      DIALOG --title "${T}" \
        --msgbox "$(TEXT "The current version does not support upgrading to the latest update.zip. Please remake the bootloader disk!")" 0 0
      return 1
    fi
  fi
  DIALOG --title "${T}" \
    --infobox "$(TEXT "Installing new files ...")" 0 0
  # Process update-list.yml
  while read F; do
    [ -f "${F}" ] && rm -f "${F}"
    [ -d "${F}" ] && rm -Rf "${F}"
  done < <(readConfigArray "remove" "${TMP_PATH}/update-list.yml")
  while IFS=': ' read KEY VALUE; do
    if [ "${KEY: -1}" = "/" ]; then
      rm -Rf "${VALUE}"
      mkdir -p "${VALUE}"
      tar -zxf "${TMP_PATH}/$(basename "${KEY}").tgz" -C "${VALUE}"
    else
      mkdir -p "$(dirname "${VALUE}")"
      mv -f "${TMP_PATH}/$(basename "${KEY}")" "${VALUE}"
    fi
  done < <(readConfigMap "replace" "${TMP_PATH}/update-list.yml")
  DIALOG --title "${T}" \
    --msgbox "$(printf "$(TEXT "QR updated with success to %s!\nReboot?")" "${TAG}")" 0 0
  rebootTo config
}

# 1 - ext name
# 2 - silent
function updateExts() {
  T="$(printf "$(TEXT "Update %s")" "${1}")"
  DIALOG --title "${T}" \
    --infobox "$(TEXT "Extracting last version")" 0 0
  if [ "${1}" = "addons" ]; then
    rm -rf "${TMP_PATH}/addons"
    mkdir -p "${TMP_PATH}/addons"
    unzip "${TMP_PATH}/addons.zip" -d "${TMP_PATH}/addons" >/dev/null 2>&1
    DIALOG --title "${T}" \
      --infobox "$(printf "$(TEXT "Installing new %s ...")" "${1}")" 0 0
    rm -Rf "${ADDONS_PATH}/"*
    [ -f "${TMP_PATH}/addons/VERSION" ] && cp -f "${TMP_PATH}/addons/VERSION" "${ADDONS_PATH}/"
    for PKG in $(ls ${TMP_PATH}/addons/*.addon 2>/dev/null); do
      ADDON=$(basename ${PKG} | sed 's|.addon||')
      rm -rf "${ADDONS_PATH}/${ADDON}"
      mkdir -p "${ADDONS_PATH}/${ADDON}"
      tar -xaf "${PKG}" -C "${ADDONS_PATH}/${ADDON}" >/dev/null 2>&1
    done
  elif [ "${1}" = "modules" ]; then
    rm -rf "${MODULES_PATH}/"*
    unzip ${TMP_PATH}/modules.zip -d "${MODULES_PATH}" >/dev/null 2>&1
    # Rebuild modules if model/buildnumber is selected
    PLATFORM="$(readModelKey "${MODEL}" "platform")"
    KVER="$(readModelKey "${MODEL}" "productvers.[${PRODUCTVER}].kver")"
    KPRE="$(readModelKey "${MODEL}" "productvers.[${PRODUCTVER}].kpre")"
    if [ -n "${PLATFORM}" -a -n "${KVER}" ]; then
      writeConfigKey "modules" "{}" "${USER_CONFIG_FILE}"
      while read ID DESC; do
        writeConfigKey "modules.\"${ID}\"" "" "${USER_CONFIG_FILE}"
      done < <(getAllModules "${PLATFORM}" "$([ -n "${KPRE}" ] && echo "${KPRE}-")${KVER}")
    fi
  fi
  touch ${PART1_PATH}/.build
  if [ ! "${2}" = "0" ]; then
    DIALOG --title "${T}" \
      --infobox "$(printf "$(TEXT "%s updated with success!")" "${1}")" 0 0
  else
    DIALOG --title "${T}" \
      --msgbox "$(printf "$(TEXT "%s updated with success!")" "${1}")" 0 0
  fi
}

###############################################################################
function updateMenu() {
  while true; do
    CUR_QR_VER="${QR_VERSION:-0}"
    CUR_ADDONS_VER="$(cat "${PART3_PATH}/addons/VERSION" 2>/dev/null)"
    CUR_MODULES_VER="$(cat "${PART3_PATH}/modules/VERSION" 2>/dev/null)"
    CUR_LKMS_VER="$(cat "${PART3_PATH}/lkms/VERSION" 2>/dev/null)"
    rm -f "${TMP_PATH}/menu"
    echo "a \"$(TEXT "Update all")\"" >>"${TMP_PATH}/menu"
    echo "r \"$(TEXT "Update QR")(${CUR_QR_VER:-None})\"" >>"${TMP_PATH}/menu"
    echo "d \"$(TEXT "Update addons")(${CUR_ADDONS_VER:-None})\"" >>"${TMP_PATH}/menu"
    echo "m \"$(TEXT "Update modules")(${CUR_MODULES_VER:-None})\"" >>"${TMP_PATH}/menu"
    echo "u \"$(TEXT "Local upload")\"" >>"${TMP_PATH}/menu"
    echo "b \"$(TEXT "Pre Release:") \Z4${PRERELEASE}\Zn\"" >>"${TMP_PATH}/menu"
    echo "e \"$(TEXT "Exit")\"" >>"${TMP_PATH}/menu"

    DIALOG --title "$(TEXT "Update")" \
      --menu "$(TEXT "Manually uploading update.zip,addons.zip,modules.zip to /tmp/ will skip the download.")" 0 0 0 --file "${TMP_PATH}/menu" \
      2>${TMP_PATH}/resp
    [ $? -ne 0 ] && return
    case "$(<${TMP_PATH}/resp)" in
    a)
      T="$(printf "$(TEXT "Update %s")" "$(TEXT "addons")")"
      if [ ! -f "${TMP_PATH}/addons.zip" ]; then
        downloadExts "addons" "${CUR_ADDONS_VER:-None}" "https://github.com/XXXXXX/qr-addons" "addons" "1"
      fi
      [ -f "${TMP_PATH}/addons.zip" ] && updateExts "addons" "1"
      T="$(printf "$(TEXT "Update %s")" "$(TEXT "modules")")"
      if [ ! -f "${TMP_PATH}/modules.zip" ]; then
        downloadExts "modules" "${CUR_MODULES_VER:-None}" "https://github.com/XXXXXX/qr-modules" "modules" "1"
      fi
      [ -f "${TMP_PATH}/modules.zip" ] && updateExts "modules" "1"
      T="$(printf "$(TEXT "Update %s")" "$(TEXT "QR")")"
      if [ ! -f "${TMP_PATH}/update.zip" ]; then
        downloadExts "QR" "${CUR_QR_VER:-None}" "https://github.com/XXXXXX/qr" "update" "0"
      fi
      [ -f "${TMP_PATH}/update.zip" ] && updateQR "QR"
      ;;
    r)
      T="$(printf "$(TEXT "Update %s")" "$(TEXT "QR")")"
      if [ ! -f "${TMP_PATH}/update.zip" ]; then
        downloadExts "QR" "${CUR_QR_VER:-None}" "https://github.com/XXXXXX/qr" "update" "0"
        [ $? -ne 0 ] && continue
      fi
      updateQR "QR"
      ;;
    d)
      T="$(printf "$(TEXT "Update %s")" "$(TEXT "addons")")"
      if [ ! -f "${TMP_PATH}/addons.zip" ]; then
        downloadExts "addons" "${CUR_ADDONS_VER:-None}" "https://github.com/XXXXXX/qr-addons" "addons" "0"
        [ $? -ne 0 ] && continue
      fi
      updateExts "addons" "0"
      ;;
    m)
      T="$(printf "$(TEXT "Update %s")" "$(TEXT "modules")")"
      if [ ! -f "${TMP_PATH}/modules.zip" ]; then
        downloadExts "modules" "${CUR_MODULES_VER:-None}" "https://github.com/XXXXXX/qr-modules" "modules" "0"
        [ $? -ne 0 ] && continue
      fi
      updateExts "modules" "0"
      ;;
    u)
      if ! tty | grep -q "/dev/pts" || [ -z "${SSH_TTY}" ]; then
        MSG=""
        MSG+="$(TEXT "This feature is only available when accessed via ssh (Requires a terminal that supports ZModem protocol).\n")"
        MSG+="$(TEXT "Or upload update.zip, addons.zip, modules.zip to /tmp/ via DUFS will skip the download.\n")"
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
          rm -f "${TMP_PATH}/update.zip"
          mv -f "${TMP_UP_PATH}/${USER_FILE}" "${TMP_PATH}/update.zip"
          updateQR "QR"
        elif [[ "${USER_FILE}" = addons*.zip ]]; then
          rm -f "${TMP_PATH}/addons.zip"
          mv -f "${TMP_UP_PATH}/${USER_FILE}" "${TMP_PATH}/addons.zip"
          updateExts "addons" "0"
        elif [[ "${USER_FILE}" = modules*.zip ]]; then
          rm -f "${TMP_PATH}/modules.zip"
          mv -f "${TMP_UP_PATH}/${USER_FILE}" "${TMP_PATH}/modules.zip"
          updateExts "modules" "0"
        else
          DIALOG --title "$(TEXT "Update")" \
            --msgbox "$(TEXT "Not a valid file, please try again!")" 0 0
        fi
      fi
      ;;
    b)
      [ "${PRERELEASE}" = "false" ] && PRERELEASE='true' || PRERELEASE='false'
      writeConfigKey "prerelease" "${PRERELEASE}" "${USER_CONFIG_FILE}"
      NEXT="e"
      ;;
    e) return ;;
    esac
  done
}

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

if [ "x$1" = "xb" -a -n "${MODELID}" -a -n "${VERSION}" -a loaderIsConfigured ]; then
  updateAddons
  make
  boot && exit 0 || sleep 5
fi
# Main loop
NEXT="m"
[ -f "${PART1_PATH}/.build" ] && NEXT="d"
[ -n "${MODELID}" ] && NEXT="v"
while true; do
  echo "m \"$(TEXT "Choose a model")\"" >"${TMP_PATH}/menu"
  if [ -n "${MODELID}" ]; then
    echo "n \"$(TEXT "Choose a version")\"" >>"${TMP_PATH}/menu"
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
    echo "b \"$(TEXT "Boot the loader")\"" >>"${TMP_PATH}/menu"
  fi
  echo "l \"$(TEXT "Choose a language")\"" >>"${TMP_PATH}/menu"
  echo "k \"$(TEXT "Choose a keymap")\"" >>"${TMP_PATH}/menu"
  if [ ${CLEARCACHE} -eq 1 -a -d "${PART8_PATH}/dl" ]; then
    echo "c \"$(TEXT "Clean disk cache")\"" >>"${TMP_PATH}/menu"
  fi
  echo "p \"$(TEXT "Update menu")\"" >>"${TMP_PATH}/menu"
  echo "t \"$(TEXT "Notepad")\"" >>"${TMP_PATH}/menu"
  echo "e \"$(TEXT "Exit")\"" >>"${TMP_PATH}/menu"

  DIALOG --title "$(TEXT "Main menu")" \
    --default-item ${NEXT} --menu "$(TEXT "Choose a option")" 0 0 0 --file "${TMP_PATH}/menu" \
    2>${TMP_PATH}/resp
  [ $? -ne 0 ] && break
  case $(<"${TMP_PATH}/resp") in
  m)
    modelMenu
    NEXT="n"
    ;;
  n)
    versionMenu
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
  b)
    boot && exit 0 || sleep 5
    ;;
  l)
    languageMenu
    NEXT="m"
    ;;
  k)
    keymapMenu
    NEXT="m"
    ;;
  c)
    DIALOG \
      --prgbox "rm -rfv \"${PART8_PATH}/dl\"" 0 0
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
      DIALOG \
        --default-item ${NEXT} --menu "$(TEXT "Choose a action")" 0 0 0 \
        p "$(TEXT "Poweroff")" \
        r "$(TEXT "Reboot")" \
        c "$(TEXT "Reboot to QR")" \
        s "$(TEXT "Back to shell")" \
        e "$(TEXT "Exit")" \
        2>${TMP_PATH}/resp
      [ $? -ne 0 ] && break
      case "$(<${TMP_PATH}/resp)" in
      p)
        poweroff
        ;;
      r)
        reboot
        ;;
      c)
        rebootTo config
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
