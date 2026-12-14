#!/bin/bash
set -euo pipefail

PLATFORM=${1:?platform required}
ARCHS=${2:?architectures required}
OUT=${3:?output directory required}
ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
SDK="$ROOT/Vendor/muse-gadget-sdk"
WW="$SDK/esp32/components/muse_wakeword"
MODEL="$WW/models/hey_muse.pte"
CACHE="${HOME}/Library/Caches/PalAgainWakeWord"

case "$PLATFORM" in
    iphoneos|iphonesimulator|macosx) ;;
    *) echo "Unsupported wake-word platform: $PLATFORM" >&2; exit 1 ;;
esac
for file in "$MODEL" "$WW/ww_runner_espnn.cpp" "$WW/ww_frontend.c"; do
    if [[ ! -f "$file" ]]; then
        echo "Pinned Muse Gadget SDK sources are missing: $file" >&2
        exit 1
    fi
done

MODEL_SHA=ad31331ef5d1782b60952df634c32a4c065492a8c635b240982bb681b6b95cbc
actual_model_sha=$(shasum -a 256 "$MODEL" | awk '{print $1}')
if [[ "$actual_model_sha" != "$MODEL_SHA" ]]; then
    echo "The pinned Hey Muse model does not match its published SHA-256" >&2
    exit 1
fi

mkdir -p "$OUT" "$CACHE/archives"
SDK_COMMIT=$(git -C "$SDK" rev-parse HEAD)
SCRIPT_SHA=$(shasum -a 256 "$0" | awk '{print $1}')
FINGERPRINT="hey-muse-ios-v2|$SCRIPT_SHA|$SDK_COMMIT|$PLATFORM|$ARCHS|$MODEL_SHA"
if [[ -f "$OUT/.fingerprint" && -f "$OUT/libMuseWakeWord.a" ]] &&
   [[ "$(cat "$OUT/.fingerprint")" == "$FINGERPRINT" ]]; then
    exit 0
fi

fetch_archive() {
    local url=$1 file=$2 expected=$3
    local path="$CACHE/archives/$file"
    if [[ ! -f "$path" ]]; then
        curl -fsSL --retry 3 "$url" -o "$path.part"
        mv "$path.part" "$path"
    fi
    local actual
    actual=$(shasum -a 256 "$path" | awk '{print $1}')
    if [[ "$actual" != "$expected" ]]; then
        echo "Dependency archive failed SHA-256 verification: $file" >&2
        exit 1
    fi
    printf '%s\n' "$path"
}

ET_ARCHIVE=$(fetch_archive \
    "https://components-file.espressif.com/components/pytorch/executorch/1.6.0-dev.20261112/pytorch__executorch-v1.6.0-dev.20261112.zip" \
    "pytorch__executorch-v1.6.0-dev.20261112.zip" \
    "7885747a7a47fe81b72f52b52884c122439a3304b117d0774dc05af3e03ba312")
NN_ARCHIVE=$(fetch_archive \
    "https://components-file.espressif.com/components/espressif/esp-nn/1.5.0/espressif__esp-nn-v1.5.0.zip" \
    "espressif__esp-nn-v1.5.0.zip" \
    "50bdc2b89b54c1fae5d308a5961bb7a261453bbcc4e384ff1c696dea7514e1ce")
MF_ARCHIVE=$(fetch_archive \
    "https://components-file.espressif.com/components/esphome/esp-micro-speech-features/1.2.3/esphome__esp-micro-speech-features-v1.2.3.zip" \
    "esphome__esp-micro-speech-features-v1.2.3.zip" \
    "052a8f32e7a82f49593bfdc067638a8cee6542443726d1a7e5b01b3bd9d67eac")

