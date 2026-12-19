#!/bin/bash
# build-guard.sh — Prevents reintroduction of removed dependencies
#
# Add as a Run Script build phase in Xcode:
#   ${SRCROOT}/../scripts/build-guard.sh "${SRCROOT}/Editorio"
#
# Fails the build if any removed dependency is found in the source.

set -euo pipefail

SRCROOT="${1:-$(cd "$(dirname "$0")/../Editorio/Editorio" && pwd)}"
ERRORS=0

echo "=== Build Guard: Checking for removed dependencies ==="

# Guard 1: Highlightr must not be imported anywhere
if grep -rn "import Highlightr" "$SRCROOT" --include="*.swift" 2>/dev/null | grep -v ".build/" | grep -v "// REMOVED"; then
    echo "ERROR: 'Highlightr' import found — this dependency has been removed."
    ERRORS=$((ERRORS + 1))
fi

# Guard 2: swift-markdown-engine must not be imported anywhere
if grep -rn "import MarkdownEngine\|import MarkdownEngineCodeBlocks" "$SRCROOT" --include="*.swift" 2>/dev/null | grep -v ".build/"; then
    echo "ERROR: 'swift-markdown-engine' import found — this dependency has been removed."
    ERRORS=$((ERRORS + 1))
fi

# Guard 3: No JIT entitlements
ENTITLEMENTS_DIR="$(dirname "$SRCROOT")"
if grep -rn "com.apple.security.cs.allow-jit\|com.apple.security.cs.disable-library-validation" "$ENTITLEMENTS_DIR" --include="*.entitlements" 2>/dev/null; then
    echo "ERROR: JIT or library-validation entitlements found — forbidden for App Store."
    ERRORS=$((ERRORS + 1))
fi

# Guard 4: No dynamic library for EditorioCore in Frameworks
if [ -n "${BUILT_PRODUCTS_DIR:-}" ] && [ -n "${FRAMEWORKS_FOLDER_PATH:-}" ]; then
    APP_FRAMEWORKS="${BUILT_PRODUCTS_DIR}/${FRAMEWORKS_FOLDER_PATH}"
    if [ -f "$APP_FRAMEWORKS/libeditorio_core.dylib" ] 2>/dev/null; then
        echo "ERROR: Dynamic library found for EditorioCore — must be statically linked."
        ERRORS=$((ERRORS + 1))
    fi
fi

if [ $ERRORS -gt 0 ]; then
    echo "=== Build Guard FAILED: $ERRORS violation(s) ==="
    exit 1
fi

echo "=== Build Guard: All checks passed ==="
exit 0
