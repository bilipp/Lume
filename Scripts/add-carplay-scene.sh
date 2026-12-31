#!/bin/sh
#
# add-carplay-scene.sh
#
# Declares the CarPlay scene in the built product's Info.plist. SwiftUI
# installs its own scene delegate and ignores the class an app delegate's
# application(_:configurationForConnecting:options:) returns, so the CarPlay
# role has to be declared in UIApplicationSceneManifest for the car to reach
# CarPlaySceneDelegate.
#
# The entry follows the target's entitlements: it is written only for iOS and
# only when CODE_SIGN_ENTITLEMENTS carries com.apple.developer.carplay-video,
# so every configuration without the entitlement keeps its plist unchanged.
# The role is deleted first so incremental builds never stack a second entry.

set -eu

case "${PLATFORM_NAME:-}" in
iphoneos | iphonesimulator) ;;
*) exit 0 ;;
esac

PLIST="${TARGET_BUILD_DIR}/${INFOPLIST_PATH}"
ROLE=":UIApplicationSceneManifest:UISceneConfigurations:CPTemplateApplicationSceneSessionRoleApplication"

pb() {
    /usr/libexec/PlistBuddy -c "$1" "$PLIST"
}

pb "Delete $ROLE" >/dev/null 2>&1 || true

ENTITLEMENTS="${SRCROOT}/${CODE_SIGN_ENTITLEMENTS:-}"
if [ -z "${CODE_SIGN_ENTITLEMENTS:-}" ] || [ ! -f "$ENTITLEMENTS" ]; then
    exit 0
fi
if ! /usr/libexec/PlistBuddy -c "Print :com.apple.developer.carplay-video" "$ENTITLEMENTS" 2>/dev/null | grep -qx true; then
    exit 0
fi

if ! pb "Print :UIApplicationSceneManifest" >/dev/null 2>&1; then
    echo "error: $PLIST has no UIApplicationSceneManifest, so the CarPlay scene cannot be declared"
    exit 1
fi
if [ "$(pb "Print :UIApplicationSceneManifest:UIApplicationSupportsMultipleScenes" 2>/dev/null)" != "true" ]; then
    echo "error: UIApplicationSupportsMultipleScenes must stay true for the CarPlay scene"
    exit 1
fi

pb "Print :UIApplicationSceneManifest:UISceneConfigurations" >/dev/null 2>&1 ||
    pb "Add :UIApplicationSceneManifest:UISceneConfigurations dict"
pb "Add $ROLE array"
pb "Add $ROLE:0 dict"
pb "Add $ROLE:0:UISceneClassName string CPTemplateApplicationScene"
pb "Add $ROLE:0:UISceneConfigurationName string CarPlay"
pb "Add $ROLE:0:UISceneDelegateClassName string ${PRODUCT_MODULE_NAME}.CarPlaySceneDelegate"
