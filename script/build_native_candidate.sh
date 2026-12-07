#!/usr/bin/env bash
# Build, test and sign an independent local candidate. No application is launched or installed.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
[[ $(uname -s) == Darwin && $(uname -m) == arm64 ]]
deployment=11.0
minimum_sdk=0
swift_features=()
fresh=false
for option in "$@"; do
    case "$option" in
        --swiftui-27)
            deployment=12.0
            minimum_sdk=27
            swift_features=(-D HODOKU_SWIFTUI_27)
            ;;
        --fresh) fresh=true ;;
        *) printf 'Usage: %s [--swiftui-27] [--fresh]\n' "$0" >&2; exit 2 ;;
    esac
done
base="$root/build/native-migration"
mkdir -p "$base/candidates"
run=$(mktemp -d "$base/candidates/run.XXXXXXXX")
printf 'Build evidence: %s\n' "$run" >&2
work="$run/work"
printf 'process=%s\nscratch=%s\n' "$$" "$work" > "$run/resources.txt"
trap 'rm -rf -- "$work"' EXIT
trap 'exit 130' INT TERM HUP
mkdir -p "$work/home" "$work/tmp" "$work/profile"
step() {
    python3 -B "$root/script/native_build_step.py" "$run" "$@"
}
compile() {
    local stage="$1" output="$2"
    shift 2
    local cache=()
    if ! $fresh; then cache=(--cache "$base/swift-build-cache/$deployment/$stage"); fi
    (cd "$work" && step "$stage" --output "$output" ${cache[@]+"${cache[@]}"} -- "$@")
}
python3 -B script/native_candidate.py start "$run"
rust=$(bash script/prepare_native_rust.sh)
export RUSTC="$rust/bin/rustc"
export RUSTDOC="$rust/bin/rustdoc"
export CARGO_HOME="$base/cargo-home"
export MACOSX_DEPLOYMENT_TARGET="$deployment"
export SDKROOT
SDKROOT=$(python3 - "${SDKROOT:-}" "$(xcrun --sdk macosx --show-sdk-path)" "$deployment" "$minimum_sdk" <<'PY'
from pathlib import Path
import json, sys
deployment, minimum_sdk = sys.argv[3], int(sys.argv[4])
candidates = [Path(sys.argv[1])] if sys.argv[1] else [
    Path(sys.argv[2]), Path("/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk")]
for sdk in candidates:
    settings = sdk / "SDKSettings.json"
    if settings.exists():
        metadata = json.loads(settings.read_text())
        targets = metadata["SupportedTargets"]["macosx"]
        if (int(metadata["Version"].split(".")[0]) >= minimum_sdk
                and deployment in targets.get("ValidDeploymentTargets", [])):
            print(sdk.resolve())
            break
else:
    sys.exit(f"Select a suitable macOS SDK (deployment {deployment}, SDK major >= {minimum_sdk}) via SDKROOT")
PY
)
export CARGO_TARGET_DIR="$base/official-rust-target"
swift=(xcrun swiftc -parse-as-library -swift-version 5 -O -target "arm64-apple-macos$deployment"
       -sdk "$SDKROOT" -module-cache-path "$base/swift-module-cache" -Xlinker -fatal_warnings)
