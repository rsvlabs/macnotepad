#!/bin/sh
# Builds build/MacNotepad.app. Pass --install to copy it to /Applications
# and add the `macnotepad` terminal command.
set -eu
cd "$(dirname "$0")/.."

swift build -c release --product MacNotepad
app=build/MacNotepad.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/MacNotepad" "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
strip -x "$app/Contents/MacOS/MacNotepad"
codesign --force --sign - "$app"
echo "Built $app"

if [ "${1:-}" = "--install" ]; then
    rm -rf /Applications/MacNotepad.app
    cp -R "$app" /Applications/
    echo "Installed to /Applications/MacNotepad.app"

    # Use the first writable folder that is already on PATH.
    bin=
    for dir in /opt/homebrew/bin /usr/local/bin "$HOME/.local/bin"; do
        case ":$PATH:" in
            *":$dir:"*) if [ -d "$dir" ] && [ -w "$dir" ]; then bin=$dir; break; fi ;;
        esac
    done
    if [ -z "$bin" ]; then
        bin="$HOME/.local/bin"
        mkdir -p "$bin"
        echo "Add $bin to your PATH to use the command."
    fi
    # Never overwrite a different program that has the same name.
    if [ -e "$bin/macnotepad" ] && ! grep -q macnotepad-cli "$bin/macnotepad"; then
        echo "Skipped the command: $bin/macnotepad already exists."
    else
        cp scripts/macnotepad "$bin/macnotepad"
        echo "Installed command $bin/macnotepad"
    fi
fi
