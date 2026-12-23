#!/bin/bash
# Called during the Xcode build before signing. Preserve upstream license texts.
set -euo pipefail
core="${SRCROOT}/build-ios/_deps/namcore-src"
dest="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}/ThirdPartyNotices"
mkdir -p "$dest/Eigen"
cp "$core/LICENSE" "$dest/NeuralAmpModelerCore-LICENSE.txt"
cp "$core/Dependencies/AudioDSPTools/LICENSE" "$dest/AudioDSPTools-LICENSE.txt"
cp "${SRCROOT}/ThirdParty/nlohmann-json-LICENSE.txt" "$dest/nlohmann-json-LICENSE.txt"
for license in "$core"/Dependencies/eigen/COPYING*; do
    test -f "$license" || { echo "Missing Eigen license text"; exit 1; }
    cp "$license" "$dest/Eigen/"
done
cp "${SRCROOT}/Documentation/Third-party.md" "$dest/README.md"
