"""Writes the variant of a model with the switches named on the command line on.
(*@IF X*) ... (*@ELSE*) ... (*@END*) blocks; no nesting."""
import sys
src, on = sys.argv[1], set(sys.argv[2:])
out, mode = [], None
for line in open(src):
    t = line.strip()
    if t.startswith("(*@IF ") and t.endswith("*)"):
        mode = t[6:-2].strip() in on
        continue
    if t == "(*@ELSE*)":
        mode = not mode
        continue
    if t == "(*@END*)":
        mode = None
        continue
    if mode is None or mode:
        out.append(line)
sys.stdout.write("".join(out))
