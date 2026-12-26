#!/bin/bash
# Rebuild the CPU-only macOS runtime and its matching set of fixed ORT graphs.
# All downloaded sources, compilers' scratch files and Python packages stay in build/.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -sm)" != "Darwin arm64" ]]; then
    echo "This build targets Apple Silicon Macs. Convert the graphs on the target architecture." >&2
    exit 1
fi
for command in uv cmake ninja clang++ curl; do
    command -v "$command" >/dev/null || { echo "Missing build tool: $command" >&2; exit 1; }
done
version=1.24.4
jobs=${JOBS:-7}
[[ "$jobs" =~ ^[1-9][0-9]*$ ]] || { echo "JOBS must be a positive number." >&2; exit 2; }
work="$PWD/build/ort-trim"
source_dir="$work/onnxruntime-$version"
archive="$work/ort-$version.tar.gz"
name="libonnxruntime.$version.dylib"
baseline="$PWD/vendor/ort/osx-arm64/libonnxruntime.dylib"
for required in "$baseline" vendor/ort/include/onnxruntime_cxx_api.h models/{det.onnx,rec.onnx,yunet.onnx,dict.txt}; do
    [[ -s "$required" ]] || { echo "Missing $required. Prepare the standard dependencies first." >&2; exit 1; }
done
export TMPDIR="$work/tmp" UV_CACHE_DIR="$work/uvcache" PYTHONNOUSERSITE=1
mkdir -p "$TMPDIR" "$work"/{mirror,full,models,reduced}
if [[ ! -s "$archive" ]]; then
    curl --proto '=https' --proto-redir '=https' --connect-timeout 15 --max-time 600 -fLsS --retry 3 \
        "https://codeload.github.com/microsoft/onnxruntime/tar.gz/refs/tags/v$version" -o "$archive.partial"
    mv "$archive.partial" "$archive"
fi
echo "0cf4d2ee4392fbb8aedaabc6b2ba11b4a680d1071fa4f75546c2289ca5b404cf  $archive" | shasum -a 256 -c -
if [[ ! -d "$source_dir" ]]; then tar -xzf "$archive" -C "$work"; fi
[[ "$(cat "$source_dir/VERSION_NUMBER")" == "$version" ]]
if [[ ! -x "$work/.venv/bin/python" ]]; then
    uv venv --offline --no-project --python python3.12 "$work/.venv"
fi
export PATH="$work/.venv/bin:$PATH"
uv pip install --python "$work/.venv/bin/python" --link-mode copy \
    onnx==1.20.1 flatbuffers==26.12.11 packaging==26.4 numpy==2.3.5 PyYAML==6.0.5 \
    setuptools==81.0.0 protobuf==7.37.1 sympy==1.14.0 ml-dtypes==0.7.0 mpmath==1.3.0 typing-extensions==4.16.0

# Use the project's full CPU library for conversion. Preserve the app's graph
# optimizations, including fused kernels that don't appear in the ONNX inputs.
ln -sfn "$baseline" "$work/full/$name"
clang++ -std=c++17 -O2 -mmacosx-version-min=14.0 -isystem vendor/ort/include \
    scripts/prepare-ort.cpp "$baseline" -Wl,-rpath,@executable_path/full -o "$work/convert"
"$work/convert" models "$work/models"
python "$source_dir/tools/python/create_reduced_build_config.py" -f ORT -t "$work/models" "$work/ops.config"
(
    cd "$source_dir"
    # Keep absolute checkout paths out of diagnostics embedded by __FILE__.
    release_flags="-O3 -DNDEBUG -ffile-prefix-map=\"$work\"=ort-build"
    python tools/ci_build/build.py --config Release --update --build --parallel "$jobs" --cmake_generator Ninja \
        --build_dir "$work/out" --skip_submodule_sync --skip_pip_install --skip_tests --compile_no_warning_as_error \
        --build_shared_lib --minimal_build --disable_ml_ops --disable_types float4 float8 optional sparsetensor \
        --include_ops_by_config "$work/ops.config" --enable_reduced_operator_type_support \
        --osx_arch arm64 --apple_deploy_target 14.0 --enable_lto --cmake_deps_mirror_dir "$work/mirror" \
        --cmake_extra_defines CMAKE_OSX_DEPLOYMENT_TARGET=14.0 CMAKE_POLICY_VERSION_MINIMUM=3.5 \
        onnxruntime_USE_KLEIDIAI=OFF onnxruntime_BUILD_UNIT_TESTS=OFF onnxruntime_DISABLE_EXTERNAL_INITIALIZERS=ON \
        CMAKE_FIND_USE_PACKAGE_REGISTRY=OFF FETCHCONTENT_TRY_FIND_PACKAGE_MODE=NEVER \
        CMAKE_CXX_FLAGS_RELEASE="$release_flags" CMAKE_C_FLAGS_RELEASE="$release_flags"
)
lib="$work/reduced/$name"
cp "$work/out/Release/$name" "$lib"
if [[ "$(otool -D "$lib" | sed -n '2p')" != "@rpath/$name" ]]; then
    install_name_tool -id "@rpath/$name" "$lib"
fi
strip -S -x "$lib"
if LC_ALL=C grep -aqF "$work" "$lib"; then
    echo "Found local build paths in $lib" >&2
    exit 1
fi
# The package build signs a fresh copy with the same identity as the application.
codesign --force --sign - "$lib"
codesign --verify --strict "$lib"
otool -L "$lib"
ls -lh "$lib"
