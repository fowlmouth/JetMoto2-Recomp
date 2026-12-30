#!/bin/sh
# Build a release kit: sources + RecompOne snapshot + the platform launcher (no game code).
#   sh tools/package.sh 0.2.0 osx-arm64
# rids: win-x64 linux-x64 osx-x64 osx-arm64
set -e
cd "$(dirname "$0")/.."
VER="${1#v}"
RID="$2"
[ -n "$VER" ] && [ -n "$RID" ] || { echo "usage: package.sh <version> <rid>  (win-x64 linux-x64 osx-x64 osx-arm64)"; exit 1; }
case "$RID" in
    win-x64) PLATFORM=windows-x64; BIN=JetMoto2.exe ;;
    linux-x64) PLATFORM=linux-x64; BIN=JetMoto2 ;;
    osx-x64) PLATFORM=macos-x64; BIN=JetMoto2 ;;
    osx-arm64) PLATFORM=macos-arm64; BIN=JetMoto2 ;;
    *) echo "unsupported rid: $RID (win-x64 linux-x64 osx-x64 osx-arm64)"; exit 1 ;;
esac
OUT="dist/JetMoto2-Recomp-v$VER-$PLATFORM"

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
"$DOTNET" publish tools/Launcher/JetMoto2.csproj -c Release -r "$RID" -o dist-launcher --nologo -v q
git ls-files --recurse-submodules | grep -v -E '^(\.gitmodules|docs/|macos-linux-plan\.md$)' | while read -r f; do
    mkdir -p "$OUT/$(dirname "$f")" && cp "$f" "$OUT/$f"
done
cp "dist-launcher/$BIN" "$OUT/"
printf '%s' "v$VER" > "$OUT/version.txt"
if [ "$PLATFORM" = macos-x64 ] || [ "$PLATFORM" = macos-arm64 ]; then
    # double-clickable starter: opens a Terminal in the kit folder and runs the launcher
    printf '#!/bin/sh\ncd "$(dirname "$0")"\nexec ./JetMoto2 "$@"\n' > "$OUT/JetMoto2.command"
    chmod +x "$OUT/JetMoto2.command"
fi
# refuse to ship anything derived from a disc
if find "$OUT" \( -iname '*.bin' -o -iname '*.cue' -o -path '*/generated/*' -o -path '*/build/*' \) | grep -q .; then
    echo "disc-derived files in the kit"; exit 1
fi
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
ls -la dist/*.zip
