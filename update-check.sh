#!/usr/bin/env bash

# qr
[ "qr" = "$(hostname)" ] && exit 0  # in QR
[ -f "/usr/qr/VERSION" ] && exit 0  # in QNAP

exit 1
