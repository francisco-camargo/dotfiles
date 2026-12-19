# Read the steps split-steps.awk prints and print the program each one runs: its
# name and arguments, with the quotes resolved and \037 between words.
#
#   awk -v nl='\003' -f split-steps.awk | awk -f programs.awk
#   Add -v ps=1 to both for PowerShell.
#
# It looks past what can stand before a program (then, X=1, sudo, xargs) and
# into find -exec. A line starting with \001 is text for another shell, as in
# bash -c '...', for the caller to split again. Newlines in words are \003.
#
# A variable or substitution becomes a 1, since only the shell knows its value.

BEGIN {
  SEP = "\037"
  esc = ps ? "`" : "\\"
  # Set, or the first lookup would use "" as the key and later ones 0.
  depth = 0
  # Programs that run the program named in their arguments, and the options of
  # each whose value is the next word.
  takes["command"] = takes["nohup"] = takes["builtin"] = takes["setsid"] = " "
  takes["busybox"] = takes["winpty"] = takes["coproc"] = " "
  takes["time"] = " -f -o "
  takes["exec"] = " -a "
  takes["env"] = " -u -C --unset --chdir "
  takes["sudo"] = " -u -g -p -C -h -r -t -R -T -U -D --user --group --chdir "
  takes["nice"] = " -n --adjustment "
  takes["timeout"] = " -k -s --signal --kill-after "
  takes["stdbuf"] = " -i -o -e "
  takes["xargs"] = " -a -d -E -I -L -n -P -s --arg-file --delimiter --max-args --max-procs --max-lines --replace "
}

function end_word() {
  if (have && !skip) w[++nw] = word
  if (have) skip = 0
  word = ""
  have = 0
}

# The length of the variable at the start of t, or 0 if it starts with none.
function variable(t) {
  if (match(t, /^\$([A-Za-z_][A-Za-z0-9_:]*|[0-9]|\{[^}]*\})/)) return RLENGTH
  return 0
}

# Split step t into w[1..nw]. Redirects are dropped, along with their files.
function split_words(t,   i, n, c, d, v, ansi) {
  nw = 0; word = ""; have = 0; skip = 0
  n = length(t)
  for (i = 1; i <= n; i++) {
    c = substr(t, i, 1)
    if (c == " " || c == "\t" || c == "\003") end_word()
    else if (c == "'") {
      ansi = !ps && word ~ /\$$/
      if (ansi) word = substr(word, 1, length(word) - 1)
      have = 1
      for (i++; i <= n; i++) {
        c = substr(t, i, 1)
        if (ansi && c == "\\") {
          d = substr(t, ++i, 1)
          word = word (d == "n" ? "\003" : d == "t" ? "\t" : d ~ /['"\\]/ ? d : "\\" d)
        } else if (c == "'") {
          if (!(ps && substr(t, i + 1, 1) == "'")) break
          word = word c
          i++
        } else word = word c
      }
    } else if (c == "\"") {
      have = 1
      for (i++; i <= n; i++) {
        c = substr(t, i, 1)
        d = substr(t, i + 1, 1)
        if (c == esc && (ps || d ~ /[$`"\\]/)) { word = word d; i++ }
        else if (c == "\"") break
        else if (c == "$" && (v = variable(substr(t, i, 200)))) { word = word "1"; i += v - 1 }
        else word = word c
      }
    } else if (c == esc) { word = word substr(t, ++i, 1); have = 1 }
    else if (c == "<" || c == ">") {
      if (word ~ /^([0-9]*|&)$/) { word = ""; have = 0 }
      end_word()
      while (substr(t, i + 1, 1) ~ /[<>&|]/) i++
      skip = 1
    } else {
      have = 1
      if (c == "$" && (v = variable(substr(t, i, 200)))) { word = word "1"; i += v - 1 }
      else word = word c
    }
  }
  end_word()
}

function base(name) {
  sub(/^.*[\/\\]/, "", name)
  sub(/\.exe$/, "", name)
  return name
}

function print_from(first, last,   k, line) {
  if (first > last) return
  line = w[first]
  for (k = first + 1; k <= last; k++) line = line SEP w[k]
  print line
}

# Print the program in w[k..last].
function run(k, last,   name, j, start) {
  while (k <= last) {
    if (w[k] ~ /^(then|do|else|elif|if|while|until|!|\{|[A-Za-z_][A-Za-z0-9_]*\+?=.*)$/) { k++; continue }
    name = base(w[k])
    if (!(name in takes)) break
    if (name == "command" && w[k + 1] ~ /^-[pvV]*[vV]/) return
    for (k++; k <= last && w[k] ~ /^-/; k++) {
      if (w[k] == "--") { k++; break }
      if (index(takes[name], " " w[k] " ")) k++
    }
    # What is left of timeout starts with how long to wait.
    if (name == "timeout") k++
  }
  if (k > last) return

  if (name == "find") {
    for (j = k + 1; j <= last; j++) {
      if (w[j] !~ /^-(exec|ok)(dir)?$/) continue
      start = j + 1
      while (j < last && w[j + 1] != ";") j++
      run(start, j)
    }
  } else if (name == "eval") {
    start = ""
    for (j = k + 1; j <= last; j++) start = start " " w[j]
    print "\001" start
  } else if (name ~ /^(bash|sh|zsh|dash|pwsh|powershell)$/) {
    for (j = k + 1; j < last; j++) {
      if (w[j] !~ /^-/) break
      if (tolower(w[j]) ~ /^-(command|[a-z]*c)$/) { print "\001" w[j + 1]; return }
    }
  }
  print_from(k, last)
}

# A substitution split its step: \002 starts what came after it. Where the text
# before it ended in "$", "<", or ">", the two are one step. Otherwise it was a
# subshell or a function's "()", and what follows stands alone.
{
  if ($0 == "(") { depth++; saved[depth] = ""; next }
  if ($0 == ")") { if (depth > 0) depth--; next }
  step = $0
  if (substr(step, 1, 1) == "\002") {
    step = substr(step, 2)
    before = saved[depth]
    if (before ~ /[$<>]$/) {
      sub(/^\./, "", step)
      sub(/\$$/, "", before)
      step = before "1" step
    }
  }
  saved[depth] = step
  split_words(step)
  run(1, nw)
}
