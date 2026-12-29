#!/usr/bin/env bash
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "macOS packages must be built on macOS." >&2
  exit 1
fi

# Local ad-hoc packages disable Fat LTO and single-unit codegen for fast rebuilds.
# Override via MACOS_LOCAL_LTO / MACOS_LOCAL_CODEGEN_UNITS / MACOS_LOCAL_INCREMENTAL
# or the matching CARGO_PROFILE_RELEASE_* environment variables.
export CARGO_PROFILE_RELEASE_LTO="${MACOS_LOCAL_LTO:-${CARGO_PROFILE_RELEASE_LTO:-false}}"
export CARGO_PROFILE_RELEASE_CODEGEN_UNITS="${MACOS_LOCAL_CODEGEN_UNITS:-${CARGO_PROFILE_RELEASE_CODEGEN_UNITS:-16}}"
if [[ "${CARGO_PROFILE_RELEASE_LTO}" == "false" || "${CARGO_PROFILE_RELEASE_LTO}" == "off" ]]; then
  export CARGO_PROFILE_RELEASE_INCREMENTAL="${MACOS_LOCAL_INCREMENTAL:-${CARGO_PROFILE_RELEASE_INCREMENTAL:-true}}"
fi

build_args=(tauri build --bundles app --config src-tauri/tauri.local.conf.json)
if [[ "${SKIP_FRONTEND:-}" == "1" || "${SKIP_FRONTEND:-}" == "true" ]]; then
  if [[ ! -f "dist/index.html" ]]; then
    echo "SKIP_FRONTEND=1 requires an existing dist/index.html (run npm run build once first)." >&2
    exit 1
  fi
  build_args+=(--config '{"build":{"beforeBuildCommand":""}}')
fi

npx "${build_args[@]}"
bundle_dir="src-tauri/target/release/bundle"
app="${bundle_dir}/macos/vPaste.app"
if [[ "${SKIP_DMG:-}" == "1" || "${SKIP_DMG:-}" == "true" ]]; then
  echo "App bundle: ${app}"
  exit 0
fi
version="$(node -p "JSON.parse(require('fs').readFileSync('package.json', 'utf8')).version")"
arch="$(uname -m)"
if [[ "$arch" == "arm64" ]]; then arch="aarch64"; fi
bash scripts/package-macos-dmg.sh "$app" "${bundle_dir}/dmg/vPaste_${version}_${arch}.dmg" "-"
