#!/usr/bin/env sh

# Synopsis:
# Build the program in a folder, so that bin/run-program.sh can run it.

# Arguments:
# $1: path to the folder that holds the program, with Main.idr as its entry file

# Output:
# The compiler's output, error output and exit code.
# The built program is left in the folder as "build/exec/program".
# If the traced copy builds, "build/exec/program" is the traced build, which
# sends @line_started, @variable_changed and @stdout_written events (see trace/WorldsTrace.idr).
# If the build fails, each compile error in Main.idr goes to the calls pipe as @error_raised.

# Example:
# ./bin/build-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh path/to/program/folder/" >&2
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\tprograms.stdout\tprograms.structured_errors\tprograms.executed_lines\tprograms.stdout_per_line\n' > "${INTEROP_CALLS}"
fi

runner_dir=$(cd "$(dirname "$0")/.." && pwd)

cd "${1%/}" || exit 1

# These are the paths bin/run.sh sets, so that idris2 starts without pack.
pack_install_dir=$(dirname "${PACK_STATE_DIR}"/install/*/idris2)
idris2_prefix=$(echo "${pack_install_dir}"/idris2/idris2-*)

export PATH="${pack_install_dir}/idris2/bin:${PATH}"
export IDRIS2_LIBS="${idris2_prefix}/lib"
export IDRIS2_DATA="${idris2_prefix}/support"
export IDRIS2_PACKAGE_PATH="${idris2_prefix}$(printf ':%s' "${pack_install_dir}"/*/*/idris2-*)"

# The traced copy has the student's declarations quoted and handed to the
# line tracer, which adds its calls (see trace/wrap.awk). It is built first,
# because most programs build, and then the plain program needs no build of
# its own. The image already holds builds of Interop and WorldsTrace, made by
# trace/build.sh, and Idris reuses them while the folder's Interop.idr is the
# same as trace/Interop.idr.
traced=build/traced
rm -rf "${traced}"
mkdir -p "${traced}/build"
for file in *.idr; do
    [ "${file}" = Main.idr ] || cp "${file}" "${traced}/"
done
cp "${runner_dir}/trace/WorldsTrace.idr" "${traced}/"
awk -f "${runner_dir}/trace/wrap.awk" Main.idr Main.idr > "${traced}/Main.idr"
cp -R "${runner_dir}/trace/build/ttc" "${traced}/build/" 2> /dev/null

traced_built=false
if (cd "${traced}" && idris2 --package contrib --output program Main.idr > output 2>&1) \
    && [ -x "${traced}/build/exec/program" ]; then
    traced_built=true
    # A traced build that prints nothing has no error or warning to report.
    if ! sed '/^[0-9]*\/[0-9]*: Building /d' "${traced}/output" | grep -q .; then
        rm -rf build/exec
        mv "${traced}/build/exec" build/exec
        touch build/exec/traced
        exit 0
    fi
fi

# The traced copy's messages describe the inserted calls, so the student sees
# the plain build's messages, about their own lines. The plain build reuses the
# other modules' builds from the traced copy.
mkdir -p build
cp -R "${traced}/build/ttc" build/ 2> /dev/null
rm -f build/ttc/*/Main.*

# idris2 prints a line for each module it builds, and exits with 0 when the
# program has an error that leaves main undefined.
build_output=$(idris2 --package contrib --output program Main.idr 2>&1)
build_exit_code=$?

build_output=$(printf '%s' "${build_output}" | sed '/^[0-9]*\/[0-9]*: Building /d')
if [ -n "${build_output}" ]; then
    printf '%s\n' "${build_output}" >&2
fi

if [ ${build_exit_code} -eq 0 ] && printf '%s' "${build_output}" | grep -q '^Error: '; then
    build_exit_code=1
fi

if [ ${build_exit_code} -ne 0 ]; then
    rm -rf build/exec
    if [ -n "${INTEROP_CALLS:-}" ]; then
        printf '%s\n' "${build_output}" | awk -f "${runner_dir}/errors/compile-errors.awk" >> "${INTEROP_CALLS}"
    fi
    exit ${build_exit_code}
fi

# If the traced copy built with warnings, it runs. If it didn't build, for
# example because of a do block in another monad inside an IO function, the
# plain program runs, and bin/run-program.sh doesn't announce executed lines.
if ${traced_built} && ! grep -q '^Error: ' "${traced}/output"; then
    rm -rf build/exec
    mv "${traced}/build/exec" build/exec
    touch build/exec/traced
fi

exit 0
