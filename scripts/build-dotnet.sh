#!/bin/bash
# Xcode "Run Script" build phase: compiles DiroManaged (C#) with NativeAOT into
# a static library for the platform/arch being built, and writes a linker
# response file ($DIRO_DOTNET_OUT/link.rsp) that OTHER_LDFLAGS pulls in.
set -euo pipefail

# Xcode's PATH does not include the usual .NET install locations.
for d in "$HOME/.dotnet" /usr/local/share/dotnet /opt/homebrew/bin /usr/local/bin; do
  [ -x "$d/dotnet" ] && export PATH="$d:$PATH"
done
command -v dotnet >/dev/null || {
  echo "error: dotnet not found. Install the .NET 10+ SDK from https://dotnet.microsoft.com/download" >&2
  exit 1
}

ARCH="${NATIVE_ARCH_ACTUAL:-arm64}"
[ -n "${ARCHS:-}" ] && ARCH="${ARCHS%% *}"   # one arch per build (ONLY_ACTIVE_ARCH=YES)
case "$PLATFORM_NAME:$ARCH" in
  iphoneos:arm64)          RID=ios-arm64 ;;
  iphonesimulator:arm64)   RID=iossimulator-arm64 ;;
  iphonesimulator:x86_64)  RID=iossimulator-x64 ;;
  *) echo "error: unsupported platform/arch $PLATFORM_NAME/$ARCH" >&2; exit 1 ;;
esac

CONFIG="${CONFIGURATION:-Debug}"
OUT="${DIRO_DOTNET_OUT:?DIRO_DOTNET_OUT not set}"
PUBLISH_DIR="$OUT/$RID"
PROJECT="$SRCROOT/DiroManaged/DiroManaged.csproj"

# Xcode exports TARGETNAME=Diro (and other build settings); MSBuild reads environment variables as properties,
# so without this the C# output would be named after the app (Diro.a) instead of DiroManaged.a.
unset TARGETNAME TARGET_NAME PRODUCT_NAME
echo "Building C# library for $RID ($CONFIG)"
dotnet publish "$PROJECT" -c "$CONFIG" -r "$RID" \
  -p:PublishAot=true -p:PublishAotUsingRuntimePack=true -p:NativeLib=Static -p:TargetName=DiroManaged \
  -o "$PUBLISH_DIR" --nologo

LIB="$PUBLISH_DIR/DiroManaged.a"
if [ ! -f "$LIB" ]; then
  # Newer SDKs (runtime-pack NativeAOT) can leave the static library in obj/ or name it libDiroManaged.a.
  FOUND="$(find "$PUBLISH_DIR" "$SRCROOT/DiroManaged/obj" "$SRCROOT/DiroManaged/bin" -name '*DiroManaged*.a' 2>/dev/null | grep "$RID" | head -1 || true)"
  [ -z "$FOUND" ] && FOUND="$(find "$PUBLISH_DIR" -name '*DiroManaged*.a' 2>/dev/null | head -1 || true)"
  if [ -n "$FOUND" ]; then
    cp "$FOUND" "$LIB"
    echo "Using $FOUND"
  else
    echo "Publish folder:"; ls -la "$PUBLISH_DIR" || true
    find "$SRCROOT/DiroManaged" -name '*.a' -o -name '*.dylib' 2>/dev/null | head -20 || true
    echo "error: $LIB was not produced" >&2
    exit 1
  fi
fi

# Paths to the NativeAOT runtime libraries, written by the csproj.
ILC_SDK="$(sed -n 's/^IlcSdkPath=//p' "$PUBLISH_DIR/ilc-paths.txt")"
ILC_FW="$(sed -n 's/^IlcFrameworkNativePath=//p' "$PUBLISH_DIR/ilc-paths.txt")"
ILC_SDK="${ILC_SDK%/}"; ILC_FW="${ILC_FW%/}"

{
  echo "\"$LIB\""
  echo "\"$ILC_SDK/libbootstrapperdll.o\""
  # NativeAOT runtime (names as of .NET 10; missing ones are skipped).
  for f in libRuntime.WorkstationGC.a libRuntime.VxsortDisabled.a libeventpipe-disabled.a \
           libstandalonegc-disabled.a libstdc++compat.a; do
    [ -f "$ILC_SDK/$f" ] && echo "\"$ILC_SDK/$f\""
  done
  # Native parts of the base class library, plus their helpers.
  for f in "$ILC_FW"/libSystem.*.a "$ILC_FW"/libbrotli*.a "$ILC_FW"/libaotminipal.a "$ILC_SDK"/libaotminipal.a; do
    [ -f "$f" ] && echo "\"$f\""
  done
  if [ -f "$ILC_FW/libz.a" ]; then echo "\"$ILC_FW/libz.a\""; else echo "-lz"; fi
  echo "-lc++ -licucore"
  echo "-framework Foundation -framework CoreFoundation -framework Security -framework CryptoKit"
} > "$OUT/link.rsp"

echo "Wrote $OUT/link.rsp"
