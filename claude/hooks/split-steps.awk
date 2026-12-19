# Split a shell command into its steps, one per line, for the gates beside it.
#
#   awk -f split-steps.awk               bash
#   awk -v ps=1 -f split-steps.awk       PowerShell
#
# A newline inside quotes is printed as a space, or as nl when that is set.
#
# A step ends at ; & | or a newline, unless that sits inside quotes. Comments
# and heredoc bodies are dropped, so text that mentions a command is not taken
# for one. The shell runs a substitution in a heredoc whose end word has no
# quotes, so such a body is read as a quoted string instead.
#
# A subshell or substitution is printed between lines holding "(" and ")". What
# follows it on the same step starts with the \002 character, since the step
# began before it.

function out() {
  gsub(/[\r\n]/, nl, buf)
  if (buf ~ /[^ \t]/) print buf
  buf = ""
}

function open_sub(how, math) {
  out()
  print "("
  depth++
  arith[depth] = math
  kind[depth] = how
  quoted[depth] = 0
}

function close_sub() {
  out()
  print ")"
  # A ")" that closes nothing ends a case pattern, and a command follows it.
  if (depth == 0) return
  depth--
  # Text after a substitution inside quotes is no command: the dot says so.
  buf = quoted[depth] ? "\002." : "\002"
}

# Move i past the bodies of the heredocs this line opened. Where an end word
# never comes, leave the lines to be read as commands.
function skip_bodies(   h, e, line, start, found, body, kept) {
  for (h = 1; h <= pending; h++) {
    start = i
    found = 0
    while (i <= n) {
      e = index(substr(s, i), "\n")
      if (e == 0) e = n - i + 2
      line = substr(s, i, e - 1)
      i += e
      sub(/\r$/, "", line)
      sub(/^\t+/, "", line)
      if (line == word[h]) { found = 1; break }
    }
    if (!found) { i = start; break }
    if (live[h]) {
      body = substr(s, start, i - start)
      if (body ~ /\$\(|`/) {
        gsub(/"/, "", body)
        kept = kept "\"" body "\"\n"
      }
    }
  }
  if (kept != "") {
    s = kept substr(s, i)
    n = length(s)
    i = 1
  }
  pending = 0
}

BEGIN { if (nl == "") nl = " " }

{ s = s $0 "\n" }

END {
  n = length(s)
  esc = ps ? "`" : "\\"
  # Set, or the first lookups would use "" as the key and later ones 0.
  depth = 0
  pending = 0
  i = 1
  while (i <= n) {
    c = substr(s, i, 1)
    d = substr(s, i + 1, 1)

    if (c == esc) {
      buf = buf (d == "\n" ? " " : c d)
      i += 2
    } else if (c == "$" && d == "(") {
      buf = buf "$"
      open_sub("(", substr(s, i + 2, 1) == "(")
      i += 2
    } else if (c == "`") {
      if (kind[depth] == "`") close_sub()
      else { buf = buf "$"; open_sub("`", 0) }
      i++
    } else if (quoted[depth]) {
      if (c == "\"") quoted[depth] = 0
      buf = buf c
      i++
    } else if (ps && c == "@" && substr(s, i + 1) ~ /^['"]\r?\n/) {
      e = index(substr(s, i), "\n" d "@")
      buf = buf "@"
      i = e ? i + e + 2 : n + 1
    } else if (ps && c == "<" && d == "#") {
      e = index(substr(s, i), "#>")
      i = e ? i + e + 1 : n + 1
    } else if (ps && c == "{" && buf !~ /[$@]$/) {
      out()
      i++
    } else if (c == "'") {
      ansi = !ps && buf ~ /\$$/
      buf = buf c
      for (i++; i <= n; i++) {
        c = substr(s, i, 1)
        if (ansi && c == "\\") { buf = buf c; i++; c = substr(s, i, 1) }
        else if (c == "'") break
        buf = buf c
      }
      buf = buf "'"
      i++
    } else if (c == "\"") {
      quoted[depth] = 1
      buf = buf c
      i++
    } else if (c == "#" && buf ~ /(^|[ \t\002])$/) {
      while (i <= n && substr(s, i, 1) != "\n") i++
    } else if (!ps && substr(s, i, 3) == "<<<") {
      buf = buf "<<<"
      i += 3
    } else if (!ps && c == "<" && d == "<" && !arith[depth] &&
               match(substr(s, i, 200), /^<<-?[ \t]*("[^"\n]*"|'[^'\n]*'|\\[^\n]|[^ \t\n;&|<>()"'\\`])+/)) {
      # A shell runs the body it is fed, so keep that one.
      if (buf !~ /(^|[ \t\/])(bash|sh|zsh)([ \t]|$)/) {
        w = substr(s, i, RLENGTH)
        sub(/^<<-?[ \t]*/, "", w)
        live[++pending] = w !~ /["'\\]/
        gsub(/["'\\]/, "", w)
        word[pending] = w
      }
      i += RLENGTH
      buf = buf " "
    } else if (c == "\n") {
      out()
      i++
      if (pending) skip_bodies()
    } else if ((c == "&" || c == "|") && buf ~ /[<>]$/) {
      # Part of a redirect, as in 2>&1 or >|.
      buf = buf c
      i++
    } else if (c == ";" || c == "&" || c == "|") {
      out()
      i++
    } else if (c == "(") {
      open_sub("(", d == "(" || arith[depth])
      i++
    } else if (c == ")") {
      close_sub()
      i++
    } else {
      buf = buf c
      i++
    }
  }
  out()
}
