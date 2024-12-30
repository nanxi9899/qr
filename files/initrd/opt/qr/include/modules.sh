###############################################################################
# Return list of all modules available
# 1 - Platform
# 2 - Kernel Version
function getAllModules() {
  local ARCH=${1}
  local KVER=${2}

  if [ -z "${ARCH}" ] || [ -z "${KVER}" ]; then
    return 1
  fi
  # Unzip modules for temporary folder
  rm -rf "${TMP_PATH}/modules"
  mkdir -p "${TMP_PATH}/modules"
  tar -zxf "${MODULES_PATH}/${ARCH}-${KVER}.tgz" -C "${TMP_PATH}/modules"
  # Get list of all modules
  for F in $(ls ${TMP_PATH}/modules/modules/${KVER}-qnap/*.ko 2>/dev/null); do
    local X=$(basename "${F}")
    local M=${X:0:-3}
    local DESC=$(modinfo "${F}" 2>/dev/null | awk -F':' '/description:/{ print $2}' | awk '{sub(/^[ ]+/,""); print}')
    [ -z "${DESC}" ] && DESC="${X}"
    echo "${M} \"${DESC}\""
  done

  rm -rf "${TMP_PATH}/modules"
}

###############################################################################
# add a ko of modules.tgz
# 1 - Platform
# 2 - Kernel Version
# 3 - ko file
function addToModules() {
  local ARCH=${1}
  local KVER=${2}
  local KOFILE=${3}

  if [ -z "${ARCH}" ] || [ -z "${KVER}" ] || [ -z "${KOFILE}" ]; then
    echo ""
    return 1
  fi
  # Unzip modules for temporary folder
  rm -rf "${TMP_PATH}/modules"
  mkdir -p "${TMP_PATH}/modules"
  tar -zxf "${MODULES_PATH}/${ARCH}-${KVER}.tgz" -C "${TMP_PATH}/modules"
  cp -f "${KOFILE}" "${TMP_PATH}/modules/modules/${KVER}-qnap/"
  tar -zcf "${MODULES_PATH}/${ARCH}-${KVER}.tgz" -C "${TMP_PATH}/modules" .
}

###############################################################################
# del a ko of modules.tgz
# 1 - Platform
# 2 - Kernel Version
# 3 - ko name
function delToModules() {
  local PLATFORM=${1}
  local KVER=${2}
  local KONAME=${3}

  if [ -z "${PLATFORM}" ] || [ -z "${KVER}" ] || [ -z "${KONAME}" ]; then
    echo ""
    return 1
  fi
  # Unzip modules for temporary folder
  rm -rf "${TMP_PATH}/modules"
  mkdir -p "${TMP_PATH}/modules"
  tar -zxf "${MODULES_PATH}/${ARCH}-${KVER}.tgz" -C "${TMP_PATH}/modules"
  rm -f "${TMP_PATH}/modules/modules/${KVER}-qnap/${KONAME}"
  tar -zcf "${MODULES_PATH}/${ARCH}-${KVER}.tgz" -C "${TMP_PATH}/modules" .
}

###############################################################################
# get depends of ko
# 1 - Platform
# 2 - Kernel Version
# 3 - ko name
function getdepends() {
  function _getdepends() {
    if [ -f "${TMP_PATH}/modules/modules/${KVER}-qnap/${1}.ko" ]; then
      local depends=($(modinfo "${TMP_PATH}/modules/modules/${KVER}-qnap/${1}.ko" 2>/dev/null | grep depends: | awk -F: '{print $2}' | awk '$1=$1' | sed 's/,/ /g'))
      if [ ${#depends[@]} -gt 0 ]; then
        for k in ${depends[@]}; do
          echo "${k}"
          _getdepends "${k}"
        done
      fi
    fi
  }

  local PLATFORM=${1}
  local KVER=${2}
  local KONAME=${3}

  if [ -z "${PLATFORM}" ] || [ -z "${KVER}" ] || [ -z "${KONAME}" ]; then
    echo ""
    return 1
  fi
  # Unzip modules for temporary folder
  rm -rf "${TMP_PATH}/modules"
  mkdir -p "${TMP_PATH}/modules"
  tar -zxf "${MODULES_PATH}/${ARCH}-${KVER}.tgz" -C "${TMP_PATH}/modules"
  local DPS=($(_getdepends "${KONAME}" | tr ' ' '\n' | sort -u))
  echo "${DPS[@]}"
  rm -rf "${TMP_PATH}/modules"
}
