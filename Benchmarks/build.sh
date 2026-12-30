#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
dest="$PWD/dist/Benchmark.noindex"
mkdir -p "$dest"
cp Benchmarks/Runner.swift "$dest/main.swift"
swiftc -O -swift-version 5 "$dest/main.swift" Benchmarks/FrameProbe.swift -o "$dest/Runner"
swiftc -O -swift-version 5 Benchmarks/Fixture.swift -o "$dest/Fixture"
bundle() {
    local name="$1" id="$2" binary="$3" root="$dest/$1.app/Contents"
    mkdir -p "$root/MacOS"
    cp "$dest/$binary" "$root/MacOS/$binary"
    cat > "$root/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>$binary</string>
<key>CFBundleIdentifier</key><string>org.snapswitch.benchmark.$id</string>
<key>CFBundleName</key><string>$name</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>NSAccessibilityUsageDescription</key><string>Measure Command-Tab switching between disposable benchmark windows.</string>
</dict></plist>
PLIST
    codesign -fs "${BENCH_IDENTITY:--}" "$dest/$name.app"
    codesign --verify --strict "$dest/$name.app"
}
bundle "Switch Benchmark" runner Runner
bundle "Switch Target A" targetA Fixture
bundle "Switch Target B" targetB Fixture
