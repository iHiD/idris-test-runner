#!/usr/bin/env sh

# Synopsis:
# Run the program in a folder once. bin/build-program.sh builds it first.

# Arguments:
# $1: path to the folder that holds the built program

# Environment:
# INTEROP_CALLS and INTEROP_REPLIES are the paths of two named pipes, set by the caller.
# The program inherits them, and its library uses them to talk to the caller.

# Output:
# The program's output, error output and exit code.

# Example:
# INTEROP_CALLS=/tmp/calls INTEROP_REPLIES=/tmp/replies ./bin/run-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/run-program.sh path/to/program/folder/" >&2
    exit 1
fi

# The program inherits this open end of the calls pipe, so a caller that reads
# the pipe until it closes also reads the program's calls.
if [ -n "${INTEROP_CALLS:-}" ]; then
    exec 9> "${INTEROP_CALLS}"
    features='programs.stdout'
    # bin/build-program.sh leaves the plain program when the traced copy doesn't build.
    # The traced copy also sends prints with their lines.
    if [ -e "$1/build/exec/traced" ]; then
        features="${features}\tprograms.executed_lines\tprograms.stdout_per_line"
    fi
    printf "@launched\t${features}\n" >&9
fi

cd "${1%/}" || exit 1

if [ ! -x build/exec/program ]; then
    echo "The folder has no built program. Run bin/build-program.sh on it first." >&2
    exit 1
fi

exec build/exec/program
