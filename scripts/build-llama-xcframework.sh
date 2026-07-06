#!/usr/bin/env bash
#
# Rebuilds Frameworks/llama.xcframework (the local GGUF translation runtime)
# from a pinned llama.cpp release, for iOS device + simulator only.
#
# Usage: ./scripts/build-llama-xcframework.sh [tag]
#
set -euo pipefail

TAG="${1:-b9881}"
MIN_IOS="15.0" # must match the app's iOS deployment target
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK_DIR="$(mktemp -d)"

echo "Building llama.xcframework from llama.cpp ${TAG} (min iOS ${MIN_IOS})..."
git clone --depth 1 --branch "${TAG}" https://github.com/ggml-org/llama.cpp.git "${WORK_DIR}/llama.cpp"
cd "${WORK_DIR}/llama.cpp"

# Patch the upstream script: iOS-only slices, app-matching deployment target.
python3 - <<EOF
import re
with open('build-xcframework.sh') as f:
    s = f.read()
s = s.replace('IOS_MIN_OS_VERSION=16.4', 'IOS_MIN_OS_VERSION=${MIN_IOS}')
start = s.index('echo "Building for macOS..."')
end = s.index('# Setup frameworks and copy binaries and headers')
s = s[:start] + s[end:]
for platform in ['macos', 'visionos', 'visionos-sim', 'tvos-sim', 'tvos-device']:
    s = re.sub(r'^.*"build-%s".*\n' % platform, '', s, flags=re.M)
old = re.search(
    r'xcrun xcodebuild -create-xcframework.*?-output \$\(pwd\)/build-apple/llama\.xcframework',
    s, re.S
).group(0)
new = '''xcrun xcodebuild -create-xcframework \\\\
    -framework \$(pwd)/build-ios-sim/framework/llama.framework \\\\
    -debug-symbols \$(pwd)/build-ios-sim/dSYMs/llama.dSYM \\\\
    -framework \$(pwd)/build-ios-device/framework/llama.framework \\\\
    -debug-symbols \$(pwd)/build-ios-device/dSYMs/llama.dSYM \\\\
    -output \$(pwd)/build-apple/llama.xcframework'''
s = s.replace(old, new)
with open('build-xcframework.sh', 'w') as f:
    f.write(s)
EOF

bash build-xcframework.sh

# Copy into the repo, stripping dSYMs to keep the checkout small.
rm -rf "${REPO_ROOT}/Frameworks/llama.xcframework"
mkdir -p "${REPO_ROOT}/Frameworks"
cp -R build-apple/llama.xcframework "${REPO_ROOT}/Frameworks/"
rm -rf "${REPO_ROOT}/Frameworks/llama.xcframework"/*/dSYMs
python3 - <<EOF
import plistlib
path = "${REPO_ROOT}/Frameworks/llama.xcframework/Info.plist"
with open(path, 'rb') as f:
    d = plistlib.load(f)
for lib in d.get('AvailableLibraries', []):
    lib.pop('DebugSymbolsPath', None)
with open(path, 'wb') as f:
    plistlib.dump(d, f)
EOF

rm -rf "${WORK_DIR}"
echo "Done: ${REPO_ROOT}/Frameworks/llama.xcframework"
