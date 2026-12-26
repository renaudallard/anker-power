#!/bin/sh
#
# Copyright (c) 2026 Renaud Allard <renaud@allard.it>
#
# Redistribution and use in source and binary forms, with or without
# modification, are permitted provided that the following conditions
# are met:
# 1. Redistributions of source code must retain the above copyright
#    notice, this list of conditions and the following disclaimer.
# 2. Redistributions in binary form must reproduce the above copyright
#    notice, this list of conditions and the following disclaimer in the
#    documentation and/or other materials provided with the distribution.
#
# THIS SOFTWARE IS PROVIDED BY THE AUTHOR AND CONTRIBUTORS ``AS IS'' AND
# ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
# IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
# ARE DISCLAIMED. IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE LIABLE
# FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
# DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
# OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
# HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
# LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
# OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
# SUCH DAMAGE.

set -e
cd "$(dirname "$0")"

APP_NAME="Anker Power"
PRODUCT="AnkerPower"
BUILD_DIR=".build"
ARCH="${1:-arm64}"
APP_BUNDLE="${BUILD_DIR}/${APP_NAME}.app"

BIN_PATH=$(swift build -c release --arch "${ARCH}" --show-bin-path)
swift build -c release --arch "${ARCH}"

rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS"
mkdir -p "${APP_BUNDLE}/Contents/Resources"

cp "${BIN_PATH}/${PRODUCT}" "${APP_BUNDLE}/Contents/MacOS/${PRODUCT}"
cp "Sources/${PRODUCT}/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"

# The layered icon for macOS and the classic one for everything else.
RESOURCES="${APP_BUNDLE}/Contents/Resources"
xcrun actool icons/AppIcon.icon --compile "${RESOURCES}" --app-icon AppIcon \
    --platform macosx --minimum-deployment-target 26.0 \
    --output-partial-info-plist "${BUILD_DIR}/icon.plist" \
    --output-format human-readable-text --warnings --errors
test -f "${RESOURCES}/Assets.car"
iconutil -c icns -o "${RESOURCES}/AppIcon.icns" icons/AppIcon.iconset

codesign --force --sign - "${APP_BUNDLE}"

echo "Built: ${APP_BUNDLE} (${ARCH})"
