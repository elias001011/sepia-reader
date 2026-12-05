#!/usr/bin/env bash
set -euo pipefail

# Keep the web archive fully static: fonts and Flutter's rendering runtime are
# shipped inside build/web instead of being fetched from public CDNs.
(cd web/fonts/fallback && sha256sum --check SHA256SUMS.txt)

# The web reader uses the stub for native neural voices. Resolve the web
# package without Sherpa so its binaries never enter the asset manifest.
mkdir -p build
web_workspace=$(mktemp -d "$(pwd)/build/sepia-web.XXXXXXXX")
trap 'rm -rf "$web_workspace"' EXIT
cp -R pubspec.yaml pubspec.lock l10n.yaml lib assets web "$web_workspace/"
sed -i '/^  sherpa_onnx:/d' "$web_workspace/pubspec.yaml"
(
  cd "$web_workspace"
  flutter build web --release --wasm --no-web-resources-cdn --no-tree-shake-icons \
    --dart-define=SEPIA_LAZY_WEB_FONTS=true
)
rm -rf build/web
mv "$web_workspace/build/web" build/web

# Flutter can remove the root entry point as a stale output when switching SDKs
# in a reused workspace. This script always builds for the root path, and the
# source page uses a separate bootstrap script.
if [[ ! -s build/web/index.html ]]; then
  sed 's|<base href="\$FLUTTER_BASE_HREF">|<base href="/">|' \
    web/index.html > build/web/index.html
fi
grep -Fq '<base href="/">' build/web/index.html

python3 tool/prepare_web_fonts.py build/web/assets
test ! -e build/web/assets/packages/sherpa_onnx_web

# Flutter's loader references a development source map that is not shipped in
# release archives. Removing only that hint keeps browser consoles free of a
# harmless 404 without changing application code.
sed -i '/sourceMappingURL=flutter\.js\.map/d' \
  build/web/flutter.js \
  build/web/flutter_bootstrap.js

# Guard against accidentally reverting the same-origin font configuration or
# dropping the vendored fallback subsets from a future release archive.
grep -Fq 'fontFallbackBaseUrl: "fonts/fallback/"' \
  build/web/flutter_bootstrap.js
(cd build/web/fonts/fallback && sha256sum --check SHA256SUMS.txt)
