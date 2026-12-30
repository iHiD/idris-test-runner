#!/usr/bin/env sh

# Synopsis:
# Test bin/build-program.sh and bin/run-program.sh by running the programs in
# program-tests/ with a stand-in for the caller on the other end of the two named pipes.

# Output:
# Outputs what differs from the expected calls, output and exit codes.

# Example:
# ./bin/run-program-tests.sh

exit_code=0
work_dir=$(mktemp -d)

# Copies a program's folder to a folder that can be written to, and builds it there.
# The lines the build sends on the calls pipe are left in build_events.
# $1: program folder
build_program() {
    program_dir="${work_dir}/$(basename "$1")"
    cp -R "$1" "${program_dir}"
    rm -f "${work_dir}/calls"
    mkfifo "${work_dir}/calls"
    cat "${work_dir}/calls" > "${work_dir}/build_events" &
    reader=$!
    exec 5> "${work_dir}/calls"
    INTEROP_CALLS="${work_dir}/calls" bin/build-program.sh "${program_dir}" > "${work_dir}/build_output" 2>&1
    build_exit_code=$?
    exec 5>&-
    wait "${reader}"
}

# Runs the built program, records each line it sends, and answers each one with the given reply.
# $1: reply to each call
run_program() {
    rm -f "${work_dir}/calls" "${work_dir}/replies"
    mkfifo "${work_dir}/calls" "${work_dir}/replies"
    : > "${work_dir}/received"

    INTEROP_CALLS="${work_dir}/calls" INTEROP_REPLIES="${work_dir}/replies" \
        bin/run-program.sh "${program_dir}" > "${work_dir}/output" 2>&1 &
    program=$!

    # A program that never opens the pipes would leave these opens waiting, so they run in the background.
    (
        exec 3< "${work_dir}/calls" 4> "${work_dir}/replies"
        while IFS= read -r call <&3; do
            printf '%s\n' "${call}" >> "${work_dir}/received"
            case "${call}" in @*) continue ;; esac
            case "${call}" in
                program_started*) printf 'ok\n' >&4 ;;
                *) printf '%b\n' "$1" >&4 ;;
            esac
        done
    ) &
    caller=$!

    wait "${program}"
    program_exit_code=$?
    kill "${caller}" 2> /dev/null
    wait "${caller}" 2> /dev/null
}

check() {
    if [ "$2" != "$3" ]; then
        echo "$1: expected '$3', got '$2'"
        exit_code=1
    fi
}

echo "maze: the program builds"
build_program program-tests/maze
check "maze: build exit code" "${build_exit_code}" 0
check "maze: build output" "$(cat "${work_dir}/build_output")" ""

echo "maze: comparing the calls to expected_calls.txt"
run_program 'ok\ttrue'
diff "${work_dir}/received" program-tests/maze/expected_calls.txt || exit_code=1
check "maze: exit code" "${program_exit_code}" 0
check "maze: output" "$(cat "${work_dir}/output")" ""

echo "maze: a failed call stops the program"
run_program 'error\tYou walked into a wall'
check "maze, failed call: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched programs.stdout programs.structured_errors programs.executed_lines programs.stdout_per_line,program_started 0,@line_started 7,move 7,"
check "maze, failed call: exit code" "${program_exit_code}" 1

echo "maze: a done reply ends the program"
run_program 'done'
check "maze, done: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched programs.stdout programs.structured_errors programs.executed_lines programs.stdout_per_line,program_started 0,@line_started 7,move 7,"
check "maze, done: exit code" "${program_exit_code}" 0

echo "trace: the program builds"
build_program program-tests/trace
check "trace: build exit code" "${build_exit_code}" 0
check "trace: build output" "$(cat "${work_dir}/build_output")" ""

echo "trace: comparing the lines and variables to expected_calls.txt"
run_program 'ok\ttrue'
diff "${work_dir}/received" program-tests/trace/expected_calls.txt || exit_code=1
check "trace: output" "$(cat "${work_dir}/output")" ""

echo "untraced: a program the tracer can't build runs without executed lines"
build_program program-tests/untraced
check "untraced: build exit code" "${build_exit_code}" 0
run_program 'ok'
check "untraced: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched programs.stdout programs.structured_errors,program_started 0,move 10,"
check "untraced: output" "$(cat "${work_dir}/output")" "Just 2"

echo "warning: the plain build's warning comes back, and the traced program runs"
build_program program-tests/warning
check "warning: build exit code" "${build_exit_code}" 0
check "warning: build output" "$(cat "${work_dir}/build_output")" "Warning: compiling hole Main.later"
run_program 'ok\ttrue'
check "warning: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched programs.stdout programs.structured_errors programs.executed_lines programs.stdout_per_line,program_started 0,@line_started 7,move 7,@line_started 8,can_move 8,@variable_changed 8 ahead True,@line_started 9,"

echo "does-not-compile: the compiler's error and exit code come back"
build_program program-tests/does-not-compile
check "does-not-compile: build exit code" "${build_exit_code}" 1
grep -q "^Main:4:[0-9]*--" "${work_dir}/build_output" || {
    echo "does-not-compile: the build output has no compile error for line 4"
    cat "${work_dir}/build_output"
    exit_code=1
}

echo "does-not-compile: the build sends the error as an event"
check "does-not-compile: build events" "$(tr '\t' ',' < "${work_dir}/build_events" | sed "s/,raw,.*//")" "@launched,programs.stdout,programs.structured_errors,programs.executed_lines,programs.stdout_per_line
@error_raised,compile,4,,While processing right hand side of main. Undefined name missing.,file,Main.idr,start_column,17,end_line,4,end_column,24"

echo "does-not-compile: a program that was never built doesn't run"
run_program 'ok'
check "does-not-compile: exit code" "${program_exit_code}" 1

echo "syntax-error: only the first syntax error is sent"
build_program program-tests/syntax-error
check "syntax-error: build exit code" "${build_exit_code}" 1
check "syntax-error: build events" "$(tr '\t' ',' < "${work_dir}/build_events" | sed "s/,raw,.*//")" "@launched,programs.stdout,programs.structured_errors,programs.executed_lines,programs.stdout_per_line
@error_raised,syntax,8,,Bracket is not properly closed.,file,Main.idr,start_column,10,end_line,8,end_column,11"

echo "crash: a function with no clause for its input sends an error and a frame"
build_program program-tests/crash
check "crash: build exit code" "${build_exit_code}" 0
run_program 'ok'
check "crash: calls" "$(tr '\n\t' '|,' < "${work_dir}/received")" "@launched,programs.stdout,programs.structured_errors,programs.executed_lines,programs.stdout_per_line|program_started,0|@line_started,12|move,12|@line_started,13|@error_raised,runtime,,,Unhandled input for Main.direction,raw,ERROR: Unhandled input for Main.direction at Main:7:1--7:21|@error_frame_added,7,Main.idr,Main.direction|"
check "crash: exit code" "${program_exit_code}" 1
check "crash: output" "$(cat "${work_dir}/output")" ""

rm -r "${work_dir}"
exit ${exit_code}
