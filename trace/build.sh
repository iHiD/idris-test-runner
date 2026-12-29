#!/usr/bin/env sh

# Synopsis:
# Build Interop and WorldsTrace in trace/build, when the image is built, so that
# bin/build-program.sh doesn't build them for each program.

# trace/Interop.idr is a copy of languages/idris/files/Interop.idr in
# https://github.com/exercism/worlds. If the two differ, bin/build-program.sh
# still works, and Idris builds both modules again for each program.

# Example:
# ./trace/build.sh

cd "$(dirname "$0")" || exit 1

# These are the paths bin/run.sh sets, so that idris2 starts without pack.
pack_install_dir=$(dirname "${PACK_STATE_DIR}"/install/*/idris2)
idris2_prefix=$(echo "${pack_install_dir}"/idris2/idris2-*)

export PATH="${pack_install_dir}/idris2/bin:${PATH}"
export IDRIS2_LIBS="${idris2_prefix}/lib"
export IDRIS2_DATA="${idris2_prefix}/support"
export IDRIS2_PACKAGE_PATH="${idris2_prefix}$(printf ':%s' "${pack_install_dir}"/*/*/idris2-*)"

idris2 --package contrib --check WorldsTrace.idr
