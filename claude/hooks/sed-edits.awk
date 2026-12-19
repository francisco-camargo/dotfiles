# Read programs.awk's output and print "edit" if a line runs sed with -i,
# --in-place, or an s command in its script.
#
# It reads sed's options and script as sed does, because text alone cannot tell
# an s command from the "s/" in a file's path or a line address.

BEGIN { FS = "\037" }

# Return the place just past the end of a regex that starts at i in t.
function past_regex(t, i, delim,   c, set) {
  for (; i <= length(t); i++) {
    c = substr(t, i, 1)
    if (c == "\\") i++
    else if (set) { if (c == "]" && i > set) set = 0 }
    else if (c == "[") {
      # A "]" that comes first in a set, or after "^", is one of its members.
      set = i + 1
      if (substr(t, set, 1) == "^") set++
    } else if (c == delim) return i + 1
  }
  return i
}

# True if the sed script t holds an s command.
function substitutes(t,   i, n, c) {
  n = length(t)
  i = 1
  while (i <= n) {
    c = substr(t, i, 1)
    if (c ~ /[ \t\003;{}!,0-9$~+]/) i++
    else if (c == "/") { i = past_regex(t, i + 1, "/"); i = past_flags(t, i) }
    else if (c == "\\") { i = past_regex(t, i + 2, substr(t, i + 1, 1)); i = past_flags(t, i) }
    else if (c == "s") return 1
    else if (c == "y") {
      c = substr(t, i + 1, 1)
      i = past_regex(t, past_regex(t, i + 2, c), c)
    } else if (c ~ /[btT:]/) {
      while (i <= n && substr(t, i, 1) !~ /[;}\003]/) i++
    } else if (c ~ /[#rRwWaic]/) {
      # A comment, file name, or text, which a ";" does not end. Text goes on
      # past a line that ends in a backslash.
      while (i <= n) {
        c = substr(t, i, 1)
        if (c == "\\") i++
        else if (c == "\003") break
        i++
      }
    } else i++
  }
  return 0
}

# An I or M after an address changes how it matches.
function past_flags(t, i) {
  while (substr(t, i, 1) ~ /[IM]/) i++
  return i
}

# Read to the end even after a find: to stop early would break the pipe, and
# the gate would fail rather than refuse.
END { if (edits) print "edit" }

{
  name = $1
  sub(/^.*[\/\\]/, "", name)
  sub(/\.exe$/, "", name)
  if (name !~ /^g?sed$/) next

  script = ""
  first = ""
  given = 0
  for (k = 2; k <= NF; k++) {
    arg = $k
    if (arg == "--") { if (first == "") first = $(k + 1); break }
    if (arg ~ /^--i/) edits = 1
    if (arg ~ /^--e/ || arg ~ /^--fi/) {
      given = 1
      value = arg
      if (!sub(/^[^=]*=/, "", value)) value = $(++k)
      if (arg ~ /^--e/) script = script value "\003"
    } else if (arg ~ /^--li/) {
      if (arg !~ /=/) k++
    } else if (arg ~ /^--/) {
      continue
    } else if (arg ~ /^-./) {
      for (j = 2; j <= length(arg); j++) {
        c = substr(arg, j, 1)
        if (c == "i" || c == "I") { edits = 1; break }
        if (c == "e" || c == "f" || c == "l") {
          value = substr(arg, j + 1)
          if (value == "") value = $(++k)
          if (c != "l") given = 1
          if (c == "e") script = script value "\003"
          break
        }
      }
    } else if (first == "") first = arg
  }
  if (!given) script = first
  if (substitutes(script)) edits = 1
}