# Keep the checks, compiler and resource copy on one set of build inputs.
mkdir -p "$work"/{board,app,engine,board-tests}
cp native/board/Sources/*.swift "$work/board/"
cp native/app/Sources/*.swift "$work/app/"
cp native/engine/include/* "$work/engine/"
cp native/app/Resources/{training-names.json,Swift-LICENSE.txt} "$work/"
cp native/app/Artwork/AppIcon.swift native/app/Info.plist "$work/"
board_test_paths=$(python3 -B script/native_candidate.py board-tests)
board_tests=()
while IFS= read -r path; do board_tests+=("$path"); done <<< "$board_test_paths"
cp "${board_tests[@]}" "$work/board-tests/"
cp native/app/Tests/CountChecks.swift "$work/"
cp -R native/app/Resources/{en,de,zh-Hans}.lproj "$work/"
ffi=(-I "$work/engine" -L "$work/engine" -lhodoku_engine)
{
    xcrun swiftc --version
    xcrun --find swiftc
    xcrun --find swift-frontend
    xcrun --find ld
    "$RUSTC" --version --verbose
    "$rust/bin/cargo" --version
    printf 'SDK=%s\ndeployment=%s\n' "$SDKROOT" "$deployment"
    sw_vers
    /usr/sbin/sysctl -n machdep.cpu.brand_string
    xcodebuild -version
    shasum -a 256 "$SDKROOT/SDKSettings.json"
    cat "$rust/.verified-packages"
} > "$run/toolchain.txt"
step rust-tests -- "$rust/bin/cargo" test --locked --offline --manifest-path native/engine/Cargo.toml > "$run/rust-tests.log" 2>&1
step rust-build -- "$rust/bin/cargo" build --release --locked --offline --manifest-path native/engine/Cargo.toml
cp "$CARGO_TARGET_DIR/release/libhodoku_engine.a" "$work/engine/"
(cd "$work" && shasum -a 256 board/*.swift app/*.swift engine/* *.lproj/Localizable.strings training-names.json Swift-LICENSE.txt AppIcon.swift Info.plist) > "$run/build-inputs.sha256"
"${swift[@]}" "$work/app/SolutionCounter.swift" "$work/CountChecks.swift" "${ffi[@]}" -o "$work/count-checks"
step swift-count-checks -- "$work/count-checks" native/engine/verification/java-recorded.jsonl > "$run/swift-count-checks.log"
# Expand relative source paths from the copied inputs so neither cache keys
# nor compiler output depend on the run directory's name.
(cd "$work" && compile board-compile board-checks "${swift[@]}" -whole-module-optimization \
    -D COMBINED_BOARD_CHECKS board/*.swift board-tests/*.swift -I engine -L engine -lhodoku_engine)
step board-checks -- env CFFIXED_USER_HOME="$work/home" TMPDIR="$work/tmp" HODOKU_NATIVE_DATA_DIR="$work/profile" \
    "$work/board-checks" native/board/Tests/ChainToolJava.tsv > "$run/board-checks.log"
app="$run/HoDoKu Native.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
# Swift's escaping-closure checks encode the spelling and length of the source path.
# A relative input list and no linker OSO debug map keep temporary paths out of the binary.
(cd "$work" && compile app-compile HoDoKuNative "${swift[@]}" "${swift_features[@]+${swift_features[@]}}" -whole-module-optimization board/*.swift app/*.swift \
    -I engine -L engine -lhodoku_engine -Xlinker -S -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
)
mv "$work/HoDoKuNative" "$contents/MacOS/HoDoKuNative"
# SwiftUI imports main-actor metadata. Big Sur obtains the compatibility runtime
# from the bundle; newer systems can resolve it through their system Swift path.
toolchain_usr=$(dirname "$(dirname "$(xcrun --find swiftc)")")
mkdir -p "$work/swift-runtime" "$contents/Frameworks"
xcrun swift-stdlib-tool --copy --platform macosx --source-libraries "$toolchain_usr/lib/swift-5.5/macosx" \
    --scan-executable "$contents/MacOS/HoDoKuNative" --destination "$work/swift-runtime"
for library in "$work/swift-runtime"/*.dylib; do
    [[ -f "$library" ]] || continue
    target="$contents/Frameworks/${library##*/}"
    if [[ $(lipo -archs "$library") == arm64 ]]; then cp "$library" "$target"
    else lipo "$library" -thin arm64 -output "$target"; fi
    codesign --force --sign - "$target"
done
cp "$work/Info.plist" "$contents/Info.plist"
/usr/bin/plutil -replace LSMinimumSystemVersion -string "$deployment" "$contents/Info.plist"
"${swift[@]}" "$work/AppIcon.swift" -o "$work/draw-icon"
"$work/draw-icon" "$work/HoDoKu.iconset"
/usr/bin/iconutil -c icns "$work/HoDoKu.iconset" -o "$contents/Resources/HoDoKu.icns"
cp "$work/HoDoKu.iconset/icon_128x128@2x.png" "$run/app-icon.png"
cp "$work"/{training-names.json,Swift-LICENSE.txt} "$contents/Resources/"
cp -R "$work"/{en,de,zh-Hans}.lproj "$contents/Resources/"
release=$(sed -n 's/^version=//p' src/version.properties)
[[ $release =~ ^[0-9]+([.][0-9]+){1,2}$ ]]
/usr/bin/plutil -insert CFBundleShortVersionString -string "$release" "$contents/Info.plist"
/usr/bin/plutil -insert CFBundleVersion -string "$release" "$contents/Info.plist"
cp COPYING UPSTREAM.md THIRD_PARTY_NOTICES.md "$contents/Resources/"
cp "$rust/share/doc/rust/COPYRIGHT-library.html" "$contents/Resources/Rust-COPYRIGHT-library.html"
step codesign -- /usr/bin/codesign --force --sign - "$app"
step bundle-audit -- python3 -B native/app/audit.py "$app" "$deployment" > "$run/bundle-audit.json"
xcrun vtool -show-build "$contents/MacOS/HoDoKuNative" > "$run/platform.txt"
python3 -B script/native_candidate.py finish "$run" "$deployment"
cat "$run/swift-count-checks.log" "$run/board-checks.log" >&2
printf '%s\n' "$app"
