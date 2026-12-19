#!/bin/bash

# run.sh - Build and launch Editorio
# Usage: scripts/run.sh            (Release build — production behavior)
#        scripts/run.sh --debug    (Debug build)
#        scripts/run.sh README.md  (open files after launch)

set -e  # Exit on any error
cd "$(dirname "$0")/.."

# Configuration
PROJECT_PATH="Editorio/Editorio.xcodeproj"
SCHEME="Editorio"
CONFIGURATION="Release"
DERIVED_DATA_PATH="build/DerivedData"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# Parse arguments
FILES=()
for arg in "$@"; do
    [ "$arg" = "--debug" ] || FILES+=("$arg")
done
if [ "$1" = "--debug" ]; then
    CONFIGURATION="Debug"
    echo -e "${CYAN}🐛 Debug mode enabled${NC}"
    echo ""
fi

echo -e "${YELLOW}🔨 Building Editorio...${NC}"
echo "   Project: $PROJECT_PATH"
echo "   Scheme: $SCHEME"
echo "   Configuration: $CONFIGURATION"
echo ""

# Build the app, using xcbeautify for readable output if available
if command -v xcbeautify &>/dev/null; then
    xcodebuild \
        -project "$PROJECT_PATH" \
        -scheme "$SCHEME" \
        -configuration "$CONFIGURATION" \
        -derivedDataPath "$DERIVED_DATA_PATH" \
        build 2>&1 \
        | tee /tmp/editorio-xcodebuild_output.txt \
        | xcbeautify
else
    # Fallback: show raw output (no aggressive grep filtering)
    xcodebuild \
        -project "$PROJECT_PATH" \
        -scheme "$SCHEME" \
        -configuration "$CONFIGURATION" \
        -derivedDataPath "$DERIVED_DATA_PATH" \
        build 2>&1 \
        | tee /tmp/editorio-xcodebuild_output.txt
fi

# Check if build succeeded by looking for "BUILD SUCCEEDED" in output
if grep -q "BUILD SUCCEEDED" /tmp/editorio-xcodebuild_output.txt; then
    APP_PATH="$DERIVED_DATA_PATH/Build/Products/$CONFIGURATION/Editorio.app"

    if [ -d "$APP_PATH" ]; then
        echo ""
        echo -e "${GREEN}✅ Build succeeded!${NC}"
        echo ""
        echo -e "${YELLOW}🚀 Launching Editorio...${NC}"
        # Kill any existing instance so the NEW build is launched (not a cached old one)
        killall "Editorio" 2>/dev/null || true
        sleep 0.5
        # Open any files passed after the flags, e.g. scripts/run.sh README.md
        open -a "$(pwd)/$APP_PATH" "${FILES[@]}"
        echo -e "${GREEN}✅ Editorio is now running${NC}"
    else
        echo ""
        echo -e "${RED}❌ Build claimed success but app not found at: $APP_PATH${NC}"
        exit 1
    fi
else
    echo ""
    echo -e "${RED}❌ Build failed${NC}"
    echo "Full errors:"
    grep -E "error:" /tmp/editorio-xcodebuild_output.txt || true
    exit 1
fi
