QR_VERSION="23.12.2"
QR_TITLE="QR v${QR_VERSION}"

# Define paths

PART1_PATH="/mnt/p1"
PART2_PATH="/mnt/p2"
PART3_PATH="/mnt/p3"
PART8_PATH="/mnt/p8"
TMP_PATH="/tmp"
UNTAR_IMG_PATH="${TMP_PATH}/boot"
UNTAR_INITRD_PATH="${TMP_PATH}/initrd"
LOG_FILE="${TMP_PATH}/log.txt"

USER_CONFIG_FILE="${PART1_PATH}/user-config.yml"
GRUB_PATH="${PART1_PATH}/boot/grub"

ORI_ZIMAGE_FILE="${PART2_PATH}/boot/bzImage"
ORI_INITRD_FILE="${PART2_PATH}/boot/initrd.boot"

QR_BZIMAGE_FILE="${PART8_PATH}/bzImage-qr"
QR_RAMDISK_FILE="${PART8_PATH}/initrd-qr"
MOD_ZIMAGE_FILE="${PART8_PATH}/bzImage-qnap"
MOD_INITRD_FILE="${PART8_PATH}/initrd-qnap"
USER_UP_PATH="${PART8_PATH}/users"