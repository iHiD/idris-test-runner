#!/usr/bin/env sh

# Synopsis:
# Build the program in a folder, so that bin/run-program.sh can run it.

# Arguments:
# $1: path to the folder that holds the program, with Main.idr as its entry file

# Output:
# The compiler's output, error output and exit code.
# The built program is left in the folder as "build/exec/program".
# If a traced copy builds as well, "build/exec/program" is the traced build, which
# sends @line_started, @variable_changed and @stdout_written events (see trace/WorldsTrace.idr).

# Example:
# ./bin/build-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh path/to/program/folder/" >&2
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\tprograms.stdout\tprograms.executed_lines\tprograms.stdout_per_line\n' > "${INTEROP_CALLS}"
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
    exit ${build_exit_code}
fi

# Build the program again with the student's declarations quoted and handed to
# the line tracer, which adds its calls (see trace/wrap.awk). Its compile errors
# would describe the inserted calls, so they stay out of the output: the build
# above has already checked the student's code. Idris reuses an earlier build of
# a module it thinks is unchanged, so the traced copy starts from a clean folder,
# with only the other modules' builds copied in. If the traced copy doesn't
# build, the plain program stays, and bin/run-program.sh doesn't announce
# executed lines.
traced=build/traced
rm -rf "${traced}"
mkdir -p "${traced}/build"
for file in *.idr; do
    [ "${file}" = Main.idr ] || cp "${file}" "${traced}/"
done
cp "${runner_dir}/trace/WorldsTrace.idr" "${traced}/"
awk -f "${runner_dir}/trace/wrap.awk" Main.idr Main.idr > "${traced}/Main.idr"
cp -R build/ttc "${traced}/build/"
rm -rf "${traced}"/build/ttc/*/Main.*

if (cd "${traced}" && idris2 --package contrib --output program Main.idr > errors 2>&1) \
    && ! grep -q '^Error: ' "${traced}/errors" && [ -x "${traced}/build/exec/program" ]; then
    rm -rf build/exec
    mv "${traced}/build/exec" build/exec
    touch build/exec/traced
fi

exit 0
