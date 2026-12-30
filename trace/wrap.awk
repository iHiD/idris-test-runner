# Writes the traced copy of Main.idr, with the student's declarations
# quoted and handed to WorldsTrace.instrument.
#
# The compiler can't quote interfaces, implementations or pragmas, so those
# stay outside the quotations, and the file becomes several quoted blocks:
#
#   import WorldsTrace
#   %language ElabReflection
#   %runElab instrument 3 `[
#   main : IO ()
#   ...
#     ]
#
# Each block's number is how many lines the copy has added above the block's
# first line, which instrument takes off every place in it, so lines in the
# events are the student's lines.
#
# Usage: awk -f wrap.awk Main.idr Main.idr > traced/Main.idr
# The file is read twice: the first pass finds the last import.

FNR == NR {
    if ($0 ~ /^(module|import)[ \t]/) header_end = FNR
    next
}

function starts_declaration(line) {
    return line ~ /^[^ \t]/ && line !~ /^(--|\|\|\||\{-)/
}

# Interfaces, implementations, pragmas and fixities can't be quoted.
function quotable(line,    head, before) {
    head = line
    while (sub(/^(public[ \t]+export|export|private|total|partial|covering)[ \t]+/, "", head)) {}
    if (head ~ /^(%|interface[ \t]|implementation[ \t]|infix|infixl|infixr|prefix|using[ \t(]|failing)/) return 0
    # An unnamed implementation, such as `Show a => Show (Tree a) where`.
    if (head ~ /^(\[[^]]*\][ \t]*)?[A-Z(]/ && head ~ /(^|[ \t])where([ \t]|$)/) {
        before = head
        sub(/(^|[ \t])where([ \t].*)?$/, "", before)
        if (before !~ /(^|[ \t]):([ \t]|$)/ && before !~ /(^|[^=<>!:])=([^=>]|$)/) return 0
    }
    return 1
}

function flush_pending(    i) {
    for (i = 1; i <= pending; i++) print pending_lines[i]
    pending = 0
}

{
    if (FNR <= header_end) {
        print
        if (FNR == header_end) {
            print "import WorldsTrace"
            print "%language ElabReflection"
            added += 2
        }
        next
    }
    if (header_end == 0 && FNR == 1) {
        print "import WorldsTrace"
        print "%language ElabReflection"
        added += 2
    }
    # Blank lines and comments wait, so a block can close or open before them.
    if ($0 ~ /^[ \t]*$/ || $0 ~ /^(--|\|\|\||\{-)/) {
        pending_lines[++pending] = $0
        next
    }
    if (!starts_declaration($0)) {
        flush_pending()
        print
        next
    }
    if (quotable($0)) {
        if (!in_block) {
            added++
            print "%runElab instrument " (added) " `["
            in_block = 1
        }
    } else if (in_block) {
        print "  ]"
        added++
        in_block = 0
    }
    flush_pending()
    print
}

END {
    flush_pending()
    if (in_block) print "  ]"
}