WORK=$(mktemp -d "${TMPDIR:-/tmp}/pal-again-wakeword.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
SRC="$WORK/src"
mkdir -p "$SRC/executorch" "$SRC/esp-nn" "$SRC/esp-micro-speech-features"
unzip -q -o "$ET_ARCHIVE" -d "$SRC/executorch"
unzip -q -o "$NN_ARCHIVE" -d "$SRC/esp-nn"
unzip -q -o "$MF_ARCHIVE" -d "$SRC/esp-micro-speech-features"

ET="$SRC/executorch"
NN="$SRC/esp-nn"
MF="$SRC/esp-micro-speech-features"
python3 - "$ET/et_generated.cmake" "$WORK/et-core.txt" "$WORK/et-espnn.txt" <<'PY'
import re
import sys

source = open(sys.argv[1], encoding="utf-8").read()
for name, destination in zip(("ET_CORE_SRCS", "ET_ESPNN_SRCS"), sys.argv[2:]):
    match = re.search(r"set\(" + name + r"\s*(.*?)\)", source, re.S)
    if not match:
        raise SystemExit(f"missing {name} in ExecuTorch source manifest")
    values = re.findall(r'"([^"]+)"', match.group(1))
    if name == "ET_CORE_SRCS" and len(values) < 10:
        raise SystemExit("ExecuTorch core source manifest is unexpectedly small")
    if name == "ET_ESPNN_SRCS" and len(values) != 3:
        raise SystemExit("ExecuTorch ESP-NN source manifest changed")
    with open(destination, "w", encoding="utf-8") as output:
        output.write("\n".join(values) + "\n")
PY

SDKROOT=$(xcrun --sdk "$PLATFORM" --show-sdk-path)
CC=$(xcrun --sdk "$PLATFORM" --find clang)
CXX=$(xcrun --sdk "$PLATFORM" --find clang++)
LIBTOOL=$(xcrun --find libtool)
COMMON=(-O2 -fPIC -ffunction-sections -fdata-sections -DNDEBUG -w -isysroot "$SDKROOT")
ETDEF=(-DC10_USING_CUSTOM_GENERATED_MACROS -DET_USE_BUILTIN_FUNCTION_NAME=0
    -DFLATBUFFERS_MAX_ALIGNMENT=1024 -DET_ENABLE_PROGRAM_VERIFICATION=1
    -DET_LOG_ENABLED=0 -DET_MIN_LOG_LEVEL=Error)
CXXONLY=(-std=c++17 -fno-exceptions -fno-rtti -fno-threadsafe-statics)
INC_ET=(-I"$ET/include" -I"$ET/priv_include")
INC_NN=(-I"$NN/include" -I"$NN/src/common")
INC_MF=(-I"$MF/include" -I"$MF/src")

compile_arch() {
    local arch=$1 target outdir object_count=0 source
    if [[ "$PLATFORM" == "iphoneos" ]]; then
        target="$arch-apple-ios15.0"
    elif [[ "$PLATFORM" == "macosx" ]]; then
        target="$arch-apple-macos12.0"
    else
        target="$arch-apple-ios15.0-simulator"
    fi
    outdir="$WORK/obj-$arch"
    mkdir -p "$outdir"
    local -a objects=()
    compile() {
        local language=$1 path=$2
        shift 2
        local object="$outdir/$object_count.o"
        object_count=$((object_count + 1))
        if [[ "$language" == "c++" ]]; then
            "$CXX" -target "$target" "${COMMON[@]}" "${CXXONLY[@]}" "$@" -c "$path" -o "$object"
        else
            "$CC" -target "$target" "${COMMON[@]}" -std=c11 "$@" -c "$path" -o "$object"
        fi
        objects+=("$object")
    }

    while IFS= read -r source; do
        compile c++ "$ET/$source" -I"$WW/host" "${INC_ET[@]}" "${INC_NN[@]}" "${ETDEF[@]}"
    done < "$WORK/et-core.txt"
    while IFS= read -r source; do
        compile c++ "$ET/$source" -I"$WW/host" "${INC_ET[@]}" "${INC_NN[@]}" "${ETDEF[@]}"
    done < "$WORK/et-espnn.txt"
    compile c++ "$WW/host/et_pal.cpp" "${INC_ET[@]}" "${ETDEF[@]}"

    for source in "$NN"/src/*/*_ansi.c "$NN"/src/convolution/esp_nn_conv_opt.c \
        "$NN"/src/convolution/esp_nn_depthwise_conv_opt.c "$NN"/src/softmax/esp_nn_softmax_opt.c \
        "$NN"/src/common/esp_nn_multicore.c; do
        compile c "$source" "${INC_NN[@]}" -I"$WW/host" -DCONFIG_NN_OPTIMIZED=1
    done
    for source in "$MF"/src/*.c; do
        compile c "$source" "${INC_MF[@]}"
    done
    compile c "$WW/ww_frontend.c" -I"$WW" -I"$WW/include" "${INC_MF[@]}" -ffp-contract=off
    compile c "$WW/ww_detector.c" -I"$WW" -I"$WW/include"
    compile c++ "$WW/ww_runner_espnn.cpp" -I"$WW" -I"$WW/include" "${INC_ET[@]}" "${ETDEF[@]}"

    python3 - "$WW/hey_muse_pte.S.in" "$MODEL" "$outdir/model.S" <<'PY'
import pathlib
import sys

template = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
model = pathlib.Path(sys.argv[2]).resolve()
template = template.replace("@HEY_MUSE_PTE_PATH@", str(model))
template = template.replace("@HEY_MUSE_PTE_LEN@", str(model.stat().st_size))
# Mach-O adds a leading underscore to C symbols; these labels already have one.
template = template.replace("_binary_hey_muse_pte_", "__binary_hey_muse_pte_")
pathlib.Path(sys.argv[3]).write_text(template, encoding="utf-8")
PY
    compile c "$outdir/model.S"
    "$LIBTOOL" -static -o "$outdir/libMuseWakeWord.a" "${objects[@]}"
    printf '%s\n' "$outdir/libMuseWakeWord.a"
}

ARCHIVE_PATHS=()
for arch in $ARCHS; do
    ARCHIVE_PATHS+=("$(compile_arch "$arch")")
done
if [[ "${#ARCHIVE_PATHS[@]}" == 1 ]]; then
    cp "${ARCHIVE_PATHS[0]}" "$OUT/libMuseWakeWord.a"
else
    xcrun lipo -create "${ARCHIVE_PATHS[@]}" -output "$OUT/libMuseWakeWord.a"
fi
printf '%s\n' "$FINGERPRINT" > "$OUT/.fingerprint"
echo "MUSE_WAKEWORD_IOS_BUILD_OK ($PLATFORM, $ARCHS)"
