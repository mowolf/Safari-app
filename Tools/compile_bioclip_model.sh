#!/bin/sh
# Xcode build phase: joins the BioCLIP 2 image model (stored in parts, GitHub refuses files
# over 100 MB) into an .mlpackage and compiles it into the app bundle as
# BioCLIP2Image.mlmodelc, so the app loads it directly (no compile on the phone).
set -eu
parts="${MODELS_DIR:-$SRCROOT/MLModels}/BioCLIP2Image"
package="$DERIVED_FILE_DIR/BioCLIP2Image.mlpackage"
out="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"

rm -rf "$package"
mkdir -p "$package/Data/com.apple.CoreML/weights" "$out"
cp "$parts/BioCLIP2Image-Manifest.json" "$package/Manifest.json"
cp "$parts/BioCLIP2Image-model.mlspec" "$package/Data/com.apple.CoreML/model.mlmodel"
cat "$parts"/BioCLIP2Image-weight.bin[0-9][0-9][0-9] > "$package/Data/com.apple.CoreML/weights/weight.bin"

rm -rf "$out/BioCLIP2Image.mlmodelc"
# The Mac tool (BatchClassify) builds for macOS, the app for iOS.
if [ "${PLATFORM_NAME:-}" = "macosx" ]; then
    xcrun coremlcompiler compile "$package" "$out" --platform macOS --deployment-target "${MACOSX_DEPLOYMENT_TARGET:-15.0}"
else
    xcrun coremlcompiler compile "$package" "$out" --platform iOS --deployment-target "${IPHONEOS_DEPLOYMENT_TARGET:-18.0}"
fi
rm -rf "$package"
