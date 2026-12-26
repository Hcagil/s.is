"""Writes the variant of a model with the switches named on the command line on.
(*@IF X*) ... (*@ELSE*) ... (*@END*) blocks, which may be nested; a marker
stands alone on its line. Fails on unbalanced markers."""
import sys

src, on = sys.argv[1], set(sys.argv[2:])
out, stack = [], []
for n, line in enumerate(open(src), 1):
    t = line.strip()
    if t.startswith("(*@IF ") and t.endswith("*)"):
        stack.append(t[6:-2].strip() in on)
    elif t == "(*@ELSE*)":
        if not stack:
            sys.exit(f"{src}:{n}: ELSE without IF")
        stack[-1] = not stack[-1]
    elif t == "(*@END*)":
        if not stack:
            sys.exit(f"{src}:{n}: END without IF")
        stack.pop()
    elif "(*@" in t:
        sys.exit(f"{src}:{n}: marker not alone on its line")
    elif all(stack):
        out.append(line)
if stack:
    sys.exit(f"{src}: IF without END")
sys.stdout.write("".join(out))
