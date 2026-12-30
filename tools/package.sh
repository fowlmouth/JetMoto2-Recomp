#!/bin/sh
# Build a release kit: sources + RecompOne snapshot + the platform launcher (no game code).
#   sh tools/package.sh 0.2.0 osx-arm64
# rids: win-x64 linux-x64 osx-x64 osx-arm64 osx-universal
# osx-universal merges the two macOS builds into one binary, ad-hoc signs its
# arm64 half, and ships a DMG holding one folder the player drags out; the
# other rids ship zips.
set -e
cd "$(dirname "$0")/.."
VER="${1#v}"
RID="$2"
[ -n "$VER" ] && [ -n "$RID" ] || { echo "usage: package.sh <version> <rid>  (win-x64 linux-x64 osx-x64 osx-arm64 osx-universal)"; exit 1; }
case "$RID" in
    win-x64) PLATFORM=windows-x64; BIN=JetMoto2.exe ;;
    linux-x64) PLATFORM=linux-x64; BIN=JetMoto2 ;;
    osx-x64) PLATFORM=macos-x64; BIN=JetMoto2 ;;
    osx-arm64) PLATFORM=macos-arm64; BIN=JetMoto2 ;;
    osx-universal) PLATFORM=macos-universal; BIN=JetMoto2 ;;
    *) echo "unsupported rid: $RID (win-x64 linux-x64 osx-x64 osx-arm64 osx-universal)"; exit 1 ;;
esac
OUT="dist/JetMoto2-Recomp-v$VER-$PLATFORM"

# dotnet only ad-hoc signs when publishing on macOS, and Apple Silicon kills
# unsigned arm64 binaries, so the arm64 half is signed on any host
AdhocSign() {
    if command -v codesign >/dev/null 2>&1; then
        codesign --force --sign - "$1"
    elif command -v rcodesign >/dev/null 2>&1; then
        rcodesign sign "$1"
    else
        echo "no codesigner found: the macOS arm64 launcher would not run on Apple Silicon"
        echo "macOS has codesign; Linux: https://github.com/indygreg/apple-platform-rs (rcodesign)"
        exit 1
    fi
}

CreateDmg() {
    if command -v hdiutil >/dev/null 2>&1; then
        hdiutil create -volname "Jet Moto 2 Recompiled" -srcfolder "$1" -format UDZO -ov "$2" >/dev/null
    elif command -v mkdmg >/dev/null 2>&1; then
        cat > dist/dmg.json <<EOF
{
  "volume_name": "Jet Moto 2 Recompiled",
  "output": "$2",
  "format": "UDZO",
  "filesystem": "HFS+",
  "files": { "Jet Moto 2 Recompiled": "$PWD/$1" },
  "applications_symlink": false,
  "window": { "x": 100, "y": 100, "width": 620, "height": 460 }
}
EOF
        mkdmg -config dist/dmg.json
    else
        echo "no DMG tool found: macOS has hdiutil; Linux: GOBIN=... go install github.com/leaanthony/dmg/cmd/mkdmg@3d3581c3dfa304a59b0a91915229285805b43ff6"
        exit 1
    fi
}

# a dotnet on the PATH, or the SDK the launcher unpacked into dotnet-sdk/
if command -v dotnet >/dev/null 2>&1; then
    DOTNET=dotnet
elif [ -x dotnet-sdk/dotnet ]; then
    DOTNET=./dotnet-sdk/dotnet
    export DOTNET_ROOT="$PWD/dotnet-sdk"
elif [ -x dotnet-sdk/dotnet.exe ]; then
    DOTNET=./dotnet-sdk/dotnet.exe
    export DOTNET_ROOT="$PWD/dotnet-sdk"
else
    echo "no .NET 10 SDK found: install one (https://dotnet.microsoft.com/download/dotnet/10.0)"
    echo "or run the game launcher once, which unpacks one into dotnet-sdk/"
    exit 1
fi

rm -rf dist && mkdir -p "$OUT"
if [ "$RID" = osx-universal ]; then
    "$DOTNET" publish tools/Launcher/JetMoto2.csproj -c Release -r osx-arm64 -o dist-launcher-arm64 --nologo -v q
    "$DOTNET" publish tools/Launcher/JetMoto2.csproj -c Release -r osx-x64 -o dist-launcher-x64 --nologo -v q
    AdhocSign dist-launcher-arm64/JetMoto2
    LIPO=$(command -v lipo || command -v llvm-lipo || command -v llvm-lipo-18) || {
        echo "no lipo found: macOS ships one, Linux needs: sudo apt-get install llvm-18"
        exit 1
    }
    mkdir -p dist-launcher
    "$LIPO" -create dist-launcher-arm64/JetMoto2 dist-launcher-x64/JetMoto2 -output "dist-launcher/$BIN"
else
    "$DOTNET" publish tools/Launcher/JetMoto2.csproj -c Release -r "$RID" -o dist-launcher --nologo -v q
fi
git ls-files --recurse-submodules | grep -v -E '^(\.gitmodules|docs/|macos-linux-plan\.md$)' | while read -r f; do
    mkdir -p "$OUT/$(dirname "$f")" && cp "$f" "$OUT/$f"
done
cp "dist-launcher/$BIN" "$OUT/"
printf '%s' "v$VER" > "$OUT/version.txt"
if [ "$PLATFORM" = macos-x64 ] || [ "$PLATFORM" = macos-arm64 ] || [ "$PLATFORM" = macos-universal ]; then
    # double-clickable starter: opens a Terminal in the kit folder and runs the launcher
    printf '#!/bin/sh\ncd "$(dirname "$0")"\nexec ./JetMoto2 "$@"\n' > "$OUT/JetMoto2.command"
    chmod +x "$OUT/JetMoto2.command"
fi
# refuse to ship anything derived from a disc
if find "$OUT" \( -iname '*.bin' -o -iname '*.cue' -o -path '*/generated/*' -o -path '*/build/*' \) | grep -q .; then
    echo "disc-derived files in the kit"; exit 1
fi

if [ "$PLATFORM" = macos-universal ]; then
    # one folder to drag out of the image; first-run setup writes into it, so
    # the game must not stay on the read-only volume
    mkdir -p dist/dmg
    mv "$OUT" "dist/dmg/Jet Moto 2 Recompiled"
    CreateDmg dist/dmg "dist/JetMoto2-Recomp-v$VER-macos-universal.dmg"
else
    # stock macOS and minimal Linux images have python3 only
    PY=$(command -v python3 || command -v python) || { echo "python3 not found"; exit 1; }
    "$PY" -I -c "
import os, sys, zipfile
top = sys.argv[1]
with zipfile.ZipFile(top + '.zip', 'w', zipfile.ZIP_DEFLATED) as z:
    for d, _, files in os.walk(top):
        for f in files:
            full = os.path.join(d, f)
            z.write(full, os.path.relpath(full, top).replace(os.sep, '/'))
" "$OUT"
fi
ls -la dist/*.zip dist/*.dmg 2>/dev/null || true
