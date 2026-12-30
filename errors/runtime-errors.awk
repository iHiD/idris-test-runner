# Passes the program's output through, and turns a crash's message into
# @error_raised and @error_frame_added events on the calls pipe.
#
# A crash prints one line, such as
#   ERROR: Unhandled input for Main.g at Main:5:1--5:8
# where the place is the start of the function that had no clause for its input.
# idris_crash "boom" prints "ERROR: boom".
#
# If the program is traced (-v traced=1), the error has no line of its own, so
# the record puts it on the line that was running. The frame keeps the function's line.
#
# Usage: program | awk -v events=/dev/fd/9 [-v traced=1] -f runtime-errors.awk

function escape(text) {
    gsub(/\\/, "\\\\", text)
    gsub(/\t/, "\\t", text)
    gsub(/\r/, "\\r", text)
    gsub(/\n/, "\\n", text)
    return text
}

/^ERROR: / {
    message = $0
    sub(/^ERROR: /, "", message)
    line = ""; func_name = ""; frame = ""
    if (match(message, / at [^ ]+:[0-9]+:[0-9]+--[0-9]+:[0-9]+$/)) {
        place = substr(message, RSTART + 4)
        message = substr(message, 1, RSTART - 1)
        split(place, fields, ":")
        func_name = message
        sub(/^Unhandled input for /, "", func_name)
        if (fields[1] == "Main") {
            line = fields[2]
            frame = "@error_frame_added\t" line "\tMain.idr\t" escape(func_name)
        }
        # Idris's div and mod have no clause for a zero divisor.
        if (fields[1] == "Prelude.Num" && func_name ~ / in (div|mod)$/) message = "Division by zero"
    }
    if (traced) error_line = ""; else error_line = line
    print "@error_raised\truntime\t" error_line "\t\t" escape(message) "\traw\t" escape($0) > events
    if (frame != "") print frame > events
    fflush(events)
    next
}

{ print; fflush() }
