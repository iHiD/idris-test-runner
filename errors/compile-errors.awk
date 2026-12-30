# Turns idris2's compile errors into @error_raised events, one per error in Main.idr.
#
# idris2 prints each error as its message, a blank line, the place, the source
# with the place marked, and sometimes more text after a blank line:
#
#   Error: While processing right hand side of main. Undefined name missing.
#
#   Main:6:12--6:19
#    5 |   let x = 1 +
#    6 |   putStrLn missing
#                   ^^^^^^^
#
# After a syntax error, idris2 also reports errors that the student's code
# didn't cause, so only the first syntax error is sent.
#
# Usage: awk -f compile-errors.awk <compiler output>

function escape(text) {
    gsub(/\\/, "\\\\", text)
    gsub(/\t/, "\\t", text)
    gsub(/\r/, "\\r", text)
    gsub(/\n/, "\\n", text)
    return text
}

function add(text, more) {
    return text == "" ? more : text "\n" more
}

function finish(    kind, event) {
    if (!in_error) return
    in_error = 0
    if (file != "Main") return
    kind = message ~ /^(Couldn't parse|Not the end of a block|Bracket is not properly closed|Expected |Unexpected |Unrecognised |Unknown operator|Lexer error|Parse error|Can't parse|Unterminated |Invalid |Missing |Expecting )/ ? "syntax" : "compile"
    if (kind == "syntax") {
        if (syntax_sent) return
        syntax_sent = 1
    }
    if (note != "") message = message "\n" note
    sub(/\n+$/, "", raw)
    event = "@error_raised\t" kind "\t" line "\t\t" escape(message)
    event = event "\tfile\tMain.idr\tstart_column\t" start_column "\tend_line\t" end_line "\tend_column\t" end_column
    events[++count] = event "\traw\t" escape(raw)
    if (kind == "syntax") first_syntax = count
}

/^(Error|Warning): / {
    finish()
    if ($0 ~ /^Error: /) {
        in_error = 1
        part = "message"
        message = $0
        sub(/^Error: /, "", message)
        sub(/[ \t]+$/, "", message)
        raw = $0
        file = ""; note = ""
    }
    next
}

!in_error { next }

{ raw = add(raw, $0) }

part == "message" && /^$/ { part = "place"; next }
part == "message" { message = message "\n" $0; next }

part == "place" && /^[^ ]+:[0-9]+:[0-9]+--[0-9]+:[0-9]+$/ {
    split($0, fields, ":")
    file = fields[1]
    line = fields[2]
    start_column = fields[3]
    sub(/--.*/, "", start_column)
    end_column = fields[4]
    end_line = fields[3]
    sub(/.*--/, "", end_line)
    part = "source"
    next
}

part == "source" && /^$/ { part = "note"; next }
part == "note" && !/^$/ { note = add(note, $0); next }

END {
    finish()
    # A syntax error comes alone.
    if (first_syntax) { print events[first_syntax]; exit }
    for (i = 1; i <= count; i++) print events[i]
}
